"""Command line entry point: `sleepaudio <command>` (see README.md for the full workflow)."""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from .checkpoint import ModelNotTrainedError
from .config import load_config


def _cfg(args) -> dict:
    return load_config(args.config)


def _split_sessions(work: Path):
    from .manifest import read_jsonl
    sessions = read_jsonl(work / "manifest" / "sessions.jsonl")
    splits = json.loads((work / "manifest" / "splits.json").read_text())
    by = {"train": [], "val": [], "test": []}
    for s in sessions:
        by[splits["session_split"][s["session_id"]]].append(s)
    return sessions, splits, by


def cmd_hardware(args):
    from .features import pick_device
    from .hw import benchmark_encoder, hardware_report
    rep = hardware_report()
    if args.benchmark:
        rep["benchmark"] = benchmark_encoder(pick_device(args.device))
    print(json.dumps(rep, indent=1))


def cmd_inspect(args):
    from .edf import inspect_edf
    from .rml import epoch_labels, parse_rml
    raw = Path(args.raw_root)
    rmls = sorted((raw / "APNEA_RML").glob("*.rml"))[: args.limit]
    print(f"{len(list((raw / 'APNEA_RML').glob('*.rml')))} annotation files, showing {len(rmls)}")
    for rml in rmls:
        s = parse_rml(rml)
        labels = epoch_labels(s.stages, int(s.duration_s // 30))
        counts: dict[str, int] = {}
        for _, t, st in labels:
            counts[t or st] = counts.get(t or st, 0) + 1
        print(f"- {rml.stem}: start {s.recording_start.isoformat()} duration {s.duration_s / 3600:.2f} h "
              f"segments {len(s.segments)} epochs {counts}")
        for edf in sorted((raw / "APNEA_EDF" / rml.stem).glob("*.edf"))[:1]:
            i = inspect_edf(edf)
            print(f"    {edf.name}: channel '{i.channel_label}' {i.sample_rate} Hz, EDF start {i.start.isoformat()}, "
                  f"labels {list(i.all_labels)}")
        if not (raw / "APNEA_EDF" / rml.stem).exists():
            print("    (no EDF audio present locally)")


def cmd_fetch(args):
    from .fetch import fetch_mirror
    fetch_mirror(Path(args.raw_root), args.sessions, args.pilot, args.seed, args.audio, args.revision)


def cmd_manifest(args):
    from .manifest import SourceInfo, build_manifest, validate_manifest, write_splits
    cfg = _cfg(args)
    work = Path(args.work)
    src = SourceInfo(args.source_kind, args.source_detail)
    rows = build_manifest(args.raw_root, work / "manifest", src, args.sessions or None)
    if not rows:
        sys.exit(f"no sessions found under {args.raw_root}: each needs APNEA_RML/<id>.rml AND APNEA_EDF/<id>/*.edf "
                 "(audio is not present; see docs/DATA.md)")
    splits = write_splits(rows, cfg["split"], cfg["seed"], work / "manifest" / "splits.json", stratify=args.stratify)
    counts = {k: sum(1 for v in splits["participant_split"].values() if v == k) for k in ("train", "val", "test")}
    print(f"{len(rows)} sessions, participants per split {counts}")
    problems = validate_manifest(args.raw_root, rows, splits)
    print("manifest problems:", problems or "none")


def cmd_validate(args):
    from .manifest import read_jsonl, validate_manifest
    work = Path(args.work)
    rows = read_jsonl(work / "manifest" / "sessions.jsonl")
    splits = json.loads((work / "manifest" / "splits.json").read_text())
    problems = validate_manifest(args.raw_root, rows, splits)
    print(json.dumps(problems, indent=1) if problems else "manifest valid")
    sys.exit(1 if problems else 0)


def cmd_preprocess(args):
    from tqdm import tqdm
    from .audio import QualityConfig
    from .manifest import read_jsonl
    from .preprocess import preprocess_session
    cfg, work = _cfg(args), Path(args.work)
    q = QualityConfig.from_dict(cfg["quality"])
    rows = read_jsonl(work / "manifest" / "sessions.jsonl")
    for s in tqdm(rows, desc="sessions"):
        if args.sessions and s["session_id"] not in args.sessions:
            continue
        summ = preprocess_session(Path(args.raw_root), work, s, q, force=args.force)
        tqdm.write(f"{s['session_id']}: {summ['n_epochs']} epochs, valid audio {summ['valid_audio_coverage']:.3f}, "
                   f"trainable {summ['n_trainable']}, unusable {summ['unusable_reasons']}")


def cmd_estimate(args):
    from .features import pick_device
    from .hw import benchmark_encoder, estimate
    from .manifest import read_jsonl
    cfg, work = _cfg(args), Path(args.work)
    rows = read_jsonl(work / "manifest" / "sessions.jsonl")
    spe = benchmark_encoder(pick_device(args.device))["seconds_per_30s_epoch"] if args.benchmark else None
    print(json.dumps(estimate(rows, cfg, spe), indent=1))


def cmd_extract(args):
    from tqdm import tqdm
    from .features import extract_session, load_encoder, pick_device
    cfg, work = _cfg(args), Path(args.work)
    sessions, _, by = _split_sessions(work)
    dev = pick_device(args.device)
    model = load_encoder(cfg, dev, args.encoder_path)
    todo = [s for s in sessions if not args.sessions or s["session_id"] in args.sessions]
    for s in todo:
        with tqdm(total=s["n_epochs"], desc=s["session_id"]) as bar:
            extract_session(work, s["session_id"], cfg, model, dev, args.batch_size, progress=bar.update)


def cmd_train(args):
    from .features import pick_device
    from .train import sweep_grid, train_run
    cfg, work, runs = _cfg(args), Path(args.work), Path(args.runs)
    _, splits, by = _split_sessions(work)
    dev = pick_device(args.device)
    kinds = ["pool", "context"] if args.kind == "all" else [args.kind]
    grids = sweep_grid(cfg) if args.sweep else [{k: v for k, v in cfg["training"].items() if k != "sweep"}]
    for kind in kinds:
        for i, hp in enumerate(grids):
            name = f"{kind}-{i:02d}-L{hp['layer']}-{hp['pool']}-lr{hp['lr']}"
            train_run(work, cfg, by["train"], by["val"], kind, hp, runs / name, dev, splits["participants_sha256"],
                      cfg["seed"], synthetic=args.synthetic, resume=not args.no_resume)


def cmd_select(args):
    from .train import select_best
    print(json.dumps(select_best(Path(args.runs)), indent=1))


def cmd_evaluate(args):
    from .evaluate import check_test_guard, evaluate_split, write_reports
    from .features import pick_device
    cfg, work, runs = _cfg(args), Path(args.work), Path(args.runs)
    _, _, by = _split_sessions(work)
    check_test_guard(runs, args.split, args.force_repeat)
    sel = json.loads((runs / "selection.json").read_text()) if (runs / "selection.json").exists() else {}
    ckpts = {k: runs / v["run"] / "best.pt" for k, v in sel.items()} if not args.checkpoint else {Path(c).parent.name: Path(c) for c in args.checkpoint}
    res = evaluate_split(work, cfg, by[args.split], by["train"], ckpts, pick_device(args.device),
                         allow_synthetic=args.allow_synthetic_checkpoint)
    write_reports(runs, args.split, res)
    if args.split == "test":
        (runs / "test_evaluated.json").write_text(json.dumps({"evaluated": True, "repeat": bool(args.force_repeat)}))
    print(f"wrote {runs / (args.split + '_report.md')}")


def cmd_infer(args):
    from .infer import infer_wav, write_predictions
    try:
        res = infer_wav(args.wav, args.checkpoint, device=args.device, start_time=args.start_time,
                        encoder_path=args.encoder_path, allow_synthetic=args.allow_synthetic_checkpoint)
    except ModelNotTrainedError as e:
        print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(2)
    if args.out:
        write_predictions(res, args.out)
    else:
        print(json.dumps(res, indent=1))


def main(argv=None):
    p = argparse.ArgumentParser(prog="sleepaudio", description=__doc__)
    p.add_argument("--config", default=None)
    sub = p.add_subparsers(dest="cmd", required=True)

    def add(name, fn, **kw):
        sp = sub.add_parser(name, help=kw.get("help"))
        sp.set_defaults(fn=fn)
        sp.add_argument("--work", default="data/work")
        sp.add_argument("--raw-root", default="data/raw/mirror")
        sp.add_argument("--device", default="auto")
        return sp

    s = add("hardware", cmd_hardware, help="report CPU/GPU/RAM/disk and verify acceleration")
    s.add_argument("--benchmark", action="store_true")
    s = add("inspect-dataset", cmd_inspect, help="inspect annotations / EDF headers of a raw dataset directory")
    s.add_argument("--limit", type=int, default=5)
    s = add("fetch", cmd_fetch, help="download sessions from the (unofficial) Hugging Face mirror")
    s.add_argument("--sessions", nargs="*", default=None)
    s.add_argument("--pilot", type=int, default=0, help="seeded random sample of N sessions")
    s.add_argument("--seed", type=int, default=0)
    s.add_argument("--audio", action="store_true", help="also download the EDF audio parts (large)")
    s.add_argument("--revision", default="cb22565b02c6161be30d791ad72847ec8bd0de5a")
    s = add("manifest", cmd_manifest, help="build sessions.jsonl + participant splits")
    s.add_argument("--sessions", nargs="*", default=None)
    s.add_argument("--stratify", action="store_true", help="stratify participants by Deep/REM presence (annotation counts)")
    s.add_argument("--source-kind", default="unofficial_mirror", choices=["official", "unofficial_mirror", "local"])
    s.add_argument("--source-detail", default="Samuelsantos777/psg-audio-v3-unofficial-mirror@cb22565b02c6161be30d791ad72847ec8bd0de5a")
    add("validate", cmd_validate, help="validate manifest, file presence, alignment and splits")
    s = add("preprocess", cmd_preprocess, help="ambient mic -> 16 kHz cache + per-epoch labels/quality")
    s.add_argument("--sessions", nargs="*", default=None)
    s.add_argument("--force", action="store_true")
    s = add("estimate", cmd_estimate, help="compute/storage estimate for the manifest")
    s.add_argument("--benchmark", action="store_true")
    s = add("extract", cmd_extract, help="frozen HuBERT embeddings (resumable)")
    s.add_argument("--sessions", nargs="*", default=None)
    s.add_argument("--batch-size", type=int, default=8)
    s.add_argument("--encoder-path", default=None, help="OFFLINE TESTS ONLY: local encoder dir instead of the pinned revision")
    s = add("train", cmd_train)
    s.add_argument("--runs", default="runs/exp")
    s.add_argument("--kind", default="all", choices=["pool", "context", "all"])
    s.add_argument("--sweep", action="store_true")
    s.add_argument("--no-resume", action="store_true")
    s.add_argument("--synthetic", action="store_true", help="mark checkpoints as fit on synthetic test data (inference refuses them)")
    s = add("select", cmd_select, help="choose hyperparameters from VALIDATION results and unlock the test split")
    s.add_argument("--runs", default="runs/exp")
    s = add("evaluate", cmd_evaluate)
    s.add_argument("--runs", default="runs/exp")
    s.add_argument("--split", default="val", choices=["val", "test"])
    s.add_argument("--checkpoint", nargs="*", default=None)
    s.add_argument("--force-repeat", action="store_true")
    s.add_argument("--allow-synthetic-checkpoint", action="store_true", help="SOFTWARE TESTS ONLY")
    s = add("infer", cmd_infer, help="stage a WAV recording (fails with 'model not trained' without a trained checkpoint)")
    s.add_argument("--wav", required=True)
    s.add_argument("--checkpoint", required=True)
    s.add_argument("--out", default=None)
    s.add_argument("--start-time", default=None, help="ISO time of the first sample (adds start_time/end_time)")
    s.add_argument("--allow-synthetic-checkpoint", action="store_true", help="SOFTWARE TESTS ONLY")
    s.add_argument("--encoder-path", default=None)

    args = p.parse_args(argv)
    args.fn(args)


if __name__ == "__main__":
    main()
