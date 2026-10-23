"""SYNTHETIC FIXTURES - FOR SOFTWARE TESTS ONLY.

Nothing here resembles real sleep data and nothing produced from it may be reported as a result. The fixtures mimic
the PSG-Audio file layout (Philips RML annotations; EDF with a 48 kHz `Mic` channel, a 500 Hz `Snore` sensor and a
48 kHz `Tracheal` contact microphone) so parsing, alignment, quality flagging and checkpoint handling can be tested.
"""
from __future__ import annotations

from datetime import datetime, timedelta
from pathlib import Path

import numpy as np
import pyedflib
import pytest

SR = 48_000
RML_TEMPLATE = """<?xml version="1.0" encoding="utf-8"?>
<PatientStudy StudyType="PSG" xmlns="http://www.respironics.com/PatientStudy.xsd">
  <Patient PatientType="Adult"><PatientDBID>{patient}</PatientDBID><Gender>Male</Gender></Patient>
  <Acquisition>
    <Sessions><Session>
      <RecordingStart>{start}</RecordingStart>
      <Duration>{duration}</Duration>
      <Segments>{segments}</Segments>
    </Session></Sessions>
  </Acquisition>
  <StagingData StagingDisplay="NeuroAdultAASM"><UserStaging><NeuroAdultAASMStaging>
{stages}
  </NeuroAdultAASMStaging></UserStaging></StagingData>
</PatientStudy>
"""


def write_rml(path: Path, patient: str, start: datetime, duration: int, stages: list[tuple[str, int]],
              segments: list[tuple[datetime, int]]) -> None:
    seg_xml = "".join(f"<Segment><StartTime>{s.isoformat()}</StartTime><Duration>{d}</Duration></Segment>" for s, d in segments)
    stage_xml = "\n".join(f'    <Stage Type="{t}" Start="{s}" />' for t, s in stages)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(RML_TEMPLATE.format(patient=patient, start=start.isoformat(), duration=duration,
                                        segments=seg_xml, stages=stage_xml), encoding="utf-8-sig")


def write_edf(path: Path, start: datetime, mic: np.ndarray) -> None:
    """`mic`: int16 digital samples at 48 kHz. Other channels are deliberately different so channel mix-ups show."""
    n_s = mic.size // SR
    tracheal = np.full(mic.size, 12_345, dtype=np.int32)           # constant: must never be read as audio
    snore = np.full(n_s * 500, 7, dtype=np.int32)
    heads = []
    for label, fs in (("Mic", SR), ("Snore", 500), ("Tracheal", SR)):
        heads.append({"label": label, "dimension": "a.u.", "sample_frequency": fs, "physical_min": -100.0,
                      "physical_max": 100.0, "digital_min": -32768, "digital_max": 32767, "transducer": "", "prefilter": ""})
    path.parent.mkdir(parents=True, exist_ok=True)
    w = pyedflib.EdfWriter(str(path), 3, file_type=pyedflib.FILETYPE_EDF)
    w.setSignalHeaders(heads)
    w.setStartdatetime(start)
    w.writeSamples([mic.astype(np.int32), snore, tracheal], digital=True)
    w.close()


def synth_mic(n_epochs: int, seed: int, bad: dict[int, str] | None = None) -> np.ndarray:
    """int16 'microphone' with per-epoch loudness; `bad` maps epoch -> 'zero'|'clip'|'constant'|'quiet'."""
    rng = np.random.default_rng(seed)
    out = np.zeros(n_epochs * 30 * SR, dtype=np.int16)
    for e in range(n_epochs):
        amp = 300 + 200 * (e % 4)
        seg = (rng.standard_normal(30 * SR) * amp).clip(-30000, 30000).astype(np.int16)
        kind = (bad or {}).get(e)
        if kind == "zero":
            seg[:] = 0
        elif kind == "clip":
            seg = np.where(np.arange(seg.size) // 24 % 2 == 0, 32767, -32768).astype(np.int16)
        elif kind == "constant":
            seg[:] = 5
        elif kind == "quiet":                                    # valid: very quiet but a real, varying signal
            seg = (rng.standard_normal(30 * SR) * 2.5).round().astype(np.int16)
        out[e * 30 * SR:(e + 1) * 30 * SR] = seg
    return out


STAGE_PATTERN = ["Wake", "NonREM1", "NonREM2", "NonREM2", "NonREM3", "NonREM3", "REM", "REM", "NonREM2", "Wake", "NonREM1", "REM"]


def make_session(raw: Path, sid: str, patient: str, n_epochs: int = 12, seed: int = 0, bad: dict[int, str] | None = None,
                 start: datetime | None = None, stages: list[tuple[str, int]] | None = None) -> None:
    start = start or datetime(2020, 3, 1, 23, 15, 0)
    dur = n_epochs * 30
    stages = stages or [(STAGE_PATTERN[e % len(STAGE_PATTERN)], e * 30) for e in range(n_epochs)]
    write_rml(raw / "APNEA_RML" / f"{sid}.rml", patient, start, dur, stages, [(start, dur)])
    write_edf(raw / "APNEA_EDF" / sid / f"{sid}[001].edf", start, synth_mic(n_epochs, seed, bad))


@pytest.fixture(scope="session")
def tiny_encoder_dir(tmp_path_factory) -> str:
    """A tiny randomly initialised HuBERT with the real conv front end (so frame counts match). Test-only."""
    from transformers import HubertConfig, HubertModel
    import torch
    torch.manual_seed(0)
    cfg = HubertConfig(hidden_size=32, num_hidden_layers=2, num_attention_heads=2, intermediate_size=64,
                       conv_dim=(8,) * 7, classifier_proj_size=16)
    d = tmp_path_factory.mktemp("tiny_hubert")
    HubertModel(cfg).save_pretrained(d)
    return str(d)


@pytest.fixture()
def tiny_cfg() -> dict:
    from sleepaudio.config import load_config
    cfg = load_config()
    cfg["encoder"]["layers"] = [1, 2]
    cfg["training"].update(hidden=16, batch_size=8, max_epochs=3, patience=3, layer=2, context_past=1, context_future=1)
    cfg["training"]["sweep"] = {"layer": [1, 2], "pool": ["mean", "attention"]}
    return cfg
