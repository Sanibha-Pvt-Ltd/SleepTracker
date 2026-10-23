"""Step 3: explain the errors of the two reported checkpoints. Read-only; independent window assembly and metrics.
Hypotheses are labelled as such; nothing here is used to choose a model."""
import csv, json, sys
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np
import torch

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "src"))
from sleepaudio.checkpoint import load_checkpoint
from sleepaudio.labels import STAGES

work, out = root / "data/work", root / "audit/exp2"
sessions = [json.loads(l) for l in (work / "manifest/sessions.jsonl").read_text().splitlines()]
splits = json.loads((work / "manifest/splits.json").read_text())
sel = json.loads((root / "runs/exp2/selection.json").read_text())
ckpt = {k: root / "runs/exp2" / v["run"] / "best.pt" for k, v in sel.items()}

def rows_of(sid):
    return list(csv.DictReader(open(work / "epochs" / f"{sid}.csv")))

def predict(model, meta, sid):
    """Independent window assembly: returns (probs[n,4] with NaN where no usable audio)."""
    hp = meta["hparams"]
    P, F = (hp["context_past"], hp["context_future"]) if meta["model_kind"] == "context" else (0, 0)
    feats = np.load(work / "features" / sid / f"L{hp['layer']}.npy", mmap_mode="r")
    avail = np.load(work / "features" / sid / "avail.npy")
    n = len(avail)
    probs = np.full((n, 4), np.nan, dtype=np.float32)
    idx = np.flatnonzero(avail)
    for lo in range(0, len(idx), 64):
        b = idx[lo:lo + 64]
        x = np.zeros((len(b), P + 1 + F) + feats.shape[1:], dtype=np.float32)
        m = np.zeros((len(b), P + 1 + F), dtype=bool)
        for i, c in enumerate(b):
            for j, e in enumerate(range(c - P, c + F + 1)):
                if 0 <= e < n and avail[e]:
                    x[i, j], m[i, j] = feats[e], True
        with torch.no_grad():
            probs[b] = torch.softmax(model(torch.from_numpy(x), torch.from_numpy(m)), -1).numpy()
    return probs

def prf(cm):
    out_ = {}
    for i, s in enumerate(STAGES):
        tp, fp, fn = cm[i, i], cm[:, i].sum() - cm[i, i], cm[i, :].sum() - cm[i, i]
        p = tp / (tp + fp) if tp + fp else float("nan"); r = tp / (tp + fn) if tp + fn else float("nan")
        out_[s] = {"precision": float(p), "recall": float(r), "f1": float(2 * p * r / (p + r)) if p == p and r == r and p + r else float("nan"), "support": int(cm[i].sum())}
    return out_

result = {}
allpred = {}
for kind, path in ckpt.items():
    model, meta = load_checkpoint(path)
    allpred[kind] = {}
    w = meta["class_weights"]
    result[kind] = {"class_weights": dict(zip(STAGES, w)), "train_class_counts": dict(zip(STAGES, meta["train_class_counts"]))}
    for split in ("train", "val", "test"):
        recs = []
        for s in sessions:
            sid = s["session_id"]
            if splits["session_split"][sid] != split:
                continue
            pr = predict(model, meta, sid)
            rows = rows_of(sid)
            n = len(rows)
            for k, r in enumerate(rows):
                lab = int(r["label"])
                if lab >= 0 and not np.isnan(pr[k, 0]):
                    recs.append({"split": split, "session": sid, "participant": s["participant_id"], "epoch": k, "n": n, "true": lab,
                                 "rml": r["rml_type"], "rms": float(r["rms_dbfs"]), "p": pr[k].tolist(), "pred": int(pr[k].argmax())})
        allpred[kind][split] = recs

# ---- 0: reproduce the reported confusion matrices independently
rep = {s: json.loads((root / f"runs/exp2/{s}_report.json").read_text()) for s in ("val", "test")}
repro = {}
for kind in ckpt:
    for split in ("val", "test"):
        cm = np.zeros((4, 4), int)
        for r in allpred[kind][split]:
            cm[r["true"], r["pred"]] += 1
        repro[f"{kind}/{split}"] = {"identical_to_reported_confusion": bool((cm == np.array(rep[split]["models"][kind]["confusion_reference_by_predicted"])).all()),
                                    "n": int(cm.sum())}
result["independent_reproduction_of_reported_confusions"] = repro

# ---- save per-epoch predictions
for kind in ckpt:
    with open(out / f"predictions_{kind}.csv", "w", newline="") as f:
        wr = csv.writer(f)
        wr.writerow(["split", "session", "participant", "epoch", "true", "rml_type", "pred", *[f"p_{s}" for s in STAGES], "rms_dbfs"])
        for split in ("train", "val", "test"):
            for r in allpred[kind][split]:
                wr.writerow([split, r["session"], r["participant"], r["epoch"], STAGES[r["true"]], r["rml"], STAGES[r["pred"]], *[f"{x:.4f}" for x in r["p"]], r["rms"]])

# ---- 1: per-participant tables
def participant_tables(kind, split):
    byp = defaultdict(list)
    for r in allpred[kind][split]:
        byp[r["participant"]].append(r)
    tab = {}
    for p, rs in sorted(byp.items()):
        y = np.array([r["true"] for r in rs]); q = np.array([r["pred"] for r in rs])
        cm = np.zeros((4, 4), int)
        for a, b in zip(y, q):
            cm[a, b] += 1
        mins = lambda v, c: float((v == c).sum() * 0.5)
        tst = lambda v: float((v > 0).sum() * 0.5)
        tab[p] = {"sessions": sorted({r["session"] for r in rs}), "epochs": len(rs),
                  "true_counts": dict(zip(STAGES, np.bincount(y, minlength=4).tolist())),
                  "pred_counts": dict(zip(STAGES, np.bincount(q, minlength=4).tolist())),
                  "confusion_true_by_pred": cm.tolist(), "per_stage": prf(cm),
                  "signed_error_min": {"tst": tst(q) - tst(y), "deep": mins(q, 2) - mins(y, 2), "rem": mins(q, 3) - mins(y, 3)},
                  "abs_error_min": {"tst": abs(tst(q) - tst(y)), "deep": abs(mins(q, 2) - mins(y, 2)), "rem": abs(mins(q, 3) - mins(y, 3))},
                  "accuracy": float((y == q).mean())}
    return tab
result["per_participant"] = {f"{k}/{s}": participant_tables(k, s) for k in ckpt for s in ("val", "test", "train")}

# ---- 2: probability distributions
def q3(v):
    v = np.array(v)
    return {"n": int(v.size), "p10": float(np.percentile(v, 10)), "median": float(np.median(v)), "p90": float(np.percentile(v, 90))} if v.size else {"n": 0}
prob = {}
for kind in ckpt:
    for split in ("val", "test"):
        R = allpred[kind][split]
        d = {}
        for cls, name in ((2, "deep"), (3, "rem")):
            pred_c = [r for r in R if r["pred"] == cls]
            d[f"p_{name}_when_predicted_{name}_and_correct"] = q3([r["p"][cls] for r in pred_c if r["true"] == cls])
            d[f"p_{name}_when_predicted_{name}_and_wrong"] = q3([r["p"][cls] for r in pred_c if r["true"] != cls])
            d[f"p_{name}_on_true_{name}_epochs"] = q3([r["p"][cls] for r in R if r["true"] == cls])
            d[f"p_{name}_on_true_light_epochs"] = q3([r["p"][cls] for r in R if r["true"] == 1])
            # reliability of the predicted probability (is a high p_cls actually more often right?)
            rel = []
            for lo, hi in ((0.0, .3), (.3, .5), (.5, .7), (.7, 1.01)):
                b = [r for r in R if lo <= r["p"][cls] < hi]
                rel.append({"p_range": [lo, min(hi, 1.0)], "n": len(b), "fraction_true_" + name: float(np.mean([r["true"] == cls for r in b])) if b else None})
            d[f"reliability_{name}"] = rel
        prob[f"{kind}/{split}"] = d
result["probability_distributions"] = prob

# ---- false REM / missed Deep composition (test split; descriptive)
comp = {}
for kind in ckpt:
    for split in ("val", "test"):
        R = allpred[kind][split]
        frem = [r for r in R if r["pred"] == 3 and r["true"] != 3]
        mdeep = [r for r in R if r["true"] == 2 and r["pred"] != 2]
        by_sess_true = defaultdict(list)
        for r in R:
            by_sess_true[r["session"]].append(r)
        def dist_to_true_rem(r):
            ep = [x["epoch"] for x in by_sess_true[r["session"]] if x["true"] == 3]
            return min((abs(e - r["epoch"]) for e in ep), default=None)
        d2r = [dist_to_true_rem(r) for r in frem]
        rms_all = np.array([r["rms"] for r in R]); 
        comp[f"{kind}/{split}"] = {
            "false_rem_total": len(frem), "false_rem_true_stage": dict(Counter(STAGES[r["true"]] for r in frem)),
            "false_rem_by_rml_type": dict(Counter(r["rml"] for r in frem)),
            "false_rem_by_participant": dict(Counter(r["participant"] for r in frem)),
            "false_rem_position_in_night_quartiles": np.histogram([r["epoch"] / r["n"] for r in frem], bins=[0, .25, .5, .75, 1.0001])[0].tolist(),
            "false_rem_within_20_epochs_of_a_true_rem_epoch": float(np.mean([d is not None and d <= 20 for d in d2r])) if frem else None,
            "false_rem_median_rms_dbfs": float(np.median([r["rms"] for r in frem])) if frem else None, "all_epochs_median_rms_dbfs": float(np.median(rms_all)),
            "missed_deep_total": len(mdeep), "missed_deep_predicted_as": dict(Counter(STAGES[r["pred"]] for r in mdeep)),
            "missed_deep_by_participant": dict(Counter(r["participant"] for r in mdeep)),
            "true_deep_by_participant": dict(Counter(r["participant"] for r in R if r["true"] == 2)),
        }
result["error_composition"] = comp

# ---- 3: loss weights / prior-shift hypothesis (diagnostic only: val and test shares after removing the class weights)
prior = {}
for kind in ckpt:
    w = np.array(result[kind]["class_weights"].values(), dtype=float) if False else np.array(list(result[kind]["class_weights"].values()))
    for split in ("train", "val", "test"):
        R = allpred[kind][split]
        P = np.array([r["p"] for r in R]); y = np.array([r["true"] for r in R])
        adj = P / np.where(w > 0, w, 1)[None]; adj /= adj.sum(1, keepdims=True)
        prior[f"{kind}/{split}"] = {"reference_share": dict(zip(STAGES, (np.bincount(y, minlength=4) / len(y)).round(4).tolist())),
                                    "predicted_share_as_trained": dict(zip(STAGES, (np.bincount(P.argmax(1), minlength=4) / len(y)).round(4).tolist())),
                                    "predicted_share_if_class_weights_removed": dict(zip(STAGES, (np.bincount(adj.argmax(1), minlength=4) / len(y)).round(4).tolist())),
                                    "macro_f1_as_trained": None}
result["class_weight_prior_shift_hypothesis"] = prior

# ---- 4: context boundaries and masks on real windows
ctx_meta = load_checkpoint(ckpt["context"])[1]["hparams"]
Pn, Fn = ctx_meta["context_past"], ctx_meta["context_future"]
bd = {"windows": 0, "windows_with_any_masked_neighbour": 0, "masked_only_because_outside_session": 0, "masked_because_unusable_audio": 0,
      "window_indices_outside_own_session": 0, "windows_first_epochs_have_masked_past": True}
for s in sessions:
    avail = np.load(work / "features" / s["session_id"] / "avail.npy"); n = len(avail)
    rows = rows_of(s["session_id"])
    for c in range(n):
        if not avail[c] or int(rows[c]["label"]) < 0:
            continue
        bd["windows"] += 1
        masked = False
        for e in range(c - Pn, c + Fn + 1):
            if e < 0 or e >= n:
                bd["masked_only_because_outside_session"] += 1; masked = True
            elif not avail[e]:
                bd["masked_because_unusable_audio"] += 1; masked = True
        bd["windows_with_any_masked_neighbour"] += masked
        if c < Pn:
            bd["windows_first_epochs_have_masked_past"] &= masked
result["context_boundaries"] = bd

# ---- 5: checkpoint selection curves
cur = {}
for kind, v in sel.items():
    r = json.loads((root / "runs/exp2" / v["run"] / "result.json").read_text())
    h = r["history"]
    cur[kind] = {"run": v["run"], "best_epoch": r["best"]["epoch"], "epochs_trained": len(h),
                 "val_macro_f1_by_epoch": [round(x["macro_f1"], 3) for x in h], "val_kappa_by_epoch": [round(x["kappa"], 3) for x in h],
                 "train_loss_by_epoch": [round(x["train_loss"], 3) for x in h]}
    allruns = {p.parent.name: json.loads(p.read_text())["best"]["macro_f1"] for p in (root / "runs/exp2").glob(f"{kind}-*/result.json")}
    cur[kind]["val_best_macro_f1_all_sweep_runs"] = {k: round(x, 3) for k, x in allruns.items()}
result["checkpoint_selection"] = cur

(out / "errors.json").write_text(json.dumps(result, indent=1, default=str))
print("reproduction:", json.dumps(repro))
print("weights:", {k: {s: round(x, 2) for s, x in result[k]["class_weights"].items()} for k in ckpt}, "train counts", result["context"]["train_class_counts"])
