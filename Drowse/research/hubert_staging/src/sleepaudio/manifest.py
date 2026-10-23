"""Session manifest (header + annotation level, no audio decoding), participant split, and validation."""
from __future__ import annotations

import hashlib
import json
import random
import re
from dataclasses import dataclass
from pathlib import Path

from .edf import EdfError, inspect_edf
from .labels import ID_TO_STAGE
from .rml import RmlError, epoch_labels, parse_rml

DATASET = "PSG-Audio"
EDF_PART = re.compile(r"\[(\d+)\]\.edf$", re.IGNORECASE)


@dataclass
class SourceInfo:
    """Where the raw files came from. The official host is scidb.cn; a mirror must be named explicitly."""
    kind: str                       # "official" | "unofficial_mirror" | "local"
    detail: str = ""


def _jsonl_write(path: Path, rows: list[dict]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text("".join(json.dumps(r, sort_keys=True) + "\n" for r in rows))
    tmp.replace(path)


def read_jsonl(path: str | Path) -> list[dict]:
    return [json.loads(line) for line in Path(path).read_text().splitlines() if line.strip()]


def discover_sessions(raw_root: str | Path, only: list[str] | None = None) -> list[str]:
    """Session ids (RML file stems) that have an annotation file and at least one EDF part."""
    raw_root = Path(raw_root)
    ids = []
    for rml in sorted((raw_root / "APNEA_RML").glob("*.rml")):
        sid = rml.stem
        if only is not None and sid not in only:
            continue
        if list((raw_root / "APNEA_EDF" / sid).glob("*.edf")):
            ids.append(sid)
    return ids


def build_session_record(raw_root: Path, session_id: str, source: SourceInfo) -> dict:
    rml_path = raw_root / "APNEA_RML" / f"{session_id}.rml"
    study = parse_rml(rml_path)
    edfs = sorted((raw_root / "APNEA_EDF" / session_id).glob("*.edf"),
                  key=lambda p: int(EDF_PART.search(p.name).group(1)))  # type: ignore[union-attr]
    parts = []
    for edf in edfs:
        idx = int(EDF_PART.search(edf.name).group(1))  # type: ignore[union-attr]
        info = inspect_edf(edf)
        if idx - 1 >= len(study.segments):
            raise EdfError(f"{edf}: part {idx} has no matching <Segment> in the annotation file")
        seg = study.segments[idx - 1]
        offset = (seg.start - study.recording_start).total_seconds()
        parts.append({
            "path": str(edf.relative_to(raw_root)), "part": idx, "channel": info.channel_label,
            "sample_rate": info.sample_rate, "n_samples": info.n_samples, "audio_duration_s": info.duration_s,
            "edf_start": info.start.isoformat(), "segment_start": seg.start.isoformat(),
            "segment_duration_s": seg.duration_s,
            "offset_s": offset,                                    # audio start relative to recording start
            "edf_vs_segment_start_s": (info.start - seg.start).total_seconds(),
        })
    n_epochs = int(study.duration_s // 30)
    labels = epoch_labels(study.stages, n_epochs)
    status_counts: dict[str, int] = {}
    for _, _, st in labels:
        status_counts[st] = status_counts.get(st, 0) + 1
    return {
        "dataset": DATASET,
        "participant_id": f"P{study.patient_db_id}" if study.patient_db_id else f"S{session_id}",
        "session_id": session_id,
        "source": {"kind": source.kind, "detail": source.detail},
        "annotation_path": str(rml_path.relative_to(raw_root)),
        "annotation_time_origin": "Session/RecordingStart",
        "audio_start_time": study.recording_start.isoformat(),
        "audio_parts": parts,
        "duration_s": study.duration_s,
        "n_epochs": n_epochs,
        "epoch_seconds": 30,
        "label_status_counts": status_counts,
        "stage_epoch_counts": {ID_TO_STAGE[l]: sum(1 for x, _, _ in labels if x == l) for l in ID_TO_STAGE},
    }


def build_manifest(raw_root: str | Path, out_dir: str | Path, source: SourceInfo, only: list[str] | None = None) -> list[dict]:
    """Sessions whose files cannot be read (corrupt EDF header, bad annotation) are NOT silently dropped: they are
    written to `excluded.json` with the reason, and left out of the manifest (and therefore of every split)."""
    raw_root = Path(raw_root)
    rows, excluded = [], []
    for sid in discover_sessions(raw_root, only):
        try:
            rows.append(build_session_record(raw_root, sid, source))
        except (EdfError, RmlError, OSError) as e:
            excluded.append({"session_id": sid, "reason": str(e)[:300]})
    _jsonl_write(Path(out_dir) / "sessions.jsonl", rows)
    (Path(out_dir) / "excluded.json").write_text(json.dumps(excluded, indent=1))
    for ex in excluded:
        print(f"EXCLUDED {ex['session_id']}: {ex['reason']}")
    return rows


# ---------------------------------------------------------------- splits

def make_splits(participants: list[str], fractions: dict[str, float], seed: int) -> dict[str, str]:
    """Participant -> split. Depends only on participant ids and the seed (never on audio or labels).

    Every split gets at least one participant when there are >= 3 participants.
    """
    ids = sorted(set(participants))
    rng = random.Random(seed)
    rng.shuffle(ids)
    n = len(ids)
    n_val = max(1, round(n * fractions["val"])) if n >= 3 else 0
    n_test = max(1, round(n * fractions["test"])) if n >= 3 else 0
    n_train = n - n_val - n_test
    if n >= 3 and n_train < 1:
        raise ValueError("not enough participants for three splits")
    out: dict[str, str] = {}
    for i, pid in enumerate(ids):
        out[pid] = "train" if i < n_train else ("val" if i < n_train + n_val else "test")
    return out


def assert_no_participant_leakage(split_of_participant: dict[str, str], sessions: list[dict]) -> None:
    """Every session of a participant must be in that participant's split; no participant in two splits."""
    seen: dict[str, str] = {}
    for s in sessions:
        pid = s["participant_id"]
        sp = split_of_participant[pid]
        if seen.setdefault(pid, sp) != sp:
            raise AssertionError(f"participant {pid} appears in splits {seen[pid]} and {sp}")


def stratum_of(sessions: list[dict], min_epochs: int) -> str:
    """Participant stratum from annotation counts only: which of Deep / REM they have at least `min_epochs` epochs of."""
    deep = sum(s["stage_epoch_counts"].get("deep", 0) for s in sessions)
    rem = sum(s["stage_epoch_counts"].get("rem", 0) for s in sessions)
    return ("deep" if deep >= min_epochs else "") + ("+rem" if rem >= min_epochs else "") or "neither"


def make_stratified_splits(strata: dict[str, str], fractions: dict[str, float], seed: int) -> dict[str, str]:
    """Like `make_splits`, but each stratum is split on its own so the validation and test splits each contain
    participants with Deep and REM. In the "deep+rem" stratum val and test get at least one participant (when >= 3)."""
    out: dict[str, str] = {}
    rng = random.Random(seed)
    for stratum in sorted(set(strata.values())):
        ids = sorted(p for p, s in strata.items() if s == stratum)
        rng.shuffle(ids)
        n = len(ids)
        n_val, n_test = round(n * fractions["val"]), round(n * fractions["test"])
        if stratum == "deep+rem" and n >= 3:
            n_val, n_test = max(1, n_val), max(1, n_test)
        n_val, n_test = min(n_val, n), min(n_test, n - min(n_val, n))
        for i, pid in enumerate(ids):
            out[pid] = "val" if i < n_val else ("test" if i < n_val + n_test else "train")
    return out


def write_splits(sessions: list[dict], fractions: dict[str, float], seed: int, path: str | Path,
                 stratify: bool = False, min_stratum_epochs: int = 40) -> dict:
    by_participant: dict[str, list[dict]] = {}
    for s in sessions:
        by_participant.setdefault(s["participant_id"], []).append(s)
    strata = None
    if stratify:
        strata = {p: stratum_of(ss, min_stratum_epochs) for p, ss in by_participant.items()}
        split = make_stratified_splits(strata, fractions, seed)
    else:
        split = make_splits([s["participant_id"] for s in sessions], fractions, seed)
    assert_no_participant_leakage(split, sessions)
    payload = {
        "seed": seed, "fractions": fractions, "participant_split": split,
        "session_split": {s["session_id"]: split[s["participant_id"]] for s in sessions},
        "participants_sha256": hashlib.sha256(json.dumps(sorted(split.items())).encode()).hexdigest(),
        "stratified": stratify, "strata": strata,
        "note": ("Stratified by whether the participant has Deep / REM annotations (annotation counts only; no audio or "
                 "features were looked at)." if stratify else
                 "Assigned from participant ids only, before any audio, label or feature was looked at."),
    }
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_text(json.dumps(payload, indent=1, sort_keys=True))
    return payload


# ---------------------------------------------------------------- validation

def validate_manifest(raw_root: str | Path, sessions: list[dict], splits: dict | None = None,
                      max_edf_segment_skew_s: float = 1.0) -> list[str]:
    """Returns a list of human-readable problems (empty list = manifest is consistent)."""
    raw_root = Path(raw_root)
    problems: list[str] = []
    ids = [s["session_id"] for s in sessions]
    if len(ids) != len(set(ids)):
        problems.append("duplicate session ids")
    for s in sessions:
        sid = s["session_id"]
        if not (raw_root / s["annotation_path"]).exists():
            problems.append(f"{sid}: annotation file missing")
        try:
            parse_rml(raw_root / s["annotation_path"])
        except RmlError as e:
            problems.append(str(e))
        if not s["audio_parts"]:
            problems.append(f"{sid}: no audio parts")
        prev_end = None
        for p in s["audio_parts"]:
            if not (raw_root / p["path"]).exists():
                problems.append(f"{sid}: missing audio file {p['path']}")
            if p["sample_rate"] < 16_000:
                problems.append(f"{sid}: part {p['part']} sample rate {p['sample_rate']} is not a microphone")
            if abs(p["edf_vs_segment_start_s"]) > max_edf_segment_skew_s:
                problems.append(f"{sid}: part {p['part']} EDF start differs from the annotation segment by "
                                f"{p['edf_vs_segment_start_s']} s")
            if p["offset_s"] % 30:
                problems.append(f"{sid}: part {p['part']} starts {p['offset_s']} s into the recording, off the 30 s grid")
            if prev_end is not None and p["offset_s"] < prev_end - 1e-6:
                problems.append(f"{sid}: part {p['part']} overlaps the previous part")
            prev_end = p["offset_s"] + p["audio_duration_s"]
        if s["duration_s"] and s["audio_parts"]:
            audio_end = max(p["offset_s"] + p["audio_duration_s"] for p in s["audio_parts"])
            if audio_end < s["duration_s"] - 60:
                problems.append(f"{sid}: audio ends {s['duration_s'] - audio_end:.0f} s before the annotated recording")
    if splits is not None:
        try:
            assert_no_participant_leakage(splits["participant_split"], sessions)
        except AssertionError as e:
            problems.append(str(e))
        missing = [s["participant_id"] for s in sessions if s["participant_id"] not in splits["participant_split"]]
        if missing:
            problems.append(f"participants without a split: {sorted(set(missing))}")
    return problems
