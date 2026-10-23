"""Audio preprocessing shared by dataset building and inference (one implementation, so training and inference agree).

Nothing here looks at labels. "Quiet" is not "unusable": only digital silence, zero padding, constant signal,
clipping and corrupt data are rejected.
"""
from __future__ import annotations

import math
from dataclasses import asdict, dataclass

import numpy as np
from scipy.signal import resample_poly

TARGET_SR = 16_000
EPOCH_S = 30
EPOCH_SAMPLES = TARGET_SR * EPOCH_S  # 480_000
#: wav2vec2/HuBERT conv stack: 20 ms hop, 25 ms receptive field -> frames for a 30 s epoch
FRAMES_PER_EPOCH = 1499


@dataclass(frozen=True)
class QualityConfig:
    zero_run_seconds: float = 0.1
    max_zero_run_fraction: float = 0.05
    max_clipped_fraction: float = 0.001
    clip_level: float = 0.9999
    digital_silence_dbfs: float = -120.0

    @classmethod
    def from_dict(cls, d: dict) -> "QualityConfig":
        return cls(**{k: d[k] for k in cls.__dataclass_fields__ if k in d})

    def to_dict(self) -> dict:
        return asdict(self)


# Reasons an epoch's audio is unusable for supervised staging / inference.
REASON_CORRUPT = "corrupt"
REASON_SILENCE = "digital_silence"
REASON_ZERO_PAD = "zero_padded"
REASON_CONSTANT = "constant_signal"
REASON_CLIPPED = "clipped"
REASON_MISSING = "missing_audio"
REASON_SHORT = "incomplete_epoch"


def to_mono(x: np.ndarray) -> np.ndarray:
    """(n,) or (n, channels) -> (n,) by averaging channels."""
    if x.ndim == 1:
        return x
    return x.mean(axis=1)


def resample(x: np.ndarray, sr_in: int, sr_out: int = TARGET_SR) -> np.ndarray:
    """Polyphase (anti-aliased) rational resampling. 48 kHz -> 16 kHz is an exact 1:3 ratio."""
    if sr_in == sr_out:
        return x.astype(np.float32, copy=False)
    g = math.gcd(int(sr_in), int(sr_out))
    y = resample_poly(x.astype(np.float64, copy=False), int(sr_out) // g, int(sr_in) // g)
    return y.astype(np.float32)


def normalize_waveform(x: np.ndarray) -> np.ndarray:
    """Zero mean / unit variance, identical to transformers' Wav2Vec2FeatureExtractor(do_normalize=True):
    `(x - mean) / sqrt(var + 1e-7)`. Required by `facebook/hubert-base-ls960`'s preprocessor_config.json.
    Applied per 30 s epoch. This removes absolute loudness; the unnormalised level is kept as `rms_dbfs`."""
    x = x.astype(np.float32, copy=False)
    return ((x - x.mean()) / np.sqrt(x.var() + 1e-7)).astype(np.float32)


def _zero_run_fraction(native: np.ndarray, min_run: int) -> float:
    zero = native == 0
    if not zero.any():
        return 0.0
    edges = np.diff(np.concatenate(([0], zero.astype(np.int8), [0])))
    starts, ends = np.flatnonzero(edges == 1), np.flatnonzero(edges == -1)
    runs = ends - starts
    return float(runs[runs >= min_run].sum()) / native.size


def assess_epoch(native: np.ndarray, x16: np.ndarray, native_sr: int, cfg: QualityConfig) -> dict:
    """Quality of one epoch.

    `native`: samples at the recording's own rate, scaled to [-1, 1) (integer ADC values / 32768 for EDF).
    `x16`: the same epoch resampled to 16 kHz. Returns a dict with `valid`, `reason` and the measurements
    `rms_dbfs`, `peak`, `clipped_fraction`, `zero_run_fraction`.
    """
    info = {"valid": False, "reason": None, "rms_dbfs": float("nan"), "peak": float("nan"),
            "clipped_fraction": float("nan"), "zero_run_fraction": float("nan")}
    if x16.size != EPOCH_SAMPLES:
        info["reason"] = REASON_SHORT
        return info
    if not (np.isfinite(native).all() and np.isfinite(x16).all()):
        info["reason"] = REASON_CORRUPT
        return info
    rms = float(np.sqrt(np.mean(native.astype(np.float64) ** 2)))
    peak = float(np.max(np.abs(native)))
    clipped = float(np.mean(np.abs(native) >= cfg.clip_level))
    zero_run = _zero_run_fraction(native, int(cfg.zero_run_seconds * native_sr))
    info.update(rms_dbfs=20 * math.log10(max(rms, 1e-12)), peak=peak, clipped_fraction=clipped,
                zero_run_fraction=zero_run)
    if peak == 0 or info["rms_dbfs"] < cfg.digital_silence_dbfs:
        info["reason"] = REASON_SILENCE
    elif zero_run > cfg.max_zero_run_fraction:
        info["reason"] = REASON_ZERO_PAD
    elif float(np.std(native)) == 0.0:
        info["reason"] = REASON_CONSTANT
    elif clipped > cfg.max_clipped_fraction:
        info["reason"] = REASON_CLIPPED
    else:
        info["valid"] = True
    return info


def split_epochs(x16: np.ndarray) -> np.ndarray:
    """(n,) -> (n_full_epochs, EPOCH_SAMPLES); a trailing partial epoch is dropped (reported by the caller)."""
    n = x16.size // EPOCH_SAMPLES
    return x16[: n * EPOCH_SAMPLES].reshape(n, EPOCH_SAMPLES)
