# Results and status (measured vs not done)

## Completed and verified

| Item | Evidence |
|---|---|
| Pipeline code: fetch, manifest, validate, preprocess, extract, train, select, evaluate, infer | 50 tests pass (`pytest`, ~20 s) including a full CLI run (manifest -> preprocess -> extract -> train sweep -> select -> evaluate val/test -> infer) on synthetic fixtures |
| Label alignment | exact expected class sequences on a hand-built RML; mixed-stage epochs excluded; unknown stage types raise; **all 287 real `.rml` files parse, all boundaries on the 30 s grid** |
| Normalisation | unit test: `normalize_waveform` equals transformers `Wav2Vec2FeatureExtractor(do_normalize=True)` (the pinned checkpoint's setting) to 1e-4 |
| Resampling | 48 kHz -> 16 kHz polyphase: tone frequency preserved, exact length, content above 8 kHz removed; block-wise reading with 1 s padding matches one-shot resampling to within int16 rounding |
| Missing / unusable audio | digital silence, zero padding, constant signal, clipping, NaN, short epoch, missing audio each flagged with a reason; very quiet real audio stays valid |
| Participant separation | split by participant before features; two sessions of one participant stay together; deterministic; independent of labels; leakage assertion |
| Test-set discipline | `evaluate --split test` refused before `select`, refused on a second look unless `--force-repeat` (recorded) |
| Resumable | feature extraction interrupted mid-session resumes and yields byte-identical features; training resumes from `last.pt` only when hyperparameters match |
| Checkpoints | contain weights, label map, encoder name + pinned revision, preprocessing + quality config, training config, seed, class weights, split hash, library versions; reload gives identical outputs; format/label-map mismatch refused |
| Honest inference | missing, not-trained, or synthetic checkpoint -> `model not trained`, exit code 2, no stages; unusable epochs -> `unavailable` with reason; timestamps contiguous and non-overlapping |

## Measured hardware (Apple M5, 16 GB RAM, 168 GB free disk, torch 2.5.1)

| Device | HuBERT-base, one 30 s epoch | Notes |
|---|---|---|
| CPU (4 torch threads, default) | **0.74 s** (40x real time) | works |
| CPU (10 threads) | 0.63 s (47x) | works |
| Apple MPS | **fails** | `NotImplementedError: Output channels > 65536 not supported at the MPS device` in the CNN front end for 30 s input (`sleepaudio hardware` proves it); `PYTORCH_ENABLE_MPS_FALLBACK=1` does not help. The transformer stack alone runs on MPS at 0.29 s/epoch vs 0.49 s on CPU, the CNN stack costs 0.24 s on CPU, so a CPU-CNN + MPS-transformer split could reach about 0.53 s/epoch (not implemented: ~1.4x, not worth the complexity yet) |
| CUDA | not available on this machine (code path untested here) |

`--device auto` therefore selects CUDA if present, else CPU. Benchmarks use a randomly initialised model of the same
architecture because the weights could not be downloaded (weights do not change speed).

## Estimates for the full PSG-Audio v3 release (287 nights, 1,385 recorded hours, 166,147 epochs)

| Resource | Amount |
|---|---|
| Raw EDF download | ~985 GB (cannot fit on this disk; batch by session) |
| 16 kHz int16 audio cache | ~149 GiB (delete per session after extraction) |
| Frozen-HuBERT feature cache, layers [6, 12], 10 Hz, fp16 | ~142 GiB (0.88 MiB/epoch); one layer ~71 GiB |
| Encoder time on this machine | ~29-34 h CPU (plus EDF decoding/resampling) |
| Classifier training on cached features | minutes to a few hours per run on CPU |

A 10-night pilot (seeded random sample, ~34 GB of EDF, ~5,300 epochs) would need ~1 h of encoder time.

## Pilot on real data (completed; PILOT-GRADE ONLY)

The network reached the data and weights later. The pilot ran end to end with `scripts/run_pilot.sh` and
`configs/pilot.yaml`.

* **Data**: 10 sessions drawn by a seeded random sample of session ids (never by labels) from the UNOFFICIAL Hugging Face
  mirror, rev `cb22565b…`. One session (`00001339-100507`, part 2) has an all-zero EDF header (corrupt in the mirror) and
  was excluded and recorded in `manifest/excluded.json`. 9 sessions remain: 5 train, 2 validation, 2 test participants.
* **Encoder**: real `facebook/hubert-base-ls960` at the pinned revision, frozen, CPU, ~1 s per 30 s epoch (~1.8 h for 5,987 epochs).
* **Quality**: 5,987 epochs; one night had 25 unusable epochs (24 digital silence, 1 zero-padded), excluded from training.
* **Labels available for training (train+val+test)**: Awake 476, Light 4,509, REM 343, Deep 238. **4 of 9 nights have no Deep, 3 have no REM.**
* **Selection** on validation macro-F1 (grid: layer 6/12 x mean/attention pooling): pool = layer 12, mean (val 0.406);
  context = layer 6, attention (val 0.348).

### Validation (2 participants, 1,504 epochs: Awake 108, Light 1086, Deep 140, REM 170)

| model | macro F1 | kappa | accuracy |
|---|---|---|---|
| majority (always Light) | 0.210 | 0.000 | 0.722 |
| pool | 0.406 | 0.249 | 0.739 |
| context | 0.348 | 0.191 | 0.728 |

Context model: Awake recall 0.58 / precision 0.49; Light recall 0.95; **Deep recall 0 (never predicted)**; **REM recall 0.01**.
Predicted share: Light 91%, Awake 8.6%, REM 0.4%, Deep 0%. This is class collapse toward Light for Deep and REM.

### Test (looked at once, after selection; 2 participants, 862 epochs)

| model | macro F1 | kappa | accuracy |
|---|---|---|---|
| majority (always Light) | 0.441 | 0.000 | 0.790 |
| pool | 0.619 | 0.224 | 0.759 |
| context | 0.688 | 0.357 | 0.805 |

**These test numbers must not be read as 4-stage performance.** Neither test participant has any Deep or REM epoch
(only Awake 181 and Light 681), so macro F1 here averages two classes. The context model's per-night TST error was
+13.5 and +25.5 min; Deep/REM errors are meaningless (reference is zero). Participant bootstrap is disabled (n = 2).

### What the pilot does and does not show

* Shows: the pipeline runs on real data with real HuBERT features, and the heads beat the majority baseline on kappa and
  macro F1 for Awake vs Light on unseen participants (kappa 0.19-0.36).
* Does not show: any ability to detect Deep or REM (validation recall 0 and ~0), generalisation (2 validation and 2 test
  participants), or anything about iPhone audio at home. Class weighting did not prevent collapse for Deep/REM here.
* Likely limits: very few Deep/REM examples in the training participants (5 people), a clinical apnea cohort, and
  per-epoch loudness normalisation that removes absolute level.

## Experiment 2: 23 nights, Deep/REM-stratified splits (completed; still small)

`scripts/run_exp2.sh`, `configs/pilot.yaml` (unchanged settings). Data: the 9 pilot nights + 14 nights chosen from the
annotations because each has >= 40 Deep and >= 40 REM epochs (unofficial mirror). **The selection skews toward long
apnea-clinic nights with Deep/REM, so it is not representative of typical users.** Participants (23): 15 train, 4 validation,
4 test, stratified by Deep/REM presence (annotation counts only). Features reused from the pilot where available.
The pilot's test participants were seen in the pilot; splits were re-drawn, so this is not a clean untouched test of the
pilot's design, only of the unchanged settings. Selection on validation: pool = layer 6, attention (val 0.447);
context = layer 12, mean (val 0.474). Test looked at once.

| Split (epochs) | model | macro F1 | kappa | accuracy | recall Awake / Light / Deep / REM |
|---|---|---|---|---|---|
| val (2,839) | majority | 0.213 | 0.000 | 0.742 | 0 / 1 / 0 / 0 |
| val | pool | 0.447 | 0.237 | 0.703 | 0.46 / 0.85 / 0.19 / 0.24 |
| val | context | 0.474 | 0.286 | 0.722 | 0.54 / 0.86 / 0.33 / 0.08 |
| **test (3,149)** | majority | 0.208 | 0.000 | 0.711 | 0 / 1 / 0 / 0 |
| **test** | pool | 0.366 | 0.136 | 0.551 | 0.56 / 0.67 / 0.01 / 0.32 |
| **test** | context | 0.417 | 0.177 | 0.574 | 0.66 / 0.69 / 0.14 / 0.21 |

Test details (context): Deep precision 0.84 but recall 0.14 (Deep is rarely predicted); **REM precision 0.07** with 25% of
epochs predicted REM vs 9% reference (over-prediction); Awake precision 0.55. Per-night mean absolute error on test:
total sleep time 8.8 min, Deep 40.8 min, REM 81.4 min (4 nights). Participant-level test macro F1 0.28-0.44, kappa 0.07-0.28.
Validation to test dropped (context macro F1 0.47 -> 0.42, kappa 0.29 -> 0.18), consistent with high variance between
participants and selection on only 4 validation people. Bootstrap intervals are disabled (n = 4).

Reading: unlike the pilot, the heads now show some Deep and REM signal above chance/baseline, and Awake is detected
moderately well. It is **weak and unreliable**: accuracy on test is *below* the always-Light baseline (0.57 vs 0.71), REM is
badly over-predicted, Deep is mostly missed, and results vary strongly between participants. Not usable as user-facing
staging. Still untested: iPhone audio, the general population, and any compression.
### Next experiments (before scaling)

More participants (many more nights, including those with Deep/REM), stratify so every split contains Deep and REM,
try the single-layer/other-layer and fine-tuning variants, add absolute-level side features as an ablation, then re-run
selection on validation and look at a fresh test split once.

## How to finish (when the two downloads are possible)

```bash
sleepaudio fetch --pilot 10 --seed 0 --audio          # or copy the files in by hand
sleepaudio manifest && sleepaudio validate
sleepaudio estimate --benchmark
sleepaudio preprocess && sleepaudio extract
sleepaudio train --kind all --sweep && sleepaudio select
sleepaudio evaluate --split val                        # read, iterate on validation only
sleepaudio evaluate --split test                       # once, after model selection is final
```

With ~10 participants the split is about 6/2/2 and any number is pilot-grade (participant-bootstrap intervals are
disabled below 5 test participants). Scale to many more participants before drawing conclusions, and expect Deep
and REM to be the weak classes because they are rare in this dataset (docs/DATA.md).

## What would count as success, and what would not

* Compare every model against the majority baseline on macro-F1 and kappa, not accuracy (always-"Light" gets 82.8%).
* Report Deep and REM recall/precision and per-night minute errors separately; investigate predicted-vs-reference share
  (`collapse` section of the report flags classes never predicted and Deep over-prediction).
* Accuracy comparable to commercial apps cannot be claimed from this work: that needs a study that runs the same nights
  through those apps against PSG.
