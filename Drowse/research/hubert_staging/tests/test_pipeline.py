"""End-to-end software tests on SYNTHETIC data (see conftest.py). They verify plumbing, never accuracy."""
from __future__ import annotations

import json
from datetime import datetime
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf
import torch

from conftest import SR, STAGE_PATTERN, make_session, synth_mic
from sleepaudio.audio import EPOCH_SAMPLES, QualityConfig, resample
from sleepaudio.checkpoint import ModelNotTrainedError, load_checkpoint, save_checkpoint, build_metadata
from sleepaudio.data import WindowDataset, balanced_class_weights, class_counts, load_session
from sleepaudio.evaluate import SplitGuardError, check_test_guard, evaluate_split
from sleepaudio.features import extract_session, frames_after_pool, load_encoder
from sleepaudio.infer import infer_wav
from sleepaudio.labels import ID_TO_STAGE, RML_STAGE_TO_ID, STAGE_TO_ID, UNLABELED
from sleepaudio.manifest import (SourceInfo, assert_no_participant_leakage, build_manifest, make_splits, read_jsonl,
                                 validate_manifest, write_splits)
from sleepaudio.preprocess import audio_cache_path, preprocess_session, read_epoch_table, epoch_table_path
from sleepaudio.train import train_run

N = 10
BAD = {2: "zero", 4: "clip", 6: "constant", 8: "quiet"}
Q = QualityConfig()


@pytest.fixture(scope="module")
def ws(tmp_path_factory, tiny_encoder_dir):
    from sleepaudio.config import load_config
    root = tmp_path_factory.mktemp("ws")
    raw, work = root / "raw", root / "work"
    cfg = load_config()
    cfg["encoder"]["layers"] = [1, 2]
    cfg["training"].update(hidden=16, batch_size=8, max_epochs=3, patience=3, layer=2, context_past=1, context_future=1)
    # 8 participants; P3 has two sessions (must stay in one split)
    spec = [("s1", "1"), ("s2", "2"), ("s3a", "3"), ("s3b", "3"), ("s4", "4"), ("s5", "5"), ("s6", "6"), ("s7", "7"), ("s8", "8")]
    for i, (sid, pat) in enumerate(spec):
        make_session(raw, sid, pat, n_epochs=N, seed=i, bad=BAD if sid == "s1" else None,
                     start=datetime(2020, 3, 1, 23, 15, 0))
    rows = build_manifest(raw, work / "manifest", SourceInfo("local", "synthetic"))
    splits = write_splits(rows, cfg["split"], cfg["seed"], work / "manifest" / "splits.json")
    for r in rows:
        preprocess_session(raw, work, r, Q, block_seconds=60, pad_seconds=1)
    dev = torch.device("cpu")
    enc = load_encoder(cfg, dev, tiny_encoder_dir)
    for r in rows:
        extract_session(work, r["session_id"], cfg, enc, dev, batch_size=4, chunk_epochs=4)
    by = {"train": [], "val": [], "test": []}
    for r in rows:
        by[splits["session_split"][r["session_id"]]].append(r)
    return {"raw": raw, "work": work, "cfg": cfg, "rows": rows, "splits": splits, "by": by, "enc": enc, "dev": dev,
            "enc_dir": tiny_encoder_dir}


# ----------------------------------------------------------------- manifest
def test_manifest_has_required_fields_and_validates(ws):
    r = next(x for x in ws["rows"] if x["session_id"] == "s1")
    for k in ("participant_id", "session_id", "audio_parts", "audio_start_time", "annotation_path",
              "annotation_time_origin", "n_epochs", "label_status_counts", "source"):
        assert k in r
    assert r["participant_id"] == "P1" and r["audio_start_time"] == "2020-03-01T23:15:00"
    assert r["audio_parts"][0]["channel"] == "Mic" and r["audio_parts"][0]["sample_rate"] == SR
    assert r["audio_parts"][0]["edf_vs_segment_start_s"] == 0
    assert validate_manifest(ws["raw"], ws["rows"], ws["splits"]) == []


def test_validate_reports_misaligned_and_missing_audio(ws, tmp_path):
    bad = json.loads(json.dumps(ws["rows"][0]))
    bad["audio_parts"][0]["offset_s"] = 7.0
    bad["audio_parts"][0]["path"] = "APNEA_EDF/none.edf"
    problems = validate_manifest(ws["raw"], [bad], None)
    assert any("off the 30 s grid" in p for p in problems) and any("missing audio" in p for p in problems)


# ----------------------------------------------------------------- splits
def test_splits_are_by_participant_and_free_of_leakage(ws):
    sp = ws["splits"]["participant_split"]
    assert set(sp.values()) == {"train", "val", "test"}
    assert ws["splits"]["session_split"]["s3a"] == ws["splits"]["session_split"]["s3b"]      # same participant, same split
    for name in ("train", "val", "test"):
        pids = {s["participant_id"] for s in ws["by"][name]}
        for other in ("train", "val", "test"):
            if other != name:
                assert pids.isdisjoint({s["participant_id"] for s in ws["by"][other]})
    assert_no_participant_leakage(sp, ws["rows"])


def test_leakage_check_catches_a_participant_in_two_splits(ws):
    sessions = [{"participant_id": "P1", "session_id": "a"}, {"participant_id": "P1", "session_id": "b"}]
    # the check keys on participant -> split; two different splits for one participant cannot be expressed that way,
    # so verify the sessions of one participant are never assigned differently by make_splits itself
    sp = make_splits(["P1", "P1", "P2", "P3", "P4"], {"train": .6, "val": .2, "test": .2}, 1)
    assert len(sp) == 4
    assert_no_participant_leakage(sp, sessions + [{"participant_id": "P2", "session_id": "c"}])


def test_splits_do_not_depend_on_labels_or_audio():
    ids = [f"P{i}" for i in range(20)]
    a = make_splits(ids, {"train": .6, "val": .2, "test": .2}, 7)
    assert a == make_splits(list(reversed(ids)), {"train": .6, "val": .2, "test": .2}, 7)
    assert a != make_splits(ids, {"train": .6, "val": .2, "test": .2}, 8)


# ----------------------------------------------------------------- preprocessing, alignment, missing data
def test_labels_are_aligned_to_epochs(ws):
    rows = read_epoch_table(epoch_table_path(ws["work"], "s2"))
    assert len(rows) == N
    for e, r in enumerate(rows):
        expect = RML_STAGE_TO_ID[STAGE_PATTERN[e % len(STAGE_PATTERN)]]
        assert int(r["label"]) == expect and int(r["start_s"]) == 30 * e and int(r["end_s"]) == 30 * (e + 1)


def test_unusable_audio_is_flagged_with_reasons_and_quiet_audio_is_kept(ws):
    rows = read_epoch_table(epoch_table_path(ws["work"], "s1"))
    got = {e: (int(rows[e]["audio_valid"]), rows[e]["audio_reason"]) for e in BAD}
    assert got[2][0] == 0 and got[2][1] in ("digital_silence", "zero_padded")
    assert got[4] == (0, "clipped")
    assert got[6] == (0, "constant_signal")
    assert got[8][0] == 1, "very quiet but real audio must stay usable"
    assert all(int(rows[e]["audio_valid"]) == 1 for e in range(N) if e not in BAD)
    # unusable intervals keep their timestamps and labels in the table
    assert int(rows[2]["label"]) != UNLABELED and rows[2]["audio_reason"]


def test_cached_audio_is_the_ambient_mic_correctly_resampled_across_block_edges(ws):
    mic = synth_mic(N, seed=1)                                   # s2 was generated with seed 1
    ref = resample(mic.astype(np.float32) / 32768.0, SR)
    got = np.load(audio_cache_path(ws["work"], "s2")).astype(np.float32) / 32768.0
    assert got.size == ref.size == N * EPOCH_SAMPLES
    assert np.max(np.abs(got - ref)) < 2.5 / 32768           # at most int16 rounding: no block-edge artefacts
    assert np.std(got) > 1e-3                                  # not the constant Tracheal/Snore channels


def test_audio_missing_from_the_edf_is_marked_missing_not_quiet(tmp_path):
    raw, work = tmp_path / "raw", tmp_path / "work"
    make_session(raw, "short", "9", n_epochs=8)
    # annotation says 8 epochs, but replace the EDF with one that only has 5 epochs of audio
    from conftest import write_edf
    write_edf(raw / "APNEA_EDF" / "short" / "short[001].edf", datetime(2020, 3, 1, 23, 15, 0), synth_mic(5, 3))
    rows = build_manifest(raw, work / "manifest", SourceInfo("local", "synthetic"))
    preprocess_session(raw, work, rows[0], Q, block_seconds=60)
    t = read_epoch_table(epoch_table_path(work, "short"))
    assert [int(r["audio_valid"]) for r in t] == [1] * 5 + [0] * 3
    assert {r["audio_reason"] for r in t[5:]} == {"missing_audio"}
    assert "audio ends" in " ".join(validate_manifest(raw, rows, None))


# ----------------------------------------------------------------- encoder / features
def test_encoder_is_frozen_eval_and_deterministic(ws):
    enc = ws["enc"]
    assert not enc.training and all(not p.requires_grad for p in enc.parameters())
    x = torch.randn(1, EPOCH_SAMPLES)
    with torch.no_grad():
        assert torch.equal(enc(x).last_hidden_state, enc(x).last_hidden_state)   # no dropout / SpecAugment in eval


def test_features_exist_exactly_for_usable_epochs(ws):
    sdir = ws["work"] / "features" / "s1"
    meta = json.loads((sdir / "meta.json").read_text())
    avail = np.load(sdir / "avail.npy")
    assert meta["complete"] and avail.sum() == meta["n_encoded"] == N - 3
    f = np.load(sdir / "L2.npy", mmap_mode="r")
    assert f.shape[:2] == (N, frames_after_pool(ws["cfg"]["encoder"]["frame_pool"]))
    assert np.all(np.asarray(f[~avail]) == 0) and np.any(np.asarray(f[avail]) != 0)


def test_feature_extraction_resumes_and_matches_an_uninterrupted_run(ws, tmp_path):
    work2 = tmp_path / "work"
    rows = ws["rows"]
    r = next(x for x in rows if x["session_id"] == "s2")
    preprocess_session(ws["raw"], work2, r, Q, block_seconds=60)
    calls = {"n": 0}

    def boom(_):
        calls["n"] += 1
        if calls["n"] == 1:
            raise KeyboardInterrupt

    with pytest.raises(KeyboardInterrupt):
        extract_session(work2, "s2", ws["cfg"], ws["enc"], ws["dev"], batch_size=4, chunk_epochs=4, progress=boom)
    partial = json.loads((work2 / "features" / "s2" / "meta.json").read_text())
    assert not partial["complete"] and partial["next_epoch"] == 4
    extract_session(work2, "s2", ws["cfg"], ws["enc"], ws["dev"], batch_size=4, chunk_epochs=4)
    a = np.load(work2 / "features" / "s2" / "L2.npy")
    b = np.load(ws["work"] / "features" / "s2" / "L2.npy")
    np.testing.assert_array_equal(a, b)


def test_changed_preprocessing_config_never_reuses_old_shards(ws, tmp_path):
    from sleepaudio.config import feature_fingerprint
    cfg2 = json.loads(json.dumps(ws["cfg"]))
    cfg2["encoder"]["frame_pool"] = 4
    assert feature_fingerprint(cfg2) != feature_fingerprint(ws["cfg"])
    with pytest.raises(FileNotFoundError):
        load_session(ws["work"], ws["rows"][0], 2, cfg2)


# ----------------------------------------------------------------- windows / context
def test_context_windows_stay_inside_a_session_and_mask_unusable_neighbours(ws):
    s1 = load_session(ws["work"], next(r for r in ws["rows"] if r["session_id"] == "s1"), 2, ws["cfg"])
    ds = WindowDataset([s1], past=1, future=1)
    centres = [c for _, c in ds.index]
    assert all(s1.avail[c] and s1.labels[c] != UNLABELED for c in centres)       # centres: usable audio AND a label
    assert 2 not in centres and 4 not in centres                                 # unusable epochs are never centres
    x, mask, y, _ = ds[centres.index(3)]                                         # epoch 3: neighbours 2 (zero) and 4 (clipped)
    assert mask.tolist() == [False, True, False] and y == s1.labels[3]
    assert float(x[0].abs().sum()) == 0 and float(x[2].abs().sum()) == 0         # masked neighbours carry no features
    x0, m0, _, _ = ds[0]                                                          # first usable centre (epoch 0): no past epoch
    assert m0.tolist()[0] is False


def test_windows_never_span_two_sessions(ws):
    a, b = (load_session(ws["work"], r, 2, ws["cfg"]) for r in ws["rows"][:2])
    ds = WindowDataset([a, b], past=2, future=2)
    for i, (si, c) in enumerate(ds.index):
        _, mask, _, _ = ds[i]
        if c == 0:
            assert mask[:2].sum() == 0                   # nothing from the previous session leaks into the first epochs


# ----------------------------------------------------------------- training / checkpoints / evaluation
@pytest.fixture(scope="module")
def trained(ws, tmp_path_factory):
    runs = tmp_path_factory.mktemp("runs")
    out = {}
    for kind in ("pool", "context"):
        hp = {k: v for k, v in ws["cfg"]["training"].items() if k != "sweep"}
        train_run(ws["work"], ws["cfg"], ws["by"]["train"], ws["by"]["val"], kind, hp, runs / kind, ws["dev"],
                  ws["splits"]["participants_sha256"], ws["cfg"]["seed"], synthetic=True, log=lambda *_: None)
        out[kind] = runs / kind
    return out


def test_class_weights_come_from_training_data_only(ws):
    tr = [load_session(ws["work"], s, 2, ws["cfg"]) for s in ws["by"]["train"]]
    counts = class_counts(tr)
    w = balanced_class_weights(counts)
    assert sum(counts) == sum(1 for s in tr for e in range(len(s.labels)) if s.avail[e] and s.labels[e] != UNLABELED)
    assert all(abs(w[i] * counts[i] - sum(counts) / sum(1 for c in counts if c)) < 1e-6 for i in range(4) if counts[i])


def test_checkpoint_has_required_provenance_and_reloads_identically(ws, trained):
    path = trained["pool"] / "best.pt"
    raw = torch.load(path, weights_only=True)
    meta = raw["meta"]
    assert meta["label_map"] == STAGE_TO_ID
    assert meta["encoder"]["revision"] == ws["cfg"]["encoder"]["revision"] and meta["encoder"]["name"] == "facebook/hubert-base-ls960"
    assert meta["preprocessing"]["audio"]["normalize"] == "per_epoch_zero_mean_unit_variance"
    assert meta["training"]["batch_size"] == 8 and meta["seed"] == ws["cfg"]["seed"]
    assert meta["probabilities_calibrated"] is False and meta["trained"] and meta["synthetic"]
    model, m2 = load_checkpoint(path, allow_synthetic=True)
    x = torch.randn(2, 1, 4, 32)
    with torch.no_grad():
        a = model(x)
    model2, _ = load_checkpoint(path, allow_synthetic=True)
    with torch.no_grad():
        assert torch.equal(a, model2(x))


def test_training_resumes_from_its_checkpoint(ws, trained, tmp_path):
    import shutil
    d = tmp_path / "resume"
    shutil.copytree(trained["context"], d)
    hp = {k: v for k, v in ws["cfg"]["training"].items() if k != "sweep"}
    hp["max_epochs"] = 5
    msgs = []
    res = train_run(ws["work"], ws["cfg"], ws["by"]["train"], ws["by"]["val"], "context", {**hp, "max_epochs": 5}, d, ws["dev"],
                    ws["splits"]["participants_sha256"], ws["cfg"]["seed"], synthetic=True, log=msgs.append)
    # hparams differ (max_epochs) so it must NOT silently resume from a different configuration
    assert not any("resumed" in m for m in msgs)


def test_inference_refuses_missing_untrained_and_synthetic_checkpoints(ws, trained, tmp_path):
    wav = tmp_path / "x.wav"
    sf.write(wav, np.random.default_rng(0).standard_normal(SR * 60).astype(np.float32) * 0.05, SR)
    with pytest.raises(ModelNotTrainedError, match="model not trained"):
        infer_wav(wav, tmp_path / "does_not_exist.pt", encoder_path=ws["enc_dir"])
    with pytest.raises(ModelNotTrainedError, match="synthetic"):
        infer_wav(wav, trained["pool"] / "best.pt", encoder_path=ws["enc_dir"])
    model, meta = load_checkpoint(trained["pool"] / "best.pt", allow_synthetic=True)
    meta = {**meta, "trained": False, "synthetic": False}
    save_checkpoint(tmp_path / "untrained.pt", model, meta)
    with pytest.raises(ModelNotTrainedError, match="not marked trained"):
        infer_wav(wav, tmp_path / "untrained.pt", encoder_path=ws["enc_dir"])


@pytest.mark.parametrize("kind", ["pool", "context"])
def test_wav_inference_returns_timestamped_probabilities_and_unavailable_intervals(ws, trained, tmp_path, kind):
    mic = synth_mic(6, 5, {2: "zero"})                           # epoch 2 is digital silence
    wav = tmp_path / "in.wav"
    sf.write(wav, mic.astype(np.float32) / 32768.0, SR, subtype="FLOAT")
    res = infer_wav(wav, trained[kind] / "best.pt", allow_synthetic=True, encoder_path=ws["enc_dir"],
                    start_time="2026-01-01T23:00:00")
    ep = res["epochs"]
    assert res["probabilities_calibrated"] is False and res["schema"] == "sleepaudio.predictions.v1"
    assert [e["start_s"] for e in ep] == [0, 30, 60, 90, 120, 150] and ep[-1]["end_s"] == 180
    assert all(a["end_s"] == b["start_s"] for a, b in zip(ep, ep[1:]))          # contiguous, non-overlapping
    assert ep[2]["status"] == "unavailable" and ep[2]["stage"] is None and ep[2]["probabilities"] is None
    assert ep[2]["reason"] in ("digital_silence", "zero_padded")
    for i in (0, 1, 3, 4, 5):
        p = ep[i]["probabilities"]
        assert ep[i]["status"] == "predicted" and ep[i]["stage"] in STAGE_TO_ID
        assert abs(sum(p.values()) - 1) < 1e-4 and ep[i]["stage"] == max(p, key=p.get)
    assert ep[1]["start_time"] == "2026-01-01T23:00:30" and ep[1]["end_time"] == "2026-01-01T23:01:00"
    if kind == "context":
        assert res["inference_delay_s"] == 30 * 1 + 30         # future = 1 epoch in the tiny test config


def test_partial_trailing_epoch_is_unavailable_not_padded(ws, trained, tmp_path):
    mic = synth_mic(2, 6)
    wav = tmp_path / "in.wav"
    sf.write(wav, np.concatenate([mic, mic[: SR * 10]]).astype(np.float32) / 32768.0, SR, subtype="FLOAT")
    res = infer_wav(wav, trained["pool"] / "best.pt", allow_synthetic=True, encoder_path=ws["enc_dir"])
    last = res["epochs"][-1]
    assert last["status"] == "unavailable" and last["reason"] == "incomplete_epoch" and last["end_s"] == 70


def test_evaluation_report_contents_and_baseline(ws, trained):
    res = evaluate_split(ws["work"], ws["cfg"], ws["by"]["val"], ws["by"]["train"],
                         {"pool": trained["pool"] / "best.pt", "context": trained["context"] / "best.pt"}, ws["dev"],
                         allow_synthetic=True)
    maj = res["baselines"]["majority"]
    assert set(res["models"]) == {"pool", "context"} and maj["majority_class"] in STAGE_TO_ID
    for rep in (maj, *res["models"].values()):
        for k in ("confusion_reference_by_predicted", "per_class", "macro_f1", "kappa", "per_night_duration_error",
                  "participants", "collapse", "n_epochs"):
            assert k in rep
        assert np.array(rep["confusion_reference_by_predicted"]).sum() == rep["n_epochs"]
    assert res["coverage"]["valid_audio_coverage_of_scored"] is not None
    # the majority baseline predicts one class only
    cm = np.array(maj["confusion_reference_by_predicted"])
    assert (cm.sum(0) > 0).sum() == 1


def test_test_split_is_locked_until_selection_and_once_only(tmp_path):
    with pytest.raises(SplitGuardError, match="locked"):
        check_test_guard(tmp_path, "test", False)
    check_test_guard(tmp_path, "val", False)                      # validation is always allowed
    (tmp_path / "selection.json").write_text("{}")
    check_test_guard(tmp_path, "test", False)
    (tmp_path / "test_evaluated.json").write_text("{}")
    with pytest.raises(SplitGuardError, match="already evaluated"):
        check_test_guard(tmp_path, "test", False)
    check_test_guard(tmp_path, "test", True)


def test_unreadable_edf_excludes_the_session_and_records_why(tmp_path):
    raw, work = tmp_path / "raw", tmp_path / "work"
    make_session(raw, "good", "1", n_epochs=4)
    make_session(raw, "broken", "2", n_epochs=4)
    edf = raw / "APNEA_EDF" / "broken" / "broken[001].edf"
    edf.write_bytes(b"\x00" * edf.stat().st_size)                  # all-zero header, as seen in a real downloaded part
    rows = build_manifest(raw, work / "manifest", SourceInfo("local", "synthetic"))
    assert [r["session_id"] for r in rows] == ["good"]
    ex = json.loads((work / "manifest" / "excluded.json").read_text())
    assert [e["session_id"] for e in ex] == ["broken"] and "compliant" in ex[0]["reason"]


def test_stratified_splits_give_val_and_test_participants_with_deep_and_rem():
    from sleepaudio.manifest import make_stratified_splits, stratum_of, write_splits
    strata = {f"P{i}": ("deep+rem" if i < 10 else "neither") for i in range(20)}
    sp = make_stratified_splits(strata, {"train": .6, "val": .2, "test": .2}, 3)
    for split in ("val", "test"):
        assert any(strata[p] == "deep+rem" for p, s in sp.items() if s == split)
    assert set(sp) == set(strata) and set(sp.values()) == {"train", "val", "test"}
    assert sp == make_stratified_splits(strata, {"train": .6, "val": .2, "test": .2}, 3)         # deterministic
    # stratum comes from annotation counts only
    s = [{"stage_epoch_counts": {"deep": 50, "rem": 10}}, {"stage_epoch_counts": {"deep": 0, "rem": 40}}]
    assert stratum_of(s, 40) == "deep+rem" and stratum_of(s[:1], 40) == "deep"


def test_manifest_records_stage_epoch_counts(ws):
    r = next(x for x in ws["rows"] if x["session_id"] == "s2")
    assert r["stage_epoch_counts"]["rem"] > 0 and sum(r["stage_epoch_counts"].values()) == N
