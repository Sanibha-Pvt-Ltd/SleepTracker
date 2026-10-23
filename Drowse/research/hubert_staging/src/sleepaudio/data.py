"""Cached-embedding access and contextual windows.

Windows are built per split AFTER participants were assigned to splits, from that split's sessions only, and never
cross a session boundary. A window's centre epoch must have usable audio and a scored label; its neighbours only need
usable audio (otherwise they are masked).
"""
from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import torch
from torch.utils.data import Dataset

from .config import feature_fingerprint
from .features import shard_dir
from .labels import NUM_CLASSES, UNLABELED
from .preprocess import epoch_table_path, read_epoch_table


@dataclass
class SessionFeatures:
    session_id: str
    participant_id: str
    labels: np.ndarray           # (n,) int, UNLABELED where unscored
    avail: np.ndarray            # (n,) bool, usable audio (features exist)
    feats: np.ndarray            # (n, T, D) float16 memmap for the chosen layer
    rms_dbfs: np.ndarray         # (n,) float


def load_session(work: Path, session: dict, layer: int, cfg: dict) -> SessionFeatures:
    sid = session["session_id"]
    sdir = shard_dir(work, sid)
    meta = json.loads((sdir / "meta.json").read_text())
    if not meta.get("complete") or meta.get("fingerprint") != feature_fingerprint(cfg):
        raise FileNotFoundError(f"features for {sid} are missing, incomplete or from a different config")
    rows = read_epoch_table(epoch_table_path(work, sid))
    return SessionFeatures(
        session_id=sid, participant_id=session["participant_id"],
        labels=np.array([int(r["label"]) for r in rows]),
        avail=np.load(sdir / "avail.npy"),
        feats=np.load(sdir / f"L{layer}.npy", mmap_mode="r"),
        rms_dbfs=np.array([float(r["rms_dbfs"]) for r in rows]),
    )


def trainable_centres(s: SessionFeatures) -> np.ndarray:
    return np.flatnonzero(s.avail & (s.labels != UNLABELED))


def class_counts(sessions: list[SessionFeatures]) -> list[int]:
    counts = np.zeros(NUM_CLASSES, dtype=np.int64)
    for s in sessions:
        y = s.labels[trainable_centres(s)]
        counts += np.bincount(y, minlength=NUM_CLASSES)
    return counts.tolist()


def balanced_class_weights(counts: list[int]) -> list[float]:
    """Inverse-frequency weights from TRAINING counts only: w_c = N / (K * n_c); absent classes get weight 0."""
    n, k = sum(counts), sum(1 for c in counts if c > 0)
    return [n / (k * c) if c > 0 else 0.0 for c in counts]


class WindowDataset(Dataset):
    def __init__(self, sessions: list[SessionFeatures], past: int, future: int, centres_only_labeled: bool = True):
        self.sessions, self.past, self.future = sessions, past, future
        self.index: list[tuple[int, int]] = []
        for si, s in enumerate(sessions):
            centres = trainable_centres(s) if centres_only_labeled else np.flatnonzero(s.avail)
            self.index += [(si, int(c)) for c in centres]

    def __len__(self) -> int:
        return len(self.index)

    def window(self, si: int, c: int) -> tuple[np.ndarray, np.ndarray]:
        s = self.sessions[si]
        n = len(s.labels)
        idx = np.arange(c - self.past, c + self.future + 1)
        inside = (idx >= 0) & (idx < n)
        mask = np.zeros(len(idx), dtype=bool)
        mask[inside] = s.avail[idx[inside]]
        x = np.zeros((len(idx),) + s.feats.shape[1:], dtype=np.float32)
        for j in np.flatnonzero(mask):
            x[j] = s.feats[idx[j]]
        return x, mask

    def __getitem__(self, i: int):
        si, c = self.index[i]
        x, mask = self.window(si, c)
        return torch.from_numpy(x), torch.from_numpy(mask), int(self.sessions[si].labels[c]), i

    def labels(self) -> np.ndarray:
        return np.array([int(self.sessions[si].labels[c]) for si, c in self.index])

    def keys(self) -> list[tuple[str, int]]:
        return [(self.sessions[si].session_id, c) for si, c in self.index]
