"""Training on cached embeddings. Validation data selects hyperparameters and the stopping epoch; the test split is
never loaded here."""
from __future__ import annotations

import itertools
import json
import random
from pathlib import Path

import numpy as np
import torch
from torch import nn
from torch.utils.data import DataLoader

from .checkpoint import build_metadata, load_checkpoint, save_checkpoint
from .data import (SessionFeatures, WindowDataset, balanced_class_weights, class_counts, load_session)
from .labels import NUM_CLASSES
from .metrics import kappa, macro_f1
from .models import build_model


def seed_everything(seed: int) -> None:
    random.seed(seed)
    np.random.seed(seed)
    torch.manual_seed(seed)
    torch.cuda.manual_seed_all(seed)


def window_sizes(kind: str, hp: dict) -> tuple[int, int]:
    return (hp["context_past"], hp["context_future"]) if kind == "context" else (0, 0)


@torch.no_grad()
def predict_probs(model: nn.Module, ds: WindowDataset, device: torch.device, batch_size: int = 32) -> np.ndarray:
    model.eval()
    out = []
    for x, mask, _, _ in DataLoader(ds, batch_size=batch_size, shuffle=False):
        out.append(torch.softmax(model(x.to(device), mask.to(device)), dim=-1).cpu().numpy())
    return np.concatenate(out) if out else np.zeros((0, NUM_CLASSES))


def _load(work: Path, sessions: list[dict], layer: int, cfg: dict) -> list[SessionFeatures]:
    return [load_session(work, s, layer, cfg) for s in sessions]


def train_run(work: Path, cfg: dict, train_sessions: list[dict], val_sessions: list[dict], kind: str, hp: dict,
              out_dir: Path, device: torch.device, split_sha256: str | None, seed: int, synthetic: bool = False,
              resume: bool = True, log=print) -> dict:
    out_dir.mkdir(parents=True, exist_ok=True)
    seed_everything(seed)
    tr = _load(work, train_sessions, hp["layer"], cfg)
    va = _load(work, val_sessions, hp["layer"], cfg)
    past, future = window_sizes(kind, hp)
    ds_tr, ds_va = WindowDataset(tr, past, future), WindowDataset(va, past, future)
    if len(ds_tr) == 0 or len(ds_va) == 0:
        raise ValueError(f"empty dataset: train windows {len(ds_tr)}, val windows {len(ds_va)}")
    d_in = tr[0].feats.shape[-1]

    counts = class_counts(tr)                                  # training labels only
    mode = hp["class_weighting"]
    if mode not in ("balanced", "sqrt_balanced", "none"):
        raise ValueError(f"unknown class_weighting {mode!r}")
    weights = balanced_class_weights(counts) if mode == "balanced" else (
        [w ** 0.5 for w in balanced_class_weights(counts)] if mode == "sqrt_balanced" else None)
    model = build_model(kind, d_in, hp).to(device)
    opt = torch.optim.AdamW(model.parameters(), lr=hp["lr"], weight_decay=hp["weight_decay"])
    loss_fn = nn.CrossEntropyLoss(weight=torch.tensor(weights, dtype=torch.float32, device=device) if weights else None)
    gen = torch.Generator().manual_seed(seed)
    loader = DataLoader(ds_tr, batch_size=hp["batch_size"], shuffle=True, generator=gen, drop_last=False)

    start_epoch, best, history, bad = 0, {"macro_f1": -1.0, "epoch": -1}, [], 0
    last = out_dir / "last.pt"
    if resume and last.exists():
        blob = torch.load(last, map_location=device, weights_only=True)
        if blob["meta"]["hparams"] == hp and blob["meta"]["model_kind"] == kind:
            model.load_state_dict(blob["model"])
            opt.load_state_dict(blob["optimizer"])
            start_epoch, best, history, bad = blob["epoch"] + 1, blob["best"], blob["history"], blob["bad"]
            gen.manual_seed(seed + start_epoch)
            log(f"resumed {out_dir.name} at epoch {start_epoch}")

    y_va = ds_va.labels()
    for epoch in range(start_epoch, hp["max_epochs"]):
        model.train()
        total, n = 0.0, 0
        for x, mask, y, _ in loader:
            opt.zero_grad()
            loss = loss_fn(model(x.to(device), mask.to(device)), y.to(device))
            loss.backward()
            nn.utils.clip_grad_norm_(model.parameters(), 1.0)
            opt.step()
            total += float(loss) * len(y)
            n += len(y)
        probs = predict_probs(model, ds_va, device)
        pred = probs.argmax(1)
        val = {"macro_f1": macro_f1(y_va, pred), "kappa": kappa(y_va, pred), "accuracy": float((pred == y_va).mean())}
        history.append({"epoch": epoch, "train_loss": total / max(1, n), **val})
        log(f"[{out_dir.name}] epoch {epoch} loss {total / max(1, n):.4f} val macro-F1 {val['macro_f1']:.3f} "
            f"kappa {val['kappa']:.3f}")
        meta = build_metadata(model_kind=kind, hparams=hp, cfg=cfg, d_in=d_in, class_weights=weights,
                              split_sha256=split_sha256, val_metrics=val, epoch=epoch, seed=seed,
                              synthetic=synthetic, trained=True,
                              extra={"train_class_counts": counts, "train_sessions": [s["session_id"] for s in train_sessions]})
        improved = val["macro_f1"] > best["macro_f1"]
        if improved:
            best, bad = {"macro_f1": val["macro_f1"], "epoch": epoch}, 0
            save_checkpoint(out_dir / "best.pt", model, meta)
        else:
            bad += 1
        save_checkpoint(last, model, meta, {"optimizer": opt.state_dict(), "epoch": epoch, "best": best,
                                            "history": history, "bad": bad})
        if bad >= hp["patience"]:
            log(f"early stop at epoch {epoch}")
            break
    result = {"kind": kind, "hparams": hp, "best": best, "history": history, "train_class_counts": counts,
              "class_weights": weights}
    (out_dir / "result.json").write_text(json.dumps(result, indent=1))
    return result


def sweep_grid(cfg: dict) -> list[dict]:
    t = cfg["training"]
    keys = list(t["sweep"].keys())
    base = {k: v for k, v in t.items() if k != "sweep"}
    return [{**base, **dict(zip(keys, vals))} for vals in itertools.product(*[t["sweep"][k] for k in keys])]


def select_best(run_dir: Path) -> dict:
    """Pick the run with the best VALIDATION macro-F1 per model kind and record the decision before any test look."""
    best = {}
    for res in sorted(run_dir.glob("*/result.json")):
        r = json.loads(res.read_text())
        k = r["kind"]
        if k not in best or r["best"]["macro_f1"] > best[k]["best"]["macro_f1"]:
            best[k] = {**r, "run": res.parent.name}
    sel = {kind: {"run": r["run"], "val_macro_f1": r["best"]["macro_f1"], "hparams": r["hparams"]} for kind, r in best.items()}
    (run_dir / "selection.json").write_text(json.dumps(sel, indent=1))
    return sel
