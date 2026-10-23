# sleepaudio: phone-audio sleep staging research (frozen HuBERT + trained heads)

Isolated research project. It does **not** touch the Drowse app, its provider interface, or its missing-data fixes.
Production iOS integration comes only after useful performance is demonstrated on labelled data.

**Status (read this first):** the pipeline is implemented, tested (51 tests) and has run end to end on a 9-night real-data
pilot (PSG-Audio via an unofficial mirror, real HuBERT). The pilot is **pilot-grade only**: the heads beat the
"always Light" baseline for Awake vs Light on unseen participants (validation kappa 0.19-0.25), but **Deep recall was 0 and
REM ~0.01**, and the 2 test participants contained no Deep or REM at all. Nothing here is evidence that Deep/REM staging
works, nor of performance on iPhone audio. Details: `docs/RESULTS.md`.

Goal: four estimated stages from an iPhone-style ambient microphone: Awake, Light (N1+N2), Deep (N3), REM.
HuBERT (`facebook/hubert-base-ls960`, pinned revision `dba3bb02fda4248b6e082697eee756de8fe8aa8a`) is only a frozen
audio feature extractor; the sleep-specific classifier is trained here.

## Setup

```bash
cd Drowse/research/hubert_staging
uv venv --python 3.12 .venv && source .venv/bin/activate
uv pip install -r requirements.lock.txt && uv pip install -e . --no-deps
pytest                       # 50 tests, synthetic fixtures only, ~20 s, offline
sleepaudio hardware          # measured device support (see docs/RESULTS.md)
```

## Workflow (every step is a command; `--work` = data/work, `--runs` = runs/exp by default)

| Step | Command |
|---|---|
| Hardware / acceleration check | `sleepaudio hardware --benchmark` |
| Inspect raw dataset | `sleepaudio inspect-dataset --raw-root <dir> --limit 5` |
| Get data (annotations only, always works) | `sleepaudio fetch --pilot 10 --seed 0` |
| Get audio (large; unofficial mirror, needs `cas-server.xethub.hf.co`) | `sleepaudio fetch --pilot 10 --seed 0 --audio` |
| Manifest + participant splits | `sleepaudio manifest --raw-root <dir>` |
| Validate manifest/alignment/splits | `sleepaudio validate --raw-root <dir>` |
| Resource estimate (before the full run) | `sleepaudio estimate --benchmark` |
| Preprocess (16 kHz cache, labels, quality flags) | `sleepaudio preprocess --raw-root <dir>` |
| Frozen HuBERT features (resumable) | `sleepaudio extract` |
| Train baselines + heads (sweep on validation) | `sleepaudio train --kind all --sweep` |
| Choose by VALIDATION, unlock test | `sleepaudio select` |
| Validation report | `sleepaudio evaluate --split val` |
| Final test report (once) | `sleepaudio evaluate --split test` |
| Stage a WAV | `sleepaudio infer --wav night.wav --checkpoint runs/exp/<run>/best.pt --start-time 2026-01-01T23:00:00` |

`infer` exits with code 2 and `model not trained` when the checkpoint is missing, not marked trained, or fit on
synthetic test data. It never emits stages in those cases.

## Design (what each piece guarantees)

* **Data**: only the ambient `Mic`/`Microphone` EDF channel (48 kHz) is read. Tracheal contact mic, `Snore`
  sensor, EEG/EOG/EMG/ECG and all other channels are never inputs (`edf.py` selects one ambient channel or raises).
* **Preprocessing** (`audio.py`, shared by training and inference): polyphase resample to mono 16 kHz; per-30 s-epoch
  zero-mean/unit-variance normalisation, identical to `Wav2Vec2FeatureExtractor(do_normalize=True)` which is what
  the checkpoint's `preprocessor_config.json` specifies (a unit test compares the two). This removes absolute
  loudness; `rms_dbfs` is kept per epoch.
* **Labels** (`labels.py`, `rml.py`): non-overlapping 30 s epochs on the recording-start grid; N1+N2 -> Light, N3 -> Deep,
  `NotScored`/`QuietSleep`/epochs with two stages -> excluded but kept in the table. Unknown stage types raise.
* **Quality** (`audio.py`): quiet is valid. Unusable = `digital_silence`, `zero_padded`, `constant_signal`, `clipped`,
  `corrupt`, `incomplete_epoch`, `missing_audio`. Unusable epochs are excluded from supervised training and
  reported as `unavailable` at inference; their timestamps stay in `data/work/epochs/<session>.csv`.
* **Splits** (`manifest.py`): by participant, assigned from ids and a seed only, *before* any features, windows or
  labels are looked at. A leakage assertion runs in `manifest` and `validate`. Test is locked until `select`
  has written `selection.json` and can be evaluated once (`--force-repeat` is recorded).
* **Models** (`models.py`): `MajorityBaseline`; `PoolClassifier` (masked-mean or attention pooling over cached frame
  embeddings); `ContextClassifier` (same epoch encoder + small BiGRU over +-N neighbouring epochs, predicts the
  centre epoch; unusable neighbours are masked with a learned "missing" vector).
* **Future context / latency**: a context model needs `context_future` epochs after the centre epoch. Default
  `context_future: 4` means a stage for epoch k appears 4 x 30 s + 30 s = 150 s after epoch k began, plus compute
  (0.7 s per epoch on this machine). `pool` models need only the epoch itself (30 s).
* **Class weights** (`data.py`): inverse frequency from training labels only. No cycle or percentage priors anywhere.
* **Reproducibility**: seeds, encoder revision, label map, preprocessing and training config are stored in every feature
  shard fingerprint and every checkpoint (`checkpoint.py`). Feature extraction resumes per 32 epochs; training resumes
  from `last.pt`.
* **Honest output** (`infer.py`): per-epoch `start_s`/`end_s` (+ ISO times), softmax probabilities, `stage`, and
  `status: unavailable` with a reason. `probabilities_calibrated: false`: they are model scores, not confidence.

Feature cache default: layers `[6, 12]`, 20 ms frames mean-pooled x5 (10 Hz) -> 299 x 768 float16 per layer per epoch
(0.44 MiB/layer/epoch). Layer is a validation-selected hyperparameter.

## Layout

```
configs/default.yaml   all settings (encoder pin, quality thresholds, split, training grid)
src/sleepaudio/        labels, rml, edf, audio, manifest, preprocess, features, data, models, train, evaluate, infer, hw, fetch, cli
tests/                 synthetic fixtures (conftest.py: FOR SOFTWARE TESTS ONLY) + real-annotation checks
docs/DATA.md           dataset access, license, format, verified facts
docs/RESULTS.md        measured results, blockers, what is and is not done
docs/NEXT_STEPS.md     compression, Core ML, real-iPhone testing
```

## Licenses

| Item | License |
|---|---|
| PSG-Audio (Korompili et al., Sci Data 2021; ScienceDB doi 10.11922/sciencedb.00345) | CC BY 4.0 (stated by the dataset page snippet and the mirror; the official page was unreachable here, see docs/DATA.md). Cite the dataset and paper. |
| `facebook/hubert-base-ls960` | Apache-2.0 (model card front matter). Pre-trained on LibriSpeech (CC BY 4.0). |
| transformers / PyTorch / scikit-learn / SciPy | Apache-2.0 / BSD-3 / BSD-3 / BSD-3 |
| This research code | part of the Drowse repository |

Derived embeddings of CC BY data keep the attribution requirement. Never publish audio from the dataset.
