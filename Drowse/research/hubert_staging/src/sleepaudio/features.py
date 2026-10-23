"""Frozen HuBERT embedding extraction with resumable per-session shards.

The encoder is used strictly as a fixed feature extractor: `eval()` mode (no SpecAugment masking, no dropout),
`requires_grad_(False)` and `torch.no_grad()`.
"""
from __future__ import annotations

import json
import os
from pathlib import Path

import numpy as np
import torch

from .audio import EPOCH_SAMPLES, normalize_waveform
from .config import feature_fingerprint
from .preprocess import audio_cache_path, epoch_table_path, read_epoch_table


def pick_device(prefer: str = "auto") -> torch.device:
    """`auto` = CUDA if present, else CPU. Apple MPS is opt-in (`--device mps`): in torch 2.5.1 HuBERT's CNN front end
    does not run on MPS for 30 s inputs (see docs/RESULTS.md), so `auto` must not select it for the encoder."""
    if prefer != "auto":
        return torch.device(prefer)
    return torch.device("cuda" if torch.cuda.is_available() else "cpu")


def load_encoder(cfg: dict, device: torch.device, local_path: str | None = None):
    """Loads the pinned encoder revision. `local_path` overrides it for offline tests only (never for real runs)."""
    from transformers import HubertModel
    enc = cfg["encoder"]
    if local_path:
        model = HubertModel.from_pretrained(local_path)
    else:
        model = HubertModel.from_pretrained(enc["name"], revision=enc["revision"])
    model.eval()
    for p in model.parameters():
        p.requires_grad_(False)
    return model.to(device)


def frames_after_pool(frame_pool: int, n_samples: int = EPOCH_SAMPLES) -> int:
    frames = n_samples
    for k, s in zip((10, 3, 3, 3, 3, 2, 2), (5, 2, 2, 2, 2, 2, 2)):   # HuBERT conv feature extractor
        frames = (frames - k) // s + 1
    return frames // frame_pool


@torch.no_grad()
def encode_epochs(model, epochs: np.ndarray, layers: list[int], frame_pool: int, device: torch.device,
                  batch_size: int = 8) -> dict[int, np.ndarray]:
    """`epochs`: (n, EPOCH_SAMPLES) float waveforms at 16 kHz (already resampled, NOT normalised).

    Applies the checkpoint's per-input normalisation, runs the frozen encoder and returns, per requested hidden
    layer, `(n, frames // frame_pool, hidden)` float32 arrays (frames are mean-pooled in groups of `frame_pool`).
    """
    assert not model.training, "encoder must be in eval mode"
    out: dict[int, list[np.ndarray]] = {l: [] for l in layers}
    for i in range(0, len(epochs), batch_size):
        wav = np.stack([normalize_waveform(e) for e in epochs[i:i + batch_size]])
        hs = model(torch.from_numpy(wav).to(device), output_hidden_states=True).hidden_states
        for l in layers:
            h = hs[l]                                                   # (B, T, D)
            t = (h.shape[1] // frame_pool) * frame_pool
            pooled = h[:, :t].reshape(h.shape[0], t // frame_pool, frame_pool, h.shape[2]).mean(2)
            out[l].append(pooled.float().cpu().numpy())
    return {l: np.concatenate(v) for l, v in out.items()}


def shard_dir(work: Path, session_id: str) -> Path:
    return work / "features" / session_id


def extract_session(work: Path, session_id: str, cfg: dict, model, device: torch.device, batch_size: int = 8,
                    chunk_epochs: int = 32, progress=None) -> dict:
    """Extract and cache embeddings for every epoch with valid audio. Resumable at `chunk_epochs` granularity."""
    fp = feature_fingerprint(cfg)
    enc = cfg["encoder"]
    layers, pool = list(enc["layers"]), int(enc["frame_pool"])
    sdir = shard_dir(work, session_id)
    sdir.mkdir(parents=True, exist_ok=True)
    meta_path = sdir / "meta.json"
    rows = read_epoch_table(epoch_table_path(work, session_id))
    n = len(rows)
    avail = np.array([int(r["audio_valid"]) for r in rows], dtype=bool)

    meta = json.loads(meta_path.read_text()) if meta_path.exists() else None
    if meta and meta.get("fingerprint") == fp and meta.get("complete"):
        return meta
    resume = bool(meta and meta.get("fingerprint") == fp and meta.get("n_epochs") == n)
    t_frames = frames_after_pool(pool)
    dt = np.dtype(enc["dtype"])
    mm = {}
    for l in layers:
        p = sdir / f"L{l}.npy"
        if resume and p.exists():
            mm[l] = np.lib.format.open_memmap(p, mode="r+")
        else:
            mm[l] = np.lib.format.open_memmap(p, mode="w+", dtype=dt, shape=(n, t_frames, model.config.hidden_size))
    start = int(meta["next_epoch"]) if resume else 0
    np.save(sdir / "avail.npy", avail)

    audio = np.load(audio_cache_path(work, session_id), mmap_mode="r")
    todo = [e for e in range(n) if avail[e]]
    for lo in range(start, n, chunk_epochs):
        hi = min(n, lo + chunk_epochs)
        idx = [e for e in range(lo, hi) if avail[e]]
        if idx:
            wav = np.stack([np.asarray(audio[e * EPOCH_SAMPLES:(e + 1) * EPOCH_SAMPLES], dtype=np.float32) / 32768.0
                            for e in idx])
            feats = encode_epochs(model, wav, layers, pool, device, batch_size)
            for l in layers:
                assert feats[l].shape[1] == t_frames, (feats[l].shape, t_frames)
                mm[l][idx] = feats[l].astype(dt)
        for l in layers:
            mm[l].flush()
        tmp = meta_path.with_suffix(".tmp")
        tmp.write_text(json.dumps({"fingerprint": fp, "n_epochs": n, "next_epoch": hi, "complete": False}))
        os.replace(tmp, meta_path)
        if progress:
            progress(hi - lo)
    meta = {"fingerprint": fp, "n_epochs": n, "next_epoch": n, "complete": True, "layers": layers,
            "frame_pool": pool, "frames": t_frames, "n_encoded": int(avail.sum()), "encoder": enc["name"],
            "encoder_revision": enc["revision"], "dtype": enc["dtype"], "n_todo": len(todo)}
    meta_path.write_text(json.dumps(meta, indent=1))
    return meta
