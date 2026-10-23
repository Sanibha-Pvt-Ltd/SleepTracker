"""Step 4: bounded, predefined comparison on EXISTING embeddings, train + validation data only.

* The test split is never loaded (only `by["train"]` and `by["val"]` are passed anywhere).
* One factor changes at a time against a fixed reference; every configuration is run with 2-3 seeds so differences can be
  judged against seed noise. Compute time per run is recorded. Resumable: finished runs are skipped.
* Reference = the configuration selected in exp2 for the context model (layer 12, mean pooling, lr 1e-3, balanced weights,
  hidden 128, dropout 0.3, context 4+4), re-run here with the same shortened schedule so everything is comparable.
"""
import json, sys, time
from pathlib import Path

import numpy as np
import torch

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "src"))
from sleepaudio.checkpoint import load_checkpoint
from sleepaudio.config import load_config
from sleepaudio.data import WindowDataset, load_session
from sleepaudio.labels import STAGES
from sleepaudio.manifest import read_jsonl
from sleepaudio.metrics import kappa, macro_f1, per_class
from sleepaudio.train import predict_probs, train_run, window_sizes

cfg = load_config(root / "configs/pilot.yaml")
work = root / "data/work"
sessions = read_jsonl(work / "manifest/sessions.jsonl")
splits = json.loads((work / "manifest/splits.json").read_text())
train = [s for s in sessions if splits["session_split"][s["session_id"]] == "train"]
val = [s for s in sessions if splits["session_split"][s["session_id"]] == "val"]   # test sessions are deliberately never used here

base = {k: v for k, v in cfg["training"].items() if k != "sweep"}
base.update(layer=12, pool="mean", lr=0.001, class_weighting="balanced", hidden=128, dropout=0.3, context_past=4,
            context_future=4, max_epochs=10, patience=3)

# predefined one-factor-at-a-time grid (name, overrides, seeds)
GRID = [("reference", {}, [1, 2, 3]),
        ("weights_sqrt", {"class_weighting": "sqrt_balanced"}, [1, 2]),
        ("weights_none", {"class_weighting": "none"}, [1, 2]),
        ("hidden_32", {"hidden": 32}, [1, 2]),
        ("dropout_0.6", {"dropout": 0.6}, [1, 2]),
        ("context_1+1", {"context_past": 1, "context_future": 1}, [1, 2]),
        ("causal_4+0", {"context_past": 4, "context_future": 0}, [1, 2])]

res_path = root / "audit/exp2/compare.json"
results = json.loads(res_path.read_text()) if res_path.exists() else {}
feats_val = {}

def evaluate_val(run_dir, hp):
    model, meta = load_checkpoint(run_dir / "best.pt")
    sf = feats_val.setdefault(hp["layer"], [load_session(work, s, hp["layer"], cfg) for s in val])
    P, F = window_sizes("context", hp)
    ds = WindowDataset(sf, P, F)
    probs = predict_probs(model, ds, torch.device("cpu"))
    y, q = ds.labels(), probs.argmax(1)
    pc = per_class(y, q)
    return {"macro_f1": macro_f1(y, q), "kappa": kappa(y, q), "accuracy": float((y == q).mean()),
            "recall": {s: pc[s]["recall"] for s in STAGES}, "precision": {s: pc[s]["precision"] for s in STAGES},
            "predicted_share": dict(zip(STAGES, (np.bincount(q, minlength=4) / len(q)).round(4).tolist())),
            "reference_share": dict(zip(STAGES, (np.bincount(y, minlength=4) / len(y)).round(4).tolist())),
            "best_epoch": meta["epoch"]}

for name, over, seeds in GRID:
    for seed in seeds:
        key = f"{name}/s{seed}"
        if key in results:
            continue
        hp = {**base, **over}
        d = root / "runs/exp2_audit" / key.replace("/", "-")
        t0 = time.perf_counter()
        r = train_run(work, cfg, train, val, "context", hp, d, torch.device("cpu"), splits["participants_sha256"], seed,
                      resume=False, log=lambda *_: None)
        secs = time.perf_counter() - t0
        ev = evaluate_val(d, hp)
        results[key] = {"factor": name, "overrides": over, "seed": seed, "train_seconds": round(secs, 1),
                        "epochs_trained": len(r["history"]), "val": ev}
        res_path.write_text(json.dumps(results, indent=1))
        print(f"{key}: val macroF1 {ev['macro_f1']:.3f} kappa {ev['kappa']:.3f} REM share {ev['predicted_share']['rem']:.3f} "
              f"deep recall {ev['recall']['deep']:.2f} ({secs/60:.1f} min)", flush=True)
print("COMPARE_DONE", flush=True)
