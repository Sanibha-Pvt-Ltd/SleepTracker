# Audit of the 23-night HuBERT experiment (exp2)

Scope: diagnose before any further training. Nothing was deleted; the original results are unchanged (checksums in
`audit/exp2/preserved/`). No new nights were downloaded, no HuBERT extraction was repeated, the app was not touched.
Scripts: `audit/preserve.py`, `audit/trace.py`, `audit/errors.py`, `audit/compare.py`. Outputs: `audit/exp2/*.json|csv`.

## 1. Preserved

* Copies (read-only) of the reports, `selection.json`, `test_evaluated.json`, `configs/pilot.yaml`, `splits.json`, `sessions.jsonl`,
  `excluded.json`, `run_exp2.sh`, `requirements.lock.txt`; SHA-256 recorded; originals verified identical.
* `audit/exp2/preserved/provenance.json`: for each reported model the checkpoint path + SHA-256, run, best epoch, seed
  (20260101), hyperparameters, class weights, training class counts, split hash, encoder + pinned revision, preprocessing/quality
  config and library versions. Reported results = `context-02-L12-mean-lr0.001` (best epoch 5, sha `e91f31b9…`) and
  `pool-01-L6-attention-lr0.001` (best epoch 11, sha `466a6094…`); config `configs/pilot.yaml`.
* Checkpoints re-hashed after the audit: unchanged.

## 2. Input and label correctness: no defect found

| Check | Evidence |
|---|---|
| Annotation -> epoch labels | independent XML re-parse (not the pipeline's parser): **16,471 epochs compared, 0 mismatches**, no index gaps, every `start/end` on the 30 s grid |
| Offsets / timestamps | `audio_start_time` equals `Session/RecordingStart` for all 23 sessions; EDF header start equals annotation segment start (max skew 0.0 s); every part offset a multiple of 30 s; audio ends exactly at the annotated end |
| Room microphone channel | every part has exactly one `Mic` channel at 48 kHz; the pipeline used it. An independent re-read of 69 epochs (3 per session) from the EDF, resampled separately, matches the 16 kHz cache to <= 0.5 int16 step. `Mic` vs `Tracheal` correlation <= 0.52, so they are different signals |
| Class mapping end to end | independent forward pass + independent confusion counting **reproduce all four reported confusion matrices exactly** (val and test, pool and context); checkpoint `label_map` equals the code's |
| Unusable/excluded epochs keep positions | 197 unusable epochs (195 digital silence, 2 zero-padded; 25 in test participant P1515's night, 172 in a train night): positions, labels and statuses kept; cached features are exactly zero there; `avail == audio_valid` for all sessions |
| Same preprocessing in all splits | per-epoch waveform normalisation only (stateless). The model has no BatchNorm/running statistics (only a LayerNorm with learned parameters). **Nothing is fitted on any split** |
| Cache vs current audio/encoder | feature fingerprint equal to the current config for all 23 sessions; no NaN/Inf (max |value| 8.2 in fp16); 12 random epochs (2 per split-session, both layers) recomputed with the pinned encoder: max abs diff 0.002 (fp16 rounding) vs feature std ~0.35 |
| Participant separation | no participant in two splits; each participant has exactly one session. Across all 287 annotation files `PatientDBID` and the (encrypted) `PatientID` are unique, so no repeat recordings by those keys. Three pairs of files share an encrypted `BirthDate` (likely coincidence); none of those six files is in this experiment |
| Context boundaries / masks | on the real data: 16,274 windows, **0 windows reach outside their own night**; 440 neighbour slots outside the night and 20 unusable-audio neighbours are masked; the first epochs of every night have a masked past |
| Class weights | recomputed from training labels only: Awake 3.74, **Light 0.32**, Deep 3.28, REM 3.02 (training epochs 688 / 7,962 / 785 / 851 from 15 participants) |

Conclusion: the audit found **no implementation defect** in alignment, channel, mapping, caching, splitting or windowing.
No code fix was needed or made to the reported pipeline. (A bug in my own audit script, a wrong return value, was found and
fixed before any number was used.) One option was added to training (`class_weighting: sqrt_balanced`) for the comparison below;
existing options are unchanged and the 53 tests pass.

## 3. Error analysis (reported checkpoints; hypotheses unless stated)

Per-participant tables, confusion matrices, probability distributions and false-REM / missed-Deep listings are in
`audit/exp2/errors.json`; per-epoch predictions in `audit/exp2/predictions_{context,pool}.csv`.

Facts:
* **Large generalisation gap.** Context model on its 15 training participants: accuracy 0.55-0.97, Deep recall 0.75-1.0 and REM
  recall 0.5-1.0 where present. On the 4 test participants: Deep recall 0.30 / 0.00 / 0.00 / (none), REM recall 0.09 / 0.00 /
  0.50 / 0.38.
* **REM over-prediction is concentrated.** Test participant P1669 is predicted REM for 61% of epochs (true 8%) and alone
  supplies 423 of the 737 false-REM epochs (57%); P1619 supplies 156. In validation P1621 supplies 122 of 181. Signed REM
  duration error per test night: +36, -36, +60, +194 minutes.
* **What false REM really is** (test, context): 77% true Light (mostly N2: 510; N1: 54), 22% true Deep (N3: 159), 2% Awake.
  Missed Deep (326 epochs) was called Light 51% and REM 49%. Only 14% of false REM lie within 20 epochs of a true REM epoch.
* **Probabilities are not informative for REM.** When the model says REM with probability >= 0.7 (666 test epochs) the
  epoch is REM 8% of the time, equal to the base rate (9%); false-REM epochs have median p(REM) 0.90. For Deep the probabilities
  behave sensibly (p >= 0.7: 88% true Deep, n = 50) but Deep is rarely predicted. `probabilities_calibrated: false` is correct.
* **Class weights contribute but do not explain it.** Light is weighted ~10x below the other classes. Removing the weights
  from the output lowers predicted REM on test from 25.3% to 13.6% (reference 9.1%) but would nearly remove Deep (1.2%) and
  collapses REM on validation (1.2% vs 7.6%): a trade-off, not a bug. The training-set REM share is already inflated by the
  weights (14.3% vs 8.3%).
* **Checkpoint selection is noisy.** Validation macro-F1 of the selected context run moves 0.34-0.47 between epochs while
  training loss falls steadily (0.94 -> 0.25); the best epoch (5) is a peak of that noise. The four sweep configurations
  per model differ by <= 0.02 (context) or up to 0.09 (pool).

Hypotheses (not proven):
* The heads memorise participant-specific acoustics from only 15 training participants, then misfire on new rooms/recorders.
  Supported by near-perfect training fit versus near-zero test recall and by errors clustering by participant.
* Loud recordings are over-represented among the worst participants: median level of all test participants is -35 to -39 dBFS and
  of the worst validation participant -36 dBFS, versus -35 to -50 for training (9 of 15 below -40). This is an association in
  8 participants. Per-epoch normalisation removes level but not the spectral content of a noisy room.
* N3 and REM may share acoustic cues (deep, regular breathing) that this representation cannot separate at 4 participants per split.

## 4. Bounded comparison (validation only; test never loaded; embeddings reused; 15 runs, 95 CPU-minutes)

Reference = the exp2-selected context configuration (layer 12, mean pooling, lr 1e-3, balanced weights, hidden 128, dropout 0.3,
context 4+4), re-run with a shortened schedule (max 10 epochs, patience 3) and 3 seeds; one factor changed at a time, 2 seeds.
Mean (range) over seeds, validation set of 4 participants (2,839 epochs; reference REM share 7.6%).

| Variant | Seeds | Macro F1 | Kappa | Deep recall | REM recall | Predicted REM share | Minutes / run |
|---|---|---|---|---|---|---|---|
| reference | 3 | 0.466 (0.41-0.50) | 0.282 | 0.32 | 0.19 | 5.4% (1.7-9.3) | 5.4 |
| class weights sqrt | 2 | 0.484 (0.47-0.50) | 0.303 | 0.25 | 0.11 | 2.9% (0.9-4.8) | 6.5 |
| class weights none | 2 | 0.462 (0.44-0.48) | 0.286 | 0.29 | 0.05 | 2.5% (0.8-4.1) | 6.0 |
| hidden 32 | 2 | 0.420 (0.39-0.45) | 0.227 | 0.36 | 0.32 | 14.7% (3.4-26.0) | 7.1 |
| dropout 0.6 | 2 | 0.487 (0.47-0.50) | 0.290 | 0.29 | 0.26 | 9.1% (7.8-10.4) | 8.4 |
| context 1+1 | 2 | 0.407 (0.40-0.41) | 0.178 | 0.30 | 0.24 | 11.7% (3.5-19.9) | 3.8 |
| causal 4+0 (no future context) | 2 | 0.438 (0.43-0.44) | 0.256 | 0.32 | 0.17 | 4.3% (2.8-5.8) | 7.7 |

Reading:
* **Seed noise is as large as most differences.** The reference alone ranges 0.41-0.50 macro F1 and 1.7-9.3% predicted REM
  across three seeds. Sqrt weights and dropout 0.6 (+0.02) are within that noise; **no setting is a demonstrated improvement.**
* Shorter context (1+1) is lower (0.41 vs 0.47) and the causal 4+0 variant is lower (0.44), so neighbouring and future epochs
  appear to help somewhat; with 2-3 seeds on 4 participants that is suggestive only. It matters for latency: future context
  costs 150 s of delay.
* Weighting changes the REM/Deep trade-off but not the overall level; the predicted REM share on the validation set moves between
  0.8% and 26% depending mostly on the seed.
* Nothing here used the test split, and no expected stage percentages were imposed.

## 5. Decision

**Confirmed bugs/fixes:** none in the experiment pipeline. No fix to the reported results is warranted.

**Main error pattern (evidence above):** poor generalisation to unseen participants, with REM probabilities that carry no information
on test, driven by a few participants/recordings, and strong seed/participant variance. Not a labelling, alignment, caching or
leakage problem.

**Remaining uncertainty:** with 4 validation and 4 test participants the true level of Deep/REM skill is unknown (anything from
near zero to modest is consistent with the data); whether loudness/room explains the bad participants; whether
N3-vs-REM confusion is intrinsic to the audio; whether any of this transfers to iPhone audio. Participant bootstrap intervals
cannot be computed with these splits.

**Recommended next experiment (one):** grouped (leave-participants-out) cross-validation over all 23 participants with the
*reference* configuration, 3 seeds, no tuning, on the existing embeddings.
* Purpose: replace the noisy 4-person validation/test with out-of-fold predictions for all 23 participants (>= 1 prediction for every
  epoch), giving a participant-bootstrap interval for macro F1 / kappa / per-stage recall and per-participant error rates. It answers
  "is there a real, positive Deep/REM skill across people, and is the REM over-prediction specific to a few recordings?" before
  any more data or modelling is bought. It also supplies the sample needed to test the loudness hypothesis (does error correlate with
  recording level across 23 participants).
* Cost: no download, no re-extraction. 5 folds x 3 seeds x ~6 CPU-minutes = ~1.5 hours, ~1 GB of outputs.
* Decision rule fixed in advance: if the participant-level lower confidence bound for Deep and REM recall is not above the
  always-Light baseline, stop pursuing audio-only Deep/REM with this representation; otherwise decide on a larger or iPhone-audio study.
  This does not promise that more data will fix it.
