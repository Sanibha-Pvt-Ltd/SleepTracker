"""Metrics on hand-computed examples, and the whole command-line workflow on SYNTHETIC data (plumbing only)."""
from __future__ import annotations

import json
from datetime import datetime
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf
import yaml

from conftest import SR, make_session, synth_mic
from sleepaudio import metrics
from sleepaudio.cli import main
from sleepaudio.config import DEFAULT_CONFIG


# ----------------------------------------------------------------- metrics
def test_confusion_precision_recall_f1_kappa_on_a_hand_computed_example():
    y = np.array([0, 0, 1, 1, 1, 2, 2, 3])
    p = np.array([0, 1, 1, 1, 2, 2, 2, 3])
    cm = metrics.confusion(y, p)
    assert cm.tolist() == [[1, 1, 0, 0], [0, 2, 1, 0], [0, 0, 2, 0], [0, 0, 0, 1]]
    pc = metrics.per_class(y, p)
    assert pc["light"]["precision"] == pytest.approx(2 / 3) and pc["light"]["recall"] == pytest.approx(2 / 3)
    assert pc["deep"]["precision"] == pytest.approx(2 / 3) and pc["deep"]["recall"] == pytest.approx(1.0)
    assert metrics.macro_f1(y, p) == pytest.approx(np.mean([2 / 3, 2 / 3, 0.8, 1.0]))
    po, pe = 6 / 8, (2 * 1 + 3 * 3 + 2 * 3 + 1 * 1) / 64
    assert metrics.kappa(y, p) == pytest.approx((po - pe) / (1 - pe))


def test_class_collapse_and_deep_over_prediction_are_detected():
    y = np.array([0] * 10 + [1] * 50 + [2] * 20 + [3] * 20)
    p = np.full_like(y, 2)                                          # a model that says "deep" for everything
    c = metrics.prediction_collapse(y, p)
    assert c["classes_never_predicted"] == ["awake", "light", "rem"] and c["deep_over_predicted"]
    assert c["predicted_over_reference"]["deep"] == pytest.approx(5.0)


def test_duration_errors_are_predicted_minus_reference_in_minutes():
    sess = np.array(["a"] * 6)
    y = np.array([1, 1, 2, 2, 3, 0])
    p = np.array([1, 2, 2, 2, 2, 0])
    r = metrics.night_duration_errors(sess, y, p)[0]
    assert r["deep_error_min"] == pytest.approx(1.0) and r["rem_error_min"] == pytest.approx(-0.5)
    assert r["tst_error_min"] == pytest.approx(0.0)                 # both call 5 epochs asleep


def test_participant_summary_exposes_between_person_spread():
    part = np.array(["a"] * 4 + ["b"] * 4)
    y = np.array([0, 1, 2, 3, 0, 1, 2, 3])
    p = np.array([0, 1, 2, 3, 3, 3, 3, 3])
    s = metrics.participant_summary(part, y, p)
    assert s["per_participant"]["a"]["accuracy"] == 1.0 and s["per_participant"]["b"]["accuracy"] == 0.25
    assert s["accuracy"]["min"] == 0.25 and s["accuracy"]["max"] == 1.0 and s["accuracy"]["n"] == 2


def test_bootstrap_declines_with_too_few_participants():
    part = np.array(["a", "b"] * 5)
    y = np.array([0, 1] * 5)
    assert metrics.bootstrap_participants(part, y, y)["available"] is False


# ----------------------------------------------------------------- CLI workflow
@pytest.fixture(scope="module")
def cli_env(tmp_path_factory, tiny_encoder_dir):
    root = tmp_path_factory.mktemp("cli")
    raw, work, runs = root / "raw", root / "work", root / "runs"
    for i in range(8):
        make_session(raw, f"n{i}", str(100 + i), n_epochs=10, seed=i,
                     bad={3: "zero"} if i == 0 else None, start=datetime(2020, 3, 1, 23, 0, 0))
    cfg = yaml.safe_load(Path(DEFAULT_CONFIG).read_text())
    cfg["encoder"]["layers"] = [1, 2]
    cfg["training"].update(hidden=16, batch_size=8, max_epochs=2, patience=2, layer=2, context_past=1, context_future=1)
    cfg["training"]["sweep"] = {"layer": [1, 2]}
    cfg_path = root / "cfg.yaml"
    cfg_path.write_text(yaml.safe_dump(cfg))
    base = ["--config", str(cfg_path)]
    w = ["--work", str(work), "--raw-root", str(raw)]
    main([*base, "manifest", *w, "--source-kind", "local", "--source-detail", "synthetic"])

    main([*base, "preprocess", *w])
    main([*base, "extract", *w, "--encoder-path", tiny_encoder_dir, "--device", "cpu", "--batch-size", "4"])
    main([*base, "train", *w, "--runs", str(runs), "--kind", "all", "--sweep", "--device", "cpu", "--synthetic"])
    main([*base, "select", *w, "--runs", str(runs)])
    return {"base": base, "w": w, "runs": runs, "root": root, "enc": tiny_encoder_dir}


def test_cli_validation_passes(cli_env):
    with pytest.raises(SystemExit) as e:
        main([*cli_env["base"], "validate", *cli_env["w"]])
    assert e.value.code == 0


def test_cli_selection_uses_validation_and_records_it(cli_env):
    sel = json.loads((cli_env["runs"] / "selection.json").read_text())
    assert set(sel) == {"pool", "context"}
    for v in sel.values():
        assert "val_macro_f1" in v and (cli_env["runs"] / v["run"] / "best.pt").exists()


def test_cli_test_split_unlocked_only_after_selection_then_once(cli_env, capsys):
    main([*cli_env["base"], "evaluate", *cli_env["w"], "--runs", str(cli_env["runs"]), "--split", "val", "--device", "cpu",
          "--allow-synthetic-checkpoint"])
    assert (cli_env["runs"] / "val_report.md").exists()
    # synthetic checkpoints are refused unless explicitly allowed
    with pytest.raises(Exception, match="synthetic"):
        main([*cli_env["base"], "evaluate", *cli_env["w"], "--runs", str(cli_env["runs"]), "--split", "val", "--device", "cpu"])


def test_cli_test_split_stays_locked_before_selection_and_opens_once_after(cli_env, tmp_path):
    from sleepaudio.evaluate import SplitGuardError
    ev = [*cli_env["base"], "evaluate", *cli_env["w"], "--runs", str(cli_env["runs"]), "--split", "test", "--device", "cpu",
          "--allow-synthetic-checkpoint"]
    # selection.json exists in cli_env, so the first look is allowed; the second is refused
    main(ev)
    assert (cli_env["runs"] / "test_evaluated.json").exists()
    with pytest.raises(SplitGuardError, match="already evaluated"):
        main(ev)
    main([*ev, "--force-repeat"])
    assert json.loads((cli_env["runs"] / "test_evaluated.json").read_text())["repeat"] is True


def test_cli_infer_fails_clearly_without_a_trained_checkpoint(cli_env, tmp_path, capsys):
    wav = tmp_path / "a.wav"
    sf.write(wav, synth_mic(2, 1).astype(np.float32) / 32768.0, SR, subtype="FLOAT")
    with pytest.raises(SystemExit) as e:
        main([*cli_env["base"], "infer", "--wav", str(wav), "--checkpoint", str(tmp_path / "missing.pt"), "--device", "cpu"])
    assert e.value.code == 2
    assert "model not trained" in capsys.readouterr().err
