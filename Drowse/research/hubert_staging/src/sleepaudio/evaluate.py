"""Evaluation of checkpoints and the majority baseline on one split.

Test-split guard: the test split can only be evaluated after `selection.json` exists in the run directory (model
selection finished on validation data) and only once; a second look needs `force=True` and is recorded.
"""
from __future__ import annotations

import json
from pathlib import Path

import numpy as np
import torch

from .checkpoint import load_checkpoint
from .data import WindowDataset, load_session
from .labels import STAGES, UNLABELED
from .metrics import full_report
from .models import MajorityBaseline
from .preprocess import epoch_table_path, read_epoch_table
from .train import predict_probs, window_sizes


class SplitGuardError(RuntimeError):
    pass


def check_test_guard(run_dir: Path, split: str, force: bool) -> None:
    if split != "test":
        return
    if not (run_dir / "selection.json").exists():
        raise SplitGuardError("test split is locked until model selection is finished (run `select` first)")
    marker = run_dir / "test_evaluated.json"
    if marker.exists() and not force:
        raise SplitGuardError("the test split was already evaluated for this run directory; "
                              "use --force-repeat to look again (the repeat is recorded)")


def table_counts(work: Path, sessions: list[dict]) -> list[int]:
    """Training class counts straight from the epoch tables (usable audio + scored label)."""
    counts = np.zeros(len(STAGES), dtype=np.int64)
    for s in sessions:
        for r in read_epoch_table(epoch_table_path(work, s["session_id"])):
            if int(r["audio_valid"]) and int(r["label"]) != UNLABELED:
                counts[int(r["label"])] += 1
    return counts.tolist()


def coverage(work: Path, sessions: list[dict]) -> dict:
    labeled = valid = trainable = total = 0
    reasons: dict[str, int] = {}
    for s in sessions:
        for r in read_epoch_table(epoch_table_path(work, s["session_id"])):
            total += 1
            ok_audio, ok_label = int(r["audio_valid"]), int(r["label"]) != UNLABELED
            labeled += ok_label
            valid += ok_audio
            trainable += ok_audio and ok_label
            if ok_label and not ok_audio:
                reasons[r["audio_reason"]] = reasons.get(r["audio_reason"], 0) + 1
    return {"epochs": total, "scored_epochs": labeled, "valid_audio_epochs": valid, "evaluated_epochs": trainable,
            "valid_audio_coverage_of_scored": (trainable / labeled) if labeled else None,
            "scored_epochs_without_usable_audio_by_reason": reasons}


def _arrays(ds: WindowDataset, sessions: list[dict]) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    pid = {s["session_id"]: s["participant_id"] for s in sessions}
    keys = ds.keys()
    return (np.array([k[0] for k in keys]), np.array([pid[k[0]] for k in keys]), ds.labels())


def evaluate_split(work: Path, cfg: dict, split_sessions: list[dict], train_sessions: list[dict],
                   checkpoints: dict[str, Path], device: torch.device, allow_synthetic: bool = False) -> dict:
    out: dict = {"coverage": coverage(work, split_sessions), "baselines": {}, "models": {}}
    base = MajorityBaseline(table_counts(work, train_sessions))
    # the majority baseline predicts on exactly the epochs the models are scored on (centre epochs, usable audio, scored)
    first = next(iter(checkpoints.values()), None)
    layer = load_checkpoint(first, allow_synthetic)[1]["hparams"]["layer"] if first else cfg["training"]["layer"]
    feats = [load_session(work, s, layer, cfg) for s in split_sessions]
    ds0 = WindowDataset(feats, 0, 0)
    sess, part, y = _arrays(ds0, split_sessions)
    out["baselines"]["majority"] = {**full_report(sess, part, y, np.full_like(y, base.majority)),
                                    "majority_class": STAGES[base.majority], "train_priors": dict(zip(STAGES, base.priors))}
    for name, path in checkpoints.items():
        model, meta = load_checkpoint(path, allow_synthetic)
        model.to(device)
        hp, kind = meta["hparams"], meta["model_kind"]
        feats = [load_session(work, s, hp["layer"], cfg) for s in split_sessions]
        past, future = window_sizes(kind, hp)
        ds = WindowDataset(feats, past, future)
        probs = predict_probs(model, ds, device)
        sess, part, y = _arrays(ds, split_sessions)
        rep = full_report(sess, part, y, probs.argmax(1))
        rep["checkpoint"] = {"path": str(path), "model_kind": kind, "hparams": hp, "encoder": meta["encoder"],
                             "seed": meta["seed"], "synthetic": meta["synthetic"],
                             "inference_delay_s": 30 * future + 30 if kind == "context" else 30}
        out["models"][name] = rep
    return out


def render_markdown(split: str, result: dict) -> str:
    lines = [f"# Evaluation on the `{split}` split", "",
             "Epoch-level agreement with PSG expert scoring, over epochs with usable audio and a scored label.", "",
             "## Coverage", "```json", json.dumps(result["coverage"], indent=1), "```", "",
             "## Comparison", "", "| model | macro F1 | kappa | accuracy | epochs |", "|---|---|---|---|---|"]
    for group in ("baselines", "models"):
        for name, rep in result[group].items():
            lines.append(f"| {name} | {rep['macro_f1']:.3f} | {rep['kappa']:.3f} | {rep['accuracy']:.3f} | {rep['n_epochs']} |")
    for group in ("baselines", "models"):
        for name, rep in result[group].items():
            lines += ["", f"## {name}", "", "Confusion matrix (rows = reference, columns = predicted): " + ", ".join(rep["stages"]),
                      "```", *[" ".join(f"{v:7d}" for v in row) for row in rep["confusion_reference_by_predicted"]], "```", "",
                      "| stage | precision | recall | F1 | support |", "|---|---|---|---|---|"]
            for s, m in rep["per_class"].items():
                lines.append(f"| {s} | {m['precision']:.3f} | {m['recall']:.3f} | {m['f1']:.3f} | {m['support']} |")
            c = rep["collapse"]
            lines += ["", f"Predicted share: {c['predicted_share']}  \nReference share: {c['reference_share']}  \n"
                          f"Never predicted: {c['classes_never_predicted']}; Deep over-predicted: {c['deep_over_predicted']}"]
            nd = rep["per_night_duration_error"]
            if nd:
                lines += ["", "Per-night error (predicted - reference, minutes):", "", "| night | epochs | TST | Deep | REM |", "|---|---|---|---|---|"]
                lines += [f"| {r['session_id']} | {r['epochs']} | {r['tst_error_min']:+.1f} | {r['deep_error_min']:+.1f} | {r['rem_error_min']:+.1f} |" for r in nd]
            p = rep["participants"]
            lines += ["", f"Participant-level macro F1: {p['macro_f1']}  \nParticipant-level kappa: {p['kappa']}  \nBootstrap: {rep['bootstrap']}"]
    return "\n".join(lines) + "\n"


def write_reports(out_dir: Path, split: str, result: dict) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / f"{split}_report.json").write_text(json.dumps(result, indent=1))
    (out_dir / f"{split}_report.md").write_text(render_markdown(split, result))
