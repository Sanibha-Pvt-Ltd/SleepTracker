from __future__ import annotations

import glob
from datetime import datetime
from pathlib import Path

import numpy as np
import pytest

from sleepaudio.audio import (EPOCH_SAMPLES, QualityConfig, assess_epoch, normalize_waveform, resample, split_epochs)
from sleepaudio.labels import ID_TO_STAGE, STAGE_TO_ID, UNLABELED
from sleepaudio.rml import RmlError, epoch_labels, parse_rml

from conftest import make_session, write_rml

Q = QualityConfig()


# ----------------------------------------------------------------- labels
def test_label_mapping_is_explicit_and_collapses_n1_n2():
    from sleepaudio.labels import RML_STAGE_TO_ID
    assert STAGE_TO_ID == {"awake": 0, "light": 1, "deep": 2, "rem": 3}
    assert RML_STAGE_TO_ID["NonREM1"] == RML_STAGE_TO_ID["NonREM2"] == STAGE_TO_ID["light"]
    assert RML_STAGE_TO_ID["NonREM3"] == STAGE_TO_ID["deep"]
    assert RML_STAGE_TO_ID["Wake"] == 0 and RML_STAGE_TO_ID["REM"] == 3


def test_epoch_labels_align_to_30s_grid(tmp_path):
    start = datetime(2020, 1, 1, 22, 0, 0)
    stages = [("Wake", 0), ("NonREM1", 60), ("NonREM2", 90), ("NonREM3", 150), ("REM", 240), ("NotScored", 270)]
    write_rml(tmp_path / "s.rml", "7", start, 300, stages, [(start, 300)])
    study = parse_rml(tmp_path / "s.rml")
    got = epoch_labels(study.stages, int(study.duration_s // 30))
    assert [l for l, _, _ in got] == [0, 0, 1, 1, 1, 2, 2, 2, 3, UNLABELED]
    assert got[0][0] == STAGE_TO_ID["awake"] and got[1][0] == STAGE_TO_ID["awake"]       # 0-60 s Wake
    assert got[2][0] == STAGE_TO_ID["light"]                                              # 60-90 N1
    assert got[3][0] == STAGE_TO_ID["light"] and got[4][0] == STAGE_TO_ID["light"]        # 90-150 N2 -> light
    assert got[5][0] == STAGE_TO_ID["deep"]                                               # 150-240 N3
    assert got[8][0] == STAGE_TO_ID["rem"]                                                # 240-270 REM
    assert got[9] == (UNLABELED, "NotScored", "unscored")                                 # excluded, kept in table


def test_stage_change_inside_an_epoch_is_marked_mixed_not_labelled(tmp_path):
    start = datetime(2020, 1, 1, 22, 0, 0)
    write_rml(tmp_path / "s.rml", "7", start, 120, [("Wake", 0), ("NonREM2", 45)], [(start, 120)])
    s = parse_rml(tmp_path / "s.rml")
    got = epoch_labels(s.stages, 4)
    assert got[1][2] == "mixed" and got[1][0] == UNLABELED          # epoch [30, 60) holds two stages
    assert got[2][0] == STAGE_TO_ID["light"]


def test_unknown_stage_type_fails_loudly(tmp_path):
    start = datetime(2020, 1, 1, 22, 0, 0)
    write_rml(tmp_path / "s.rml", "7", start, 60, [("Wake", 0), ("Mystery", 30)], [(start, 60)])
    with pytest.raises(RmlError):
        parse_rml(tmp_path / "s.rml")


REAL = sorted(glob.glob(str(Path(__file__).resolve().parents[1] / "data/raw/mirror/APNEA_RML/*.rml")))


@pytest.mark.skipif(not REAL, reason="real PSG-Audio annotations not downloaded")
def test_all_real_annotation_files_parse_on_the_30s_grid():
    off_grid = 0
    for f in REAL:
        s = parse_rml(f)
        assert s.duration_s > 0 and s.stages
        off_grid += any(x.start_s % 30 or x.end_s % 30 for x in s.stages[:-1])
    assert off_grid == 0


# ----------------------------------------------------------------- preprocessing consistency
def test_normalization_matches_the_hubert_feature_extractor():
    from transformers import Wav2Vec2FeatureExtractor
    fe = Wav2Vec2FeatureExtractor(feature_size=1, sampling_rate=16000, padding_value=0.0, do_normalize=True,
                                  return_attention_mask=False)          # = facebook/hubert-base-ls960 preprocessor_config.json
    x = np.random.default_rng(0).standard_normal(EPOCH_SAMPLES).astype(np.float32) * 0.01 + 0.003
    ref = fe(x, sampling_rate=16000, return_tensors="np").input_values[0]
    np.testing.assert_allclose(normalize_waveform(x), ref, rtol=1e-4, atol=1e-5)


def test_resampling_keeps_frequency_and_length():
    t = np.arange(48_000 * 3) / 48_000
    x = np.sin(2 * np.pi * 440 * t).astype(np.float32)
    y = resample(x, 48_000)
    assert y.size == 16_000 * 3
    spec = np.abs(np.fft.rfft(y))
    assert abs(np.argmax(spec) / 3 - 440) < 1.5
    y2 = resample(np.sin(2 * np.pi * 440 * np.arange(44_100 * 3) / 44_100).astype(np.float32), 44_100)
    assert y2.size == 16_000 * 3                                         # non-integer ratio handled by polyphase


def test_resampling_removes_content_above_nyquist():
    t = np.arange(48_000 * 2) / 48_000
    x = np.sin(2 * np.pi * 12_000 * t).astype(np.float32)               # above the new 8 kHz Nyquist
    assert np.sqrt(np.mean(resample(x, 48_000)[2000:-2000] ** 2)) < 0.01


def test_split_epochs_drops_partial_tail():
    assert split_epochs(np.zeros(EPOCH_SAMPLES * 2 + 5, dtype=np.float32)).shape == (2, EPOCH_SAMPLES)


# ----------------------------------------------------------------- quality
def _epoch(x: np.ndarray, sr: int = 48_000) -> dict:
    x16 = resample(x.astype(np.float32), sr)
    return assess_epoch(x.astype(np.float64), x16, sr, Q)


def _noise(amp: float) -> np.ndarray:
    return np.random.default_rng(1).standard_normal(48_000 * 30) * amp


def test_valid_quiet_audio_is_not_unusable():
    q = _epoch(np.round(_noise(2.5)) / 32768)                           # about -82 dBFS: very quiet, still real signal
    assert q["valid"] and q["reason"] is None and q["rms_dbfs"] < -80


def test_constant_zero_is_unusable():
    q = _epoch(np.zeros(48_000 * 30))
    assert not q["valid"] and q["reason"] == "digital_silence"


def test_partly_zero_padded_epoch_is_unusable():
    x = _noise(0.05)
    x[: 48_000 * 5] = 0                                                  # 5 s of exact zeros
    q = _epoch(x)
    assert not q["valid"] and q["reason"] == "zero_padded"


def test_constant_nonzero_signal_is_unusable():
    q = _epoch(np.full(48_000 * 30, 5 / 32768))
    assert not q["valid"] and q["reason"] == "constant_signal"


def test_clipped_epoch_is_unusable():
    x = _noise(0.05)
    x[::50] = 1.0
    q = _epoch(x)
    assert not q["valid"] and q["reason"] == "clipped"


def test_nan_is_corrupt():
    x = _noise(0.05)
    x[100] = np.nan
    q = assess_epoch(x, np.nan_to_num(resample(x.astype(np.float32), 48_000)), 48_000, Q)
    assert not q["valid"] and q["reason"] == "corrupt"


def test_wrong_length_is_incomplete():
    q = assess_epoch(np.zeros(10), np.zeros(10, dtype=np.float32), 48_000, Q)
    assert not q["valid"] and q["reason"] == "incomplete_epoch"
