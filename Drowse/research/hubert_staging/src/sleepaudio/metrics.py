"""Metrics for epoch-level staging, computed over epochs that have BOTH a scored reference label and usable audio.

Unavailable intervals (unusable audio) are never counted as right or wrong; they reduce `valid_audio_coverage`.
"""
from __future__ import annotations

import numpy as np
from sklearn.metrics import cohen_kappa_score, confusion_matrix, precision_recall_fscore_support

from .labels import NUM_CLASSES, STAGES

EPOCH_MIN = 0.5  # 30 s


def confusion(y_true: np.ndarray, y_pred: np.ndarray) -> np.ndarray:
    """`[reference, predicted]` counts."""
    return confusion_matrix(y_true, y_pred, labels=list(range(NUM_CLASSES)))


def per_class(y_true: np.ndarray, y_pred: np.ndarray) -> dict:
    p, r, f, support = precision_recall_fscore_support(y_true, y_pred, labels=list(range(NUM_CLASSES)), zero_division=0)
    return {STAGES[i]: {"precision": float(p[i]), "recall": float(r[i]), "f1": float(f[i]), "support": int(support[i])}
            for i in range(NUM_CLASSES)}


def macro_f1(y_true: np.ndarray, y_pred: np.ndarray) -> float:
    """Macro F1 over the classes present in the reference (an absent class has no defined recall)."""
    present = sorted(set(int(v) for v in y_true))
    if not present:
        return float("nan")
    _, _, f, _ = precision_recall_fscore_support(y_true, y_pred, labels=present, zero_division=0)
    return float(np.mean(f))


def kappa(y_true: np.ndarray, y_pred: np.ndarray) -> float:
    if len(y_true) == 0 or len(set(y_true.tolist()) | set(y_pred.tolist())) < 2:
        return float("nan")
    return float(cohen_kappa_score(y_true, y_pred))


def stage_minutes(y: np.ndarray) -> dict:
    counts = np.bincount(y, minlength=NUM_CLASSES) * EPOCH_MIN
    out = {STAGES[i]: float(counts[i]) for i in range(NUM_CLASSES)}
    out["tst"] = float(counts[1] + counts[2] + counts[3])
    return out


def night_duration_errors(sessions: np.ndarray, y_true: np.ndarray, y_pred: np.ndarray) -> list[dict]:
    """Per night: predicted minus reference minutes of total sleep (light+deep+rem), deep and REM, over comparable epochs."""
    rows = []
    for sid in sorted(set(sessions.tolist())):
        m = sessions == sid
        ref, pred = stage_minutes(y_true[m]), stage_minutes(y_pred[m])
        rows.append({"session_id": sid, "epochs": int(m.sum()),
                     "reference_min": ref, "predicted_min": pred,
                     "tst_error_min": pred["tst"] - ref["tst"], "deep_error_min": pred["deep"] - ref["deep"],
                     "rem_error_min": pred["rem"] - ref["rem"]})
    return rows


def participant_summary(participants: np.ndarray, y_true: np.ndarray, y_pred: np.ndarray) -> dict:
    """Spread of per-participant results (one number per participant), not just the pooled value."""
    rows = {}
    for pid in sorted(set(participants.tolist())):
        m = participants == pid
        rows[pid] = {"epochs": int(m.sum()), "accuracy": float((y_true[m] == y_pred[m]).mean()),
                     "macro_f1": macro_f1(y_true[m], y_pred[m]), "kappa": kappa(y_true[m], y_pred[m])}

    def spread(key: str) -> dict:
        v = np.array([r[key] for r in rows.values()], dtype=float)
        v = v[np.isfinite(v)]
        if v.size == 0:
            return {"n": 0}
        return {"n": int(v.size), "mean": float(v.mean()), "std": float(v.std(ddof=1)) if v.size > 1 else 0.0,
                "min": float(v.min()), "q25": float(np.percentile(v, 25)), "median": float(np.median(v)),
                "q75": float(np.percentile(v, 75)), "max": float(v.max())}
    return {"per_participant": rows, "accuracy": spread("accuracy"), "macro_f1": spread("macro_f1"), "kappa": spread("kappa")}


def prediction_collapse(y_true: np.ndarray, y_pred: np.ndarray) -> dict:
    """Class collapse / over-prediction diagnostics: predicted vs reference share, and the ratio per class."""
    ref = np.bincount(y_true, minlength=NUM_CLASSES) / max(1, len(y_true))
    pred = np.bincount(y_pred, minlength=NUM_CLASSES) / max(1, len(y_pred))
    ratio = {STAGES[i]: (float(pred[i] / ref[i]) if ref[i] > 0 else None) for i in range(NUM_CLASSES)}
    return {
        "reference_share": {STAGES[i]: float(ref[i]) for i in range(NUM_CLASSES)},
        "predicted_share": {STAGES[i]: float(pred[i]) for i in range(NUM_CLASSES)},
        "predicted_over_reference": ratio,
        "classes_never_predicted": [STAGES[i] for i in range(NUM_CLASSES) if pred[i] == 0 and ref[i] > 0],
        "deep_over_predicted": bool(ref[2] > 0 and pred[2] > 1.5 * ref[2]),
    }


def bootstrap_participants(participants: np.ndarray, y_true: np.ndarray, y_pred: np.ndarray, n: int = 1000,
                           seed: int = 0) -> dict:
    """95% interval of pooled macro F1 / kappa, resampling PARTICIPANTS (not epochs) with replacement."""
    ids = sorted(set(participants.tolist()))
    if len(ids) < 5:
        return {"available": False, "reason": f"only {len(ids)} participants; a participant bootstrap needs more"}
    rng = np.random.default_rng(seed)
    by = {p: np.flatnonzero(participants == p) for p in ids}
    f1s, ks = [], []
    for _ in range(n):
        pick = rng.choice(len(ids), len(ids), replace=True)
        idx = np.concatenate([by[ids[i]] for i in pick])
        f1s.append(macro_f1(y_true[idx], y_pred[idx]))
        ks.append(kappa(y_true[idx], y_pred[idx]))
    q = lambda v: [float(np.nanpercentile(v, 2.5)), float(np.nanpercentile(v, 97.5))]
    return {"available": True, "macro_f1_95ci": q(f1s), "kappa_95ci": q(ks), "resamples": n}


def full_report(sessions: np.ndarray, participants: np.ndarray, y_true: np.ndarray, y_pred: np.ndarray) -> dict:
    return {
        "n_epochs": int(len(y_true)),
        "accuracy": float((y_true == y_pred).mean()) if len(y_true) else float("nan"),
        "macro_f1": macro_f1(y_true, y_pred),
        "kappa": kappa(y_true, y_pred),
        "confusion_reference_by_predicted": confusion(y_true, y_pred).tolist(),
        "stages": list(STAGES),
        "per_class": per_class(y_true, y_pred),
        "collapse": prediction_collapse(y_true, y_pred),
        "per_night_duration_error": night_duration_errors(sessions, y_true, y_pred),
        "participants": participant_summary(participants, y_true, y_pred),
        "bootstrap": bootstrap_participants(participants, y_true, y_pred),
    }
