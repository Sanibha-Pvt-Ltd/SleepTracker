"""Parser for PSG-Audio `.rml` files (Philips Respironics Sleepware G3 PatientStudy XML).

Verified against real files of the PSG-Audio v3 release (see docs/DATA.md): stages are
`<Stage Type="NonREM2" Start="300"/>` elements in `StagingData/UserStaging/*Staging`, `Start` in seconds from
`Session/RecordingStart`; a stage lasts until the next element and the last one until `Session/Duration`.
Any stage type that is neither mapped nor listed as unscored raises, so a schema surprise cannot silently
become a label.
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

from lxml import etree

from .labels import RML_STAGE_TO_ID, RML_UNSCORED_TYPES, UNLABELED

EPOCH_S = 30


class RmlError(ValueError):
    pass


@dataclass(frozen=True)
class StageInterval:
    start_s: float
    end_s: float
    rml_type: str


@dataclass(frozen=True)
class Segment:
    start: datetime
    duration_s: float


@dataclass(frozen=True)
class RmlStudy:
    path: str
    recording_start: datetime
    duration_s: float
    segments: tuple[Segment, ...]
    stages: tuple[StageInterval, ...]
    patient_db_id: str | None
    gender: str | None


def _local(tag: str) -> str:
    return tag.rsplit("}", 1)[-1]


def _find_all(root: etree._Element, name: str) -> list[etree._Element]:
    return [e for e in root.iter() if isinstance(e.tag, str) and _local(e.tag) == name]


def _text(root: etree._Element, name: str) -> str | None:
    for e in _find_all(root, name):
        if e.text and e.text.strip():
            return e.text.strip()
    return None


def parse_rml(path: str | Path) -> RmlStudy:
    path = Path(path)
    try:
        root = etree.parse(str(path)).getroot()
    except etree.XMLSyntaxError as e:  # includes the UTF-8 BOM case handled by lxml
        raise RmlError(f"{path}: not valid XML: {e}") from e

    sessions = _find_all(root, "Session")
    if len(sessions) != 1:
        raise RmlError(f"{path}: expected exactly one <Session>, found {len(sessions)}")
    session = sessions[0]
    start_txt = _text(session, "RecordingStart")
    dur_txt = _text(session, "Duration")
    if start_txt is None or dur_txt is None:
        raise RmlError(f"{path}: Session has no RecordingStart/Duration")
    recording_start = datetime.fromisoformat(start_txt)
    duration_s = float(dur_txt)

    segments: list[Segment] = []
    for seg in _find_all(session, "Segment"):
        st, du = _text(seg, "StartTime"), _text(seg, "Duration")
        if st is None or du is None:
            raise RmlError(f"{path}: Segment without StartTime/Duration")
        segments.append(Segment(datetime.fromisoformat(st), float(du)))

    staging = [e for e in _find_all(root, "UserStaging")]
    if len(staging) != 1:
        raise RmlError(f"{path}: expected exactly one <UserStaging>, found {len(staging)}")
    raw = [(float(e.get("Start")), e.get("Type")) for e in _find_all(staging[0], "Stage")]
    if not raw:
        raise RmlError(f"{path}: no <Stage> elements")
    starts = [s for s, _ in raw]
    if starts != sorted(starts) or len(set(starts)) != len(starts):
        raise RmlError(f"{path}: stage starts are not strictly increasing")
    intervals: list[StageInterval] = []
    for i, (start, typ) in enumerate(raw):
        if typ not in RML_STAGE_TO_ID and typ not in RML_UNSCORED_TYPES:
            raise RmlError(f"{path}: unknown stage type {typ!r}")
        end = raw[i + 1][0] if i + 1 < len(raw) else duration_s
        if end > start:
            intervals.append(StageInterval(start, end, typ))

    return RmlStudy(
        path=str(path), recording_start=recording_start, duration_s=duration_s,
        segments=tuple(segments), stages=tuple(intervals),
        patient_db_id=_text(root, "PatientDBID"), gender=_text(root, "Gender"),
    )


def epoch_labels(stages: tuple[StageInterval, ...] | list[StageInterval], n_epochs: int,
                 epoch_s: int = EPOCH_S) -> list[tuple[int, str, str]]:
    """Per non-overlapping epoch `[k*epoch_s, (k+1)*epoch_s)`: `(label_id, rml_type, status)`.

    `status` is `ok`, `unscored` (NotScored/QuietSleep), `mixed` (more than one stage inside the epoch) or
    `no_annotation`. Only `ok` epochs carry a label id; all others get `UNLABELED`.
    """
    out: list[tuple[int, str, str]] = []
    for k in range(n_epochs):
        lo, hi = k * epoch_s, (k + 1) * epoch_s
        covering = [s for s in stages if s.start_s < hi and s.end_s > lo]
        if not covering:
            out.append((UNLABELED, "", "no_annotation"))
            continue
        fully = [s for s in covering if s.start_s <= lo and s.end_s >= hi]
        if len(covering) > 1 or not fully:
            out.append((UNLABELED, "+".join(s.rml_type for s in covering), "mixed"))
            continue
        typ = fully[0].rml_type
        if typ in RML_STAGE_TO_ID:
            out.append((RML_STAGE_TO_ID[typ], typ, "ok"))
        else:
            out.append((UNLABELED, typ, "unscored"))
    return out
