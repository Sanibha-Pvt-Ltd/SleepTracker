"""Step 1: freeze the experiment as it was. Copies reports/config/splits/manifest, records checksums and the exact
configuration + checkpoint behind every reported number. Reads only; deletes nothing; never rewrites runs/exp2."""
import hashlib, json, os, shutil, stat, sys, subprocess
from pathlib import Path
import torch

root = Path(__file__).resolve().parents[1]
out = root / "audit/exp2/preserved"
out.mkdir(parents=True, exist_ok=True)

def sha(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for c in iter(lambda: f.read(1 << 20), b""): h.update(c)
    return h.hexdigest()

copied = {}
for src in [*sorted((root/"runs/exp2").glob("*_report.*")), root/"runs/exp2/selection.json", root/"runs/exp2/test_evaluated.json",
            root/"configs/pilot.yaml", root/"configs/default.yaml", root/"data/work/manifest/splits.json",
            root/"data/work/manifest/sessions.jsonl", root/"data/work/manifest/excluded.json", root/"scripts/run_exp2.sh",
            root/"requirements.lock.txt"]:
    dst = out / src.name
    shutil.copy2(src, dst)
    os.chmod(dst, stat.S_IRUSR | stat.S_IRGRP | stat.S_IROTH)
    copied[src.name] = {"sha256": sha(dst), "original": str(src.relative_to(root)), "orig_sha256_equal": sha(src) == sha(dst)}

sel = json.loads((root/"runs/exp2/selection.json").read_text())
results = {}
for kind, v in sel.items():
    ck = root/"runs/exp2"/v["run"]/"best.pt"
    blob = torch.load(ck, map_location="cpu", weights_only=True)
    m = blob["meta"]
    results[kind] = {
        "reported_in": ["runs/exp2/val_report.md", "runs/exp2/test_report.md"],
        "checkpoint": str(ck.relative_to(root)), "checkpoint_sha256": sha(ck), "run": v["run"],
        "best_epoch": m["epoch"], "val_metrics_at_best_epoch": m["val_metrics"], "hparams": m["hparams"],
        "model_kind": m["model_kind"], "seed": m["seed"], "class_weights": m["class_weights"],
        "train_class_counts": m.get("train_class_counts"), "n_train_sessions": len(m.get("train_sessions", [])),
        "split_sha256": m["split_sha256"], "encoder": m["encoder"], "preprocessing": m["preprocessing"],
        "training_config": m["training"], "libs": m["libs"], "label_map": m["label_map"], "created_utc": m["created_utc"],
    }
(out/"provenance.json").write_text(json.dumps({"files": copied, "results": results,
    "config_file_used": "configs/pilot.yaml", "config_sha256": copied["pilot.yaml"]["sha256"]}, indent=1))
# make the audit-time inventory of what must not be deleted
inv = {}
for d in ["data/raw/mirror/APNEA_EDF", "data/raw/mirror/APNEA_RML", "data/work/audio16k", "data/work/features", "data/work/epochs",
          "data/work/manifest", "runs/exp2", "runs/pilot"]:
    p = root/d
    inv[d] = {"exists": p.exists(), "files": sum(1 for _ in p.rglob("*") if _.is_file()) if p.exists() else 0}
(out/"inventory_at_audit_start.json").write_text(json.dumps(inv, indent=1))
print(json.dumps({k: {kk: vv for kk, vv in v.items() if kk in ("run","checkpoint","best_epoch","seed","checkpoint_sha256")} for k, v in results.items()}, indent=1))
print(inv)
