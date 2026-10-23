"""Checkpoints carry everything needed to reproduce and to refuse misuse.

A checkpoint is a plain dict of tensors + JSON-serialisable metadata (loads with `weights_only=True`).
Inference refuses checkpoints that are missing, not marked `trained`, or marked `synthetic` (software-test fixtures).
"""
from __future__ import annotations

import datetime as dt
import json
import platform
from pathlib import Path

import numpy as np
import torch

from .labels import label_map_json
from .models import build_model

FORMAT_VERSION = 1


class ModelNotTrainedError(RuntimeError):
    """Raised instead of ever producing stages from an untrained / missing / synthetic-only model."""


def build_metadata(*, model_kind: str, hparams: dict, cfg: dict, d_in: int, class_weights: list[float] | None,
                   split_sha256: str | None, val_metrics: dict | None, epoch: int, seed: int,
                   synthetic: bool, trained: bool, extra: dict | None = None) -> dict:
    import transformers
    return {
        "format_version": FORMAT_VERSION,
        "created_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
        "trained": bool(trained),
        "synthetic": bool(synthetic),          # True = software-test fixture; inference refuses it
        "model_kind": model_kind,
        "hparams": hparams,
        "d_in": d_in,
        "label_map": label_map_json(),          # explicit stage name -> class id
        "encoder": dict(cfg["encoder"]),         # name, pinned revision, layers, frame_pool, dtype
        "preprocessing": {"audio": dict(cfg["audio"]), "quality": dict(cfg["quality"])},
        "training": dict(cfg["training"]),
        "seed": seed,
        "class_weights": class_weights,
        "split_sha256": split_sha256,
        "val_metrics": val_metrics,
        "epoch": epoch,
        "probabilities_calibrated": False,
        "libs": {"torch": torch.__version__, "transformers": transformers.__version__, "numpy": np.__version__,
                 "python": platform.python_version()},
        **(extra or {}),
    }


def save_checkpoint(path: str | Path, model: torch.nn.Module, meta: dict, extra_state: dict | None = None) -> None:
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    meta = json.loads(json.dumps(meta, default=float))      # plain python types so weights_only loading works
    tmp = path.with_suffix(path.suffix + ".tmp")
    torch.save({"model": model.state_dict(), "meta": meta, **(extra_state or {})}, tmp)
    tmp.replace(path)


def load_checkpoint(path: str | Path, allow_synthetic: bool = False, map_location="cpu"):
    """Returns `(model, meta)`; the model is in eval mode."""
    path = Path(path)
    if not path.exists():
        raise ModelNotTrainedError(f"model not trained: no checkpoint at {path}")
    blob = torch.load(path, map_location=map_location, weights_only=True)
    meta = blob["meta"]
    if meta.get("format_version") != FORMAT_VERSION:
        raise ModelNotTrainedError(f"unsupported checkpoint format {meta.get('format_version')}")
    if not meta.get("trained"):
        raise ModelNotTrainedError("model not trained: checkpoint is not marked trained")
    if meta.get("synthetic") and not allow_synthetic:
        raise ModelNotTrainedError("model not trained: this checkpoint was fit on synthetic test data only")
    if meta["label_map"] != label_map_json():
        raise ModelNotTrainedError(f"label mapping mismatch: checkpoint {meta['label_map']} vs code {label_map_json()}")
    model = build_model(meta["model_kind"], meta["d_in"], meta["hparams"])
    model.load_state_dict(blob["model"])
    model.eval()
    return model, meta
