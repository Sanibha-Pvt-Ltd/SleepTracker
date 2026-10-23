"""Per-session preprocessing: ambient mic -> mono 16 kHz int16 cache + per-epoch label/quality table.

The audio cache is on the session timeline (sample 0 = recording start, the origin of the annotation times).
Epoch k = `[30k, 30k+30)` s, non-overlapping. Time not covered by any EDF part stays zero in the cache and is flagged
`missing_audio` (it is never mistaken for a quiet room).
"""
from __future__ import annotations

import csv
import json
from pathlib import Path

import numpy as np

from .audio import (EPOCH_S, EPOCH_SAMPLES, REASON_MISSING, REASON_SHORT, TARGET_SR, QualityConfig, assess_epoch, resample)
from .edf import inspect_edf, read_blocks
from .labels import ID_TO_STAGE, UNLABELED
from .rml import epoch_labels, parse_rml

EPOCH_COLUMNS = ["session_id", "epoch", "start_s", "end_s", "label", "label_name", "rml_type", "label_status",
                 "audio_valid", "audio_reason", "rms_dbfs", "peak", "clipped_fraction", "zero_run_fraction"]


def audio_cache_path(work: Path, session_id: str) -> Path:
    return work / "audio16k" / f"{session_id}.npy"


def epoch_table_path(work: Path, session_id: str) -> Path:
    return work / "epochs" / f"{session_id}.csv"


def preprocess_session(raw_root: Path, work: Path, session: dict, qcfg: QualityConfig,
                       block_seconds: int = 600, pad_seconds: int = 1, force: bool = False) -> dict:
    sid = session["session_id"]
    table, cache = epoch_table_path(work, sid), audio_cache_path(work, sid)
    done = work / "epochs" / f"{sid}.done.json"
    if done.exists() and table.exists() and cache.exists() and not force:
        return json.loads(done.read_text())

    study = parse_rml(raw_root / session["annotation_path"])
    n_epochs = session["n_epochs"]
    labels = epoch_labels(study.stages, n_epochs)
    total16 = n_epochs * EPOCH_SAMPLES
    cache.parent.mkdir(parents=True, exist_ok=True)
    audio = np.lib.format.open_memmap(str(cache) + ".tmp.npy", mode="w+", dtype=np.int16, shape=(total16,))
    audio[:] = 0
    quality: list[dict | None] = [None] * n_epochs

    for part in session["audio_parts"]:
        info = inspect_edf(raw_root / part["path"])
        offset = part["offset_s"]
        if offset % EPOCH_S:
            raise ValueError(f"{sid}: part {part['part']} is not aligned to the {EPOCH_S} s epoch grid")
        if info.sample_rate % TARGET_SR:
            raise ValueError(f"{sid}: sample rate {info.sample_rate} is not an integer multiple of {TARGET_SR}")
        ratio = info.sample_rate // TARGET_SR
        first_epoch = int(offset // EPOCH_S)
        for core_start, core_end, samples, lead, trail in read_blocks(info, block_seconds, pad_seconds):
            y = resample(samples, info.sample_rate)                      # padded block at 16 kHz
            core16 = y[lead // ratio: lead // ratio + (core_end - core_start) // ratio]
            # absolute 16 kHz position of this block on the session timeline
            pos16 = int(offset * TARGET_SR) + core_start // ratio
            n = min(core16.size, total16 - pos16)
            if n > 0:
                audio[pos16: pos16 + n] = np.clip(np.rint(core16[:n] * 32768.0), -32768, 32767).astype(np.int16)
            # epochs that lie entirely inside this block's core
            e_lo = -(-(int(offset) + core_start // info.sample_rate) // EPOCH_S)
            e_hi = (int(offset) + core_end // info.sample_rate) // EPOCH_S
            if core_end == info.n_samples:
                e_hi = (int(offset * info.sample_rate) + core_end) // (EPOCH_S * info.sample_rate)
            for e in range(max(e_lo, first_epoch), min(e_hi, n_epochs)):
                n_lo = int((e * EPOCH_S - offset) * info.sample_rate) - core_start
                nat = samples[lead + n_lo: lead + n_lo + EPOCH_S * info.sample_rate]
                x16 = core16[n_lo // ratio: n_lo // ratio + EPOCH_SAMPLES]
                quality[e] = assess_epoch(nat, x16, info.sample_rate, qcfg)
    audio.flush()
    del audio
    Path(str(cache) + ".tmp.npy").replace(cache)

    rows = []
    for e in range(n_epochs):
        q = quality[e] or {"valid": False, "reason": REASON_MISSING, "rms_dbfs": float("nan"), "peak": float("nan"),
                           "clipped_fraction": float("nan"), "zero_run_fraction": float("nan")}
        lab, typ, status = labels[e]
        rows.append({
            "session_id": sid, "epoch": e, "start_s": e * EPOCH_S, "end_s": (e + 1) * EPOCH_S, "label": lab,
            "label_name": ID_TO_STAGE.get(lab, ""), "rml_type": typ, "label_status": status,
            "audio_valid": int(q["valid"]), "audio_reason": q["reason"] or "",
            "rms_dbfs": f"{q['rms_dbfs']:.2f}", "peak": f"{q['peak']:.5f}",
            "clipped_fraction": f"{q['clipped_fraction']:.6f}", "zero_run_fraction": f"{q['zero_run_fraction']:.6f}",
        })
    table.parent.mkdir(parents=True, exist_ok=True)
    with open(str(table) + ".tmp", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=EPOCH_COLUMNS)
        w.writeheader()
        w.writerows(rows)
    Path(str(table) + ".tmp").replace(table)

    summary = summarize_rows(rows)
    summary["session_id"] = sid
    done.write_text(json.dumps(summary, indent=1, sort_keys=True))
    return summary


def summarize_rows(rows: list[dict]) -> dict:
    n = len(rows)
    valid = [r for r in rows if int(r["audio_valid"])]
    labeled = [r for r in rows if int(r["label"]) != UNLABELED]
    trainable = [r for r in labeled if int(r["audio_valid"])]
    reasons: dict[str, int] = {}
    for r in rows:
        if not int(r["audio_valid"]):
            reasons[r["audio_reason"]] = reasons.get(r["audio_reason"], 0) + 1
    counts: dict[str, int] = {}
    for r in trainable:
        counts[r["label_name"]] = counts.get(r["label_name"], 0) + 1
    return {
        "n_epochs": n, "n_valid_audio": len(valid), "n_labeled": len(labeled), "n_trainable": len(trainable),
        "valid_audio_coverage": (len(valid) / n) if n else 0.0,
        "valid_audio_coverage_of_labeled": (len(trainable) / len(labeled)) if labeled else 0.0,
        "unusable_reasons": reasons, "trainable_label_counts": counts,
    }


def read_epoch_table(path: str | Path) -> list[dict]:
    with open(path, newline="") as f:
        return list(csv.DictReader(f))
