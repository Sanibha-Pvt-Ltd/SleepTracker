"""Inference on a WAV recording -> timestamped stage probabilities and predictions.

* Without a trained (non-synthetic) checkpoint this raises `ModelNotTrainedError`; it never emits stages.
* Epochs with unusable audio are returned as `unavailable` with the reason, never as a stage.
* Probabilities are the model's softmax output. They are NOT calibrated confidence (`probabilities_calibrated: false`).
* A context model needs `future` epochs after the centre epoch: its output for epoch k is only available once epoch
  k+future has been recorded (see `inference_delay_s`). Neighbours that are missing/unusable are masked.
"""
from __future__ import annotations

import json
from datetime import datetime, timedelta
from pathlib import Path

import numpy as np
import soundfile as sf
import torch

from .audio import EPOCH_S, EPOCH_SAMPLES, REASON_SHORT, TARGET_SR, QualityConfig, assess_epoch, resample, split_epochs, to_mono
from .checkpoint import ModelNotTrainedError, load_checkpoint
from .features import encode_epochs, load_encoder, pick_device
from .labels import ID_TO_STAGE
from .train import window_sizes


def _context_predict(model, kind: str, hp: dict, feats: np.ndarray, usable: np.ndarray, device) -> np.ndarray:
    """Probabilities (n, 4) for every usable epoch; NaN rows for unusable ones."""
    n = len(feats)
    past, future = window_sizes(kind, hp)
    probs = np.full((n, 4), np.nan, dtype=np.float32)
    idx = np.flatnonzero(usable)
    if len(idx) == 0:
        return probs
    t, d = feats.shape[1:]
    with torch.no_grad():
        for lo in range(0, len(idx), 64):
            batch = idx[lo:lo + 64]
            x = np.zeros((len(batch), past + 1 + future, t, d), dtype=np.float32)
            m = np.zeros((len(batch), past + 1 + future), dtype=bool)
            for b, c in enumerate(batch):
                for j, e in enumerate(range(c - past, c + future + 1)):
                    if 0 <= e < n and usable[e]:
                        x[b, j], m[b, j] = feats[e], True
            logits = model(torch.from_numpy(x).to(device), torch.from_numpy(m).to(device))
            probs[batch] = torch.softmax(logits, -1).cpu().numpy()
    return probs


def infer_wav(wav_path: str | Path, checkpoint: str | Path, *, device: str = "auto", start_time: str | None = None,
              allow_synthetic: bool = False, encoder_path: str | None = None) -> dict:
    model, meta = load_checkpoint(checkpoint, allow_synthetic=allow_synthetic)   # raises ModelNotTrainedError
    dev = pick_device(device)
    model.to(dev)
    enc_cfg = meta["encoder"]
    cfg = {"encoder": enc_cfg, "audio": meta["preprocessing"]["audio"], "quality": meta["preprocessing"]["quality"]}
    qcfg = QualityConfig.from_dict(meta["preprocessing"]["quality"])
    if meta["preprocessing"]["audio"]["sample_rate"] != TARGET_SR:
        raise ModelNotTrainedError("checkpoint was trained with a different sample rate")

    data, sr = sf.read(str(wav_path), dtype="float32", always_2d=False)
    mono = to_mono(data)
    x16 = resample(mono, sr)
    n_full = x16.size // EPOCH_SAMPLES
    tail = x16.size - n_full * EPOCH_SAMPLES
    epochs = split_epochs(x16)

    qs = []
    for e in range(n_full):
        lo = int(round(e * EPOCH_S * sr))
        native = mono[lo:lo + EPOCH_S * sr]
        qs.append(assess_epoch(native, epochs[e], sr, qcfg))
    usable = np.array([q["valid"] for q in qs], dtype=bool)

    probs = np.full((n_full, 4), np.nan, dtype=np.float32)
    if usable.any():
        encoder = load_encoder({"encoder": enc_cfg}, dev, local_path=encoder_path)

        out = encode_epochs(encoder, epochs[usable], [meta["hparams"]["layer"]], enc_cfg["frame_pool"], dev)
        emb = out[meta["hparams"]["layer"]]
        full = np.zeros((n_full,) + emb.shape[1:], dtype=np.float32)
        full[usable] = emb
        probs = _context_predict(model, meta["model_kind"], meta["hparams"], full, usable, dev)

    t0 = datetime.fromisoformat(start_time) if start_time else None
    rows = []
    for e in range(n_full):
        row = {"epoch": e, "start_s": e * EPOCH_S, "end_s": (e + 1) * EPOCH_S,
               "input_quality": {k: (None if (isinstance(v, float) and not np.isfinite(v)) else v)
                                 for k, v in qs[e].items() if k != "valid"} | {"usable": bool(qs[e]["valid"])}}
        if t0:
            row["start_time"] = (t0 + timedelta(seconds=e * EPOCH_S)).isoformat()
            row["end_time"] = (t0 + timedelta(seconds=(e + 1) * EPOCH_S)).isoformat()
        if usable[e]:
            p = probs[e]
            row.update(status="predicted", stage=ID_TO_STAGE[int(p.argmax())],
                       probabilities={ID_TO_STAGE[i]: float(p[i]) for i in range(4)})
        else:
            row.update(status="unavailable", stage=None, probabilities=None, reason=qs[e]["reason"])
        rows.append(row)
    if tail:
        rows.append({"epoch": n_full, "start_s": n_full * EPOCH_S, "end_s": n_full * EPOCH_S + tail / TARGET_SR,
                     "status": "unavailable", "stage": None, "probabilities": None, "reason": REASON_SHORT,
                     "input_quality": {"usable": False}})
    kind, hp = meta["model_kind"], meta["hparams"]
    return {
        "schema": "sleepaudio.predictions.v1",
        "source_wav": str(wav_path), "input_sample_rate": int(sr), "duration_s": float(mono.size / sr),
        "provider": {"id": "drowse-hubert-research", "checkpoint": str(checkpoint), "model_kind": kind,
                     "encoder": enc_cfg["name"], "encoder_revision": enc_cfg["revision"],
                     "trained_utc": meta["created_utc"], "seed": meta["seed"]},
        "label_map": meta["label_map"],
        "probabilities_calibrated": False,
        "inference_delay_s": (hp["context_future"] * EPOCH_S + EPOCH_S) if kind == "context" else EPOCH_S,
        "epochs": rows,
    }


def write_predictions(result: dict, path: str | Path) -> None:
    Path(path).write_text(json.dumps(result, indent=1))
