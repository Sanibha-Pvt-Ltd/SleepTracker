"""Reading the *ambient* microphone channel of PSG-Audio EDF files.

Only the channel labelled `Mic`/`Microphone` (48 kHz, ambient condenser ~1 m above the head) is ever read. The
contact `Tracheal` channel, the 500 Hz `Snore` sensor, EEG/EOG/EMG/ECG and every other channel are never opened as
model input.
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Iterator

import numpy as np
import pyedflib

AMBIENT_LABELS = ("mic", "microphone")
FORBIDDEN_AUDIO_LABELS = ("tracheal", "snore")
MIN_AUDIO_SR = 16_000


class EdfError(ValueError):
    pass


@dataclass(frozen=True)
class EdfAudioInfo:
    path: str
    channel_index: int
    channel_label: str
    sample_rate: int
    n_samples: int
    start: datetime
    digital_min: int
    digital_max: int
    all_labels: tuple[str, ...]

    @property
    def duration_s(self) -> float:
        return self.n_samples / self.sample_rate


def inspect_edf(path: str | Path) -> EdfAudioInfo:
    """Header-only inspection; picks the ambient microphone channel and refuses anything ambiguous."""
    with pyedflib.EdfReader(str(path)) as f:
        labels = tuple(l.strip() for l in f.getSignalLabels())
        cands = [i for i, l in enumerate(labels) if l.lower() in AMBIENT_LABELS and f.getSampleFrequency(i) >= MIN_AUDIO_SR]
        if len(cands) != 1:
            raise EdfError(f"{path}: expected exactly one ambient microphone channel, found {len(cands)} in {labels}")
        i = cands[0]
        return EdfAudioInfo(
            path=str(path), channel_index=i, channel_label=labels[i], sample_rate=int(round(f.getSampleFrequency(i))),
            n_samples=int(f.getNSamples()[i]), start=f.getStartdatetime(),
            digital_min=int(f.getDigitalMinimum(i)), digital_max=int(f.getDigitalMaximum(i)), all_labels=labels,
        )


def read_blocks(info: EdfAudioInfo, block_seconds: int = 600, pad_seconds: float = 1.0
                ) -> Iterator[tuple[int, int, np.ndarray, int, int]]:
    """Yield `(core_start, core_end, samples, lead, trail)` blocks of integer ADC values (as float64 in [-1, 1)).

    `samples` holds the block plus up to `pad_seconds` of real signal on each side (`lead`/`trail` samples) so a
    resampling filter has context at block edges; the caller trims the padding after resampling.
    """
    block = block_seconds * info.sample_rate
    pad = int(pad_seconds * info.sample_rate)
    with pyedflib.EdfReader(info.path) as f:
        for core_start in range(0, info.n_samples, block):
            core_end = min(info.n_samples, core_start + block)
            lo, hi = max(0, core_start - pad), min(info.n_samples, core_end + pad)
            digital = f.readSignal(info.channel_index, start=lo, n=hi - lo, digital=True)
            yield core_start, core_end, digital.astype(np.float64) / 32768.0, core_start - lo, hi - core_end
