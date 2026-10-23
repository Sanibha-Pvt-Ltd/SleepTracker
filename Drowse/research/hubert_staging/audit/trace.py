"""Step 2: trace annotation -> aligned epoch -> cached embedding, with checks that do NOT reuse the pipeline's own
parsing/labeling code where an independent re-implementation is cheap. Read-only. No listening to audio.
"""
import csv, json, math, random, re
import xml.etree.ElementTree as ET
from pathlib import Path

import numpy as np
import pyedflib
import torch
from scipy.signal import resample_poly

root = Path(__file__).resolve().parents[1]
work = root / "data/work"
raw = root / "data/raw/mirror"
out = root / "audit/exp2"
sessions = [json.loads(l) for l in (work / "manifest/sessions.jsonl").read_text().splitlines()]
splits = json.loads((work / "manifest/splits.json").read_text())
report = {}

# ------------------------------------------------------------------ independent annotation parsing
MAP = {"Wake": 0, "NonREM1": 1, "NonREM2": 1, "NonREM3": 2, "REM": 3}

def indep_labels(rml_path):
    t = ET.parse(rml_path).getroot()
    ns = "{*}"
    dur = float(t.find(f".//{ns}Session/{ns}Duration").text)
    start = t.find(f".//{ns}Session/{ns}RecordingStart").text
    st = [(float(s.get("Start")), s.get("Type")) for s in t.iterfind(f".//{ns}UserStaging//{ns}Stage")]
    n = int(dur // 30)
    lab = []
    for k in range(n):
        lo, hi = 30 * k, 30 * k + 30
        inside = [s for s, _ in st if lo < s < hi]                    # a stage change strictly inside the epoch
        cur = [typ for s, typ in st if s <= lo]
        typ = cur[-1] if cur else None
        lab.append(-1 if (inside or typ not in MAP) else MAP[typ])
    return n, lab, start, dur

# 2a-2c: labels, offsets, timestamps
checks = {"labels_mismatch_epochs": 0, "label_epochs_compared": 0, "epoch_count_mismatch": [], "table_index_gaps": 0,
          "start_end_not_30s_grid": 0, "skews_s": {}, "offset_s": {}, "audio_vs_annotation_s": {}}
for s in sessions:
    sid = s["session_id"]
    n, lab, rml_start, dur = indep_labels(raw / s["annotation_path"].replace("APNEA_RML/", "APNEA_RML/"))
    rows = list(csv.DictReader(open(work / "epochs" / f"{sid}.csv")))
    if len(rows) != n:
        checks["epoch_count_mismatch"].append((sid, len(rows), n))
    for k, r in enumerate(rows[:n]):
        checks["labels_mismatch_epochs"] += int(int(r["label"]) != lab[k])
        checks["label_epochs_compared"] += 1
        checks["table_index_gaps"] += int(int(r["epoch"]) != k)
        checks["start_end_not_30s_grid"] += int(int(r["start_s"]) != 30 * k or int(r["end_s"]) != 30 * k + 30)
    checks["skews_s"][sid] = [p["edf_vs_segment_start_s"] for p in s["audio_parts"]]
    checks["offset_s"][sid] = [p["offset_s"] for p in s["audio_parts"]]
    last = max(p["offset_s"] + p["audio_duration_s"] for p in s["audio_parts"])
    checks["audio_vs_annotation_s"][sid] = round(last - dur, 1)
    assert s["audio_start_time"] == rml_start, (sid, s["audio_start_time"], rml_start)
checks["max_abs_edf_vs_segment_skew_s"] = max(abs(x) for v in checks["skews_s"].values() for x in v)
checks["all_part_offsets_multiple_of_30s"] = all(o % 30 == 0 for v in checks["offset_s"].values() for o in v)
report["labels_and_timing"] = checks

# ------------------------------------------------------------------ channel + audio alignment re-derivation
rng = random.Random(7)
chan = {"sessions": {}, "max_abs_diff_vs_cache_int16_lsb": 0.0, "epochs_compared": 0, "mic_vs_tracheal_abs_corr": []}
for s in sessions:
    sid = s["session_id"]
    labs_seen = set()
    for part in s["audio_parts"]:
        with pyedflib.EdfReader(str(raw / part["path"])) as f:
            L = [l.strip() for l in f.getSignalLabels()]
            labs_seen.add(tuple(L))
            mic = [i for i, l in enumerate(L) if l == "Mic"]
            tra = [i for i, l in enumerate(L) if l == "Tracheal"]
            assert len(mic) == 1 and f.getSampleFrequency(mic[0]) == 48000, (sid, L)
    chan["sessions"][sid] = {"mic_channel_label": "Mic", "n_distinct_label_layouts": len(labs_seen),
                             "sample_rate": 48000, "chosen_by_pipeline": s["audio_parts"][0]["channel"]}
    # independent re-read of 3 epochs (valid ones) straight from the EDF and compare with the 16 kHz cache
    cache = np.load(work / "audio16k" / f"{sid}.npy", mmap_mode="r")
    rows = list(csv.DictReader(open(work / "epochs" / f"{sid}.csv")))
    valid = [k for k, r in enumerate(rows) if int(r["audio_valid"])]
    def interior(k):
        t0 = 30 * k
        return any(p["offset_s"] + 2 <= t0 and t0 + 32 <= p["offset_s"] + p["audio_duration_s"] for p in s["audio_parts"])
    valid = [k for k in valid if interior(k)]
    for k in rng.sample(valid, 3):
        t0 = 30 * k
        part = next(p for p in s["audio_parts"] if p["offset_s"] + 2 <= t0 and t0 + 32 <= p["offset_s"] + p["audio_duration_s"])
        with pyedflib.EdfReader(str(raw / part["path"])) as f:
            L = [l.strip() for l in f.getSignalLabels()]
            mi, ti = L.index("Mic"), L.index("Tracheal")
            a = int((t0 - part["offset_s"]) * 48000)
            pad = 48000
            x = f.readSignal(mi, start=max(0, a - pad), n=30 * 48000 + 2 * pad, digital=True).astype(np.float64) / 32768
            lead = min(pad, a)
            y = resample_poly(x, 1, 3)[lead // 3: lead // 3 + 480000]
            tr = f.readSignal(ti, start=a, n=30 * 48000, digital=True).astype(np.float64)
        c = np.asarray(cache[k * 480000:(k + 1) * 480000], dtype=np.float64) / 32768
        d = np.max(np.abs(c - y)) * 32768
        chan["max_abs_diff_vs_cache_int16_lsb"] = max(chan["max_abs_diff_vs_cache_int16_lsb"], float(d))
        chan["epochs_compared"] += 1
        ytr = resample_poly(tr, 1, 3)
        chan["mic_vs_tracheal_abs_corr"].append(round(float(abs(np.corrcoef(c, ytr[:c.size])[0, 1])), 3))
report["channel_and_audio_alignment"] = chan

# ------------------------------------------------------------------ cache consistency / missing epochs
import sys
sys.path.insert(0, str(root / "src"))
from sleepaudio.config import load_config, feature_fingerprint
cfg = load_config(root / "configs/pilot.yaml")
cache_chk = {"fingerprint_now": feature_fingerprint(cfg), "sessions_with_other_fingerprint": [], "shape_mismatch": [],
             "avail_ne_audio_valid": [], "nonzero_features_at_unusable_epochs": [], "nonfinite_sessions": [],
             "unusable_by_reason": {}, "unusable_label_positions_kept": 0, "unusable_total": 0, "fp16_max_abs": 0.0}
for s in sessions:
    sid = s["session_id"]
    meta = json.loads((work / "features" / sid / "meta.json").read_text())
    if meta["fingerprint"] != cache_chk["fingerprint_now"] or not meta["complete"]:
        cache_chk["sessions_with_other_fingerprint"].append(sid)
    rows = list(csv.DictReader(open(work / "epochs" / f"{sid}.csv")))
    avail = np.load(work / "features" / sid / "avail.npy")
    for layer in (6, 12):
        f = np.load(work / "features" / sid / f"L{layer}.npy", mmap_mode="r")
        if f.shape[0] != len(rows):
            cache_chk["shape_mismatch"].append((sid, layer, f.shape, len(rows)))
        arr = np.asarray(f)
        if not np.isfinite(arr.astype(np.float32)).all():
            cache_chk["nonfinite_sessions"].append((sid, layer))
        cache_chk["fp16_max_abs"] = max(cache_chk["fp16_max_abs"], float(np.abs(arr).max()))
        bad = [k for k in range(len(rows)) if not avail[k] and np.abs(arr[k].astype(np.float32)).sum() != 0]
        if bad:
            cache_chk["nonzero_features_at_unusable_epochs"].append((sid, layer, bad[:5]))
    if [bool(int(r["audio_valid"])) for r in rows] != avail.tolist():
        cache_chk["avail_ne_audio_valid"].append(sid)
    for k, r in enumerate(rows):
        if not int(r["audio_valid"]):
            cache_chk["unusable_total"] += 1
            cache_chk["unusable_by_reason"][r["audio_reason"]] = cache_chk["unusable_by_reason"].get(r["audio_reason"], 0) + 1
            cache_chk["unusable_label_positions_kept"] += int(int(r["epoch"]) == k and r["label_status"] != "")
report["cache_consistency"] = cache_chk

# recompute a few cached embeddings with the real pinned encoder and compare (a handful of epochs, not a re-extraction)
from sleepaudio.audio import normalize_waveform
from sleepaudio.features import encode_epochs, load_encoder
enc = load_encoder(cfg, torch.device("cpu"))
rng2 = random.Random(11)
recomputed = []
by_split = {"train": [], "val": [], "test": []}
for s in sessions:
    by_split[splits["session_split"][s["session_id"]]].append(s["session_id"])
for split, sids in by_split.items():
    for sid in rng2.sample(sids, 2):
        rows = list(csv.DictReader(open(work / "epochs" / f"{sid}.csv")))
        k = rng2.choice([i for i, r in enumerate(rows) if int(r["audio_valid"])])
        cache = np.load(work / "audio16k" / f"{sid}.npy", mmap_mode="r")
        wav = (np.asarray(cache[k * 480000:(k + 1) * 480000], dtype=np.float32) / 32768.0)[None]
        f = encode_epochs(enc, wav, [6, 12], 5, torch.device("cpu"))
        for layer in (6, 12):
            c = np.load(work / "features" / sid / f"L{layer}.npy", mmap_mode="r")[k].astype(np.float32)
            recomputed.append({"split": split, "session": sid, "epoch": k, "layer": layer,
                               "max_abs_diff": float(np.abs(c - f[layer][0]).max()), "feature_std": float(c.std())})
report["recomputed_embeddings"] = recomputed

# ------------------------------------------------------------------ participant separation, repeat recordings
dup = {"PatientDBID": {}, "PatientID": {}, "BirthDate": {}}
for f in sorted((raw / "APNEA_RML").glob("*.rml")):
    t = ET.parse(f).getroot()
    for key in dup:
        e = t.find(f".//{{*}}{key}")
        dup[key].setdefault(e.text if e is not None else None, []).append(f.stem)
sep = {k: {"files": sum(len(v) for v in d.values()), "distinct_values": len(d),
           "values_shared_by_multiple_files": {str(val)[:12]: v for val, v in d.items() if len(v) > 1 and val}} for k, d in dup.items()}
part_split = splits["participant_split"]
sess_part = {s["session_id"]: s["participant_id"] for s in sessions}
sep["sessions_per_participant_in_experiment"] = {p: sum(1 for x in sess_part.values() if x == p) for p in part_split}
sep["participant_in_multiple_splits"] = [p for p in part_split if len({splits["session_split"][s] for s, pp in sess_part.items() if pp == p}) > 1]
sep["strata_counts"] = {k: sum(1 for v in splits["strata"].values() if v == k) for k in set(splits["strata"].values())}
report["participant_separation"] = sep

# ------------------------------------------------------------------ normalisation: nothing is fitted on any split
state = torch.load(root / "runs/exp2/context-02-L12-mean-lr0.001/best.pt", map_location="cpu", weights_only=True)["model"]
report["normalisation"] = {"per_epoch_waveform_normalisation": "stateless, uses only the epoch itself",
                           "model_state_keys_with_running_stats": [k for k in state if "running" in k or "num_batches" in k],
                           "layernorm_keys": [k for k in state if "norm" in k],
                           "dataset_level_statistics_used": False}

(out / "trace.json").write_text(json.dumps(report, indent=1, default=str))
print(json.dumps({
    "labels": {k: report["labels_and_timing"][k] for k in ("labels_mismatch_epochs", "label_epochs_compared", "epoch_count_mismatch", "table_index_gaps", "start_end_not_30s_grid", "max_abs_edf_vs_segment_skew_s", "all_part_offsets_multiple_of_30s")},
    "audio_vs_annotation_s_range": [min(report["labels_and_timing"]["audio_vs_annotation_s"].values()), max(report["labels_and_timing"]["audio_vs_annotation_s"].values())],
    "channel": {"epochs": chan["epochs_compared"], "max_diff_lsb": round(chan["max_abs_diff_vs_cache_int16_lsb"], 3), "mic_tracheal_corr_max": max(chan["mic_vs_tracheal_abs_corr"])},
    "cache": {k: v for k, v in cache_chk.items() if k not in ("fp16_max_abs",)} | {"fp16_max_abs": cache_chk["fp16_max_abs"]},
    "recomputed_max_abs_diff": max(r["max_abs_diff"] for r in recomputed), "feature_std_typ": float(np.median([r["feature_std"] for r in recomputed])),
    "separation": {k: (v if k in ("participant_in_multiple_splits", "strata_counts") else {kk: vv for kk, vv in v.items() if kk != "values_shared_by_multiple_files"} if isinstance(v, dict) and "files" in v else None) for k, v in sep.items() if k != "sessions_per_participant_in_experiment"},
    "shared_ids": {k: sep[k]["values_shared_by_multiple_files"] for k in ("PatientDBID", "PatientID", "BirthDate")},
    "multi_session_participants": {p: n for p, n in sep["sessions_per_participant_in_experiment"].items() if n > 1},
    "normalisation": report["normalisation"]}, indent=1, default=str))
