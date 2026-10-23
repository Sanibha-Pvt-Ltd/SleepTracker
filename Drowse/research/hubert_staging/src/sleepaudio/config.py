"""Config loading. One YAML file defines preprocessing, encoder, quality and training settings."""
from __future__ import annotations

import hashlib
import json
from pathlib import Path

import yaml

DEFAULT_CONFIG = Path(__file__).resolve().parents[2] / "configs" / "default.yaml"


def load_config(path: str | Path | None = None) -> dict:
    return yaml.safe_load(Path(path or DEFAULT_CONFIG).read_text())


def feature_fingerprint(cfg: dict) -> str:
    """Hash of everything that changes the cached embeddings. A shard made with another fingerprint is never reused."""
    enc = cfg["encoder"]
    payload = {
        "encoder": enc["name"], "revision": enc["revision"], "layers": list(enc["layers"]),
        "frame_pool": enc["frame_pool"], "dtype": enc["dtype"],
        "sample_rate": cfg["audio"]["sample_rate"], "epoch_seconds": cfg["audio"]["epoch_seconds"],
        "normalize": cfg["audio"]["normalize"],
    }
    return hashlib.sha256(json.dumps(payload, sort_keys=True).encode()).hexdigest()[:16]
