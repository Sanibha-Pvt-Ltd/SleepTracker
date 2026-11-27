# Sleep staging in Drowse

Status: the architecture is in place; **no inference provider is integrated**. New nights show recording
observations and "Sleep stages unavailable". Nothing in the app derives a stage from loudness or movement.

## Data model

| Concept | Type | Meaning |
|---|---|---|
| Observation | `SleepMinute` | What the mic/accelerometer measured per minute: loudness, detected events, coverage. A valid quiet minute is an observation, not evidence for Deep or REM. |
| Prediction | `SleepStagePrediction` | `start`/`end`, `stage` (awake, light, deep, rem), `providerID`, `modelVersion`, optional `probabilities` (only if the provider supplied them), `inputQuality`, `issuedAt`. Any epoch length. |
| Timeline | `SleepStageTimeline` | Second-by-second state of a night: **no data**, **stage unavailable**, or a predicted stage. |
| Record | `SleepStagingRecord` | Saved with the night: provider identity, predictions, or the reason there are none. One provider per night. |
| Source | `SleepStageSource` | `legacyRules`, `provider(identity)`, `unavailable(reason)`, `notApplicable` (no mic). Drives all UI and Health export. |

States are never substituted for each other: when Deep cannot be established the minute is "stage unavailable", not
Light or Awake.

### Aggregation

By timestamp, never by epoch count (`SleepStageTimeline.build`):

* Each second of the night has exactly one state, so totals always equal the night's length.
* Predictions are placed at whole-second boundaries (rounded) and clipped to the night.
* Overlap: the prediction with the later `issuedAt` wins; ties go to the later `start`, then input order. A revised
  prediction replaces, a redelivered one changes nothing, and input order does not matter.
* A prediction whose `inputQuality.audioCoverage` is 0 is not placed. Malformed predictions (end <= start,
  non-finite times, invalid probabilities) are ignored and counted.
* Summary/chart minutes use the state covering most of each minute (ties: the later state). Exact seconds stay in the
  timeline and in the saved predictions.

### Providers

`SleepStagingProvider` (`Features/Sleep/Staging/SleepStaging.swift`): `availability()`, `begin`, `ingest(samples:)`,
`recordingInterrupted/Resumed`, `finish`, `abandon`. `SleepStagingRun` handles start/finish; results arriving after the
night was saved (server providers) are attached with `SleepStore.updateStaging` and the summary is rebuilt.
`SleepStagingProviders.current` is `NoStagingProvider` until an adapter is added.

**Microphone ownership:** `SleepAudioPipeline` is the only thing that captures audio and configures `AVAudioSession`.
It forwards mono samples to the provider through `setStagingSink`. A provider adapter must not start its own capture.
See the audio-input question under each option below.

### Historical records and Health

* Nights saved before this change keep their stored summary exactly (no re-analysis on load) and show
  "Legacy rule-based estimate".
* New nights record their provider. Sources are never mixed within a night; a second provider's output is rejected.
* Apple Health: time in bed always; stage samples (core/deep/REM/awake) only for provider-predicted nights; never for
  legacy or unavailable stages. Samples Drowse wrote earlier stay in Health (delete the night in Drowse to remove them).

## Provider options (official docs read 2026-10; nothing here is measured by Drowse)

| | Sleep Cycle SDK | Asleep SleepTrack SDK |
|---|---|---|
| Docs | sdk.sleepcycle.com/en/ios | docs-en.asleep.ai |
| Package | SPM `github.com/MDLabs/sleepcycle-sdk-swift` (>= 1.3.0), iOS 16+, Swift 5.9 | SPM `github.com/asleep-ai/asleep-sdk-ios`, iOS 15+ |
| Four-stage output | Yes, if the API key grants `sleepStaging` (and `realTimeSleepStaging` for live). `AnalysisResult.sleepStageIntervals` and `sleepStagePredictions` (per-epoch probabilities for awake/rem/light/deep); live stream about every 30 s. | Yes, but only on the "4 Sleep Stages Analysis" plan; the basic plan returns wake/sleep only. `sleep_stages` list, one value per 30 s (0 wake, 1 light, 2 deep, 3 REM). |
| Processing | On device (models embedded in `SleepCycleSDK`, about 16 MB; `SleepCycleSDKSlim` downloads them on first init). Network needed for authorization (embedded) or authorization + model download (slim). | Server. The SDK converts audio to mel spectrograms and uploads every 30 s; server analysis runs every 5 min; the report needs the session closed and analysis complete (SDK polls about 30 s after stop, else fetch later). |
| Audio input | `startAnalysis(config:using:)` takes a `DataSource` ("live or file replay" per the parameter list); `AudioEventListener` returns raw samples out. **I found no documented way to feed external buffers**; to confirm with Sleep Cycle. Optional second mic channel is stereo only. | SDK owns the audio session (v3.1.7+; `.playAndRecord`, mixWithOthers; do not call `setCategory`/`setActive`; built-in mic always). `setDeliveryDelegate` delivers raw PCM to the app so the SDK stays the single owner. Ingests its own capture, not external audio. |
| Min data | Not stated in what I read. | At least 5 consecutive minutes and at least 70% of the session uploaded, else `TOO_SHORT_FOR_ANALYSIS` / `TOO_MANY_DEFECTS_IN_SLEEP_STAGES`. |
| Background / interruptions | Audio background mode required. `resumeAnalysis()` after the app is killed; `audioHealthStream` reports healthy / flatline / missingInput (maps onto `StageInputQuality`). | Audio background mode required. `didInterrupt`/`didResume`, 10 s auto-recovery, route-change delegates, foreground recovery. Needs network to upload; upload errors have their own handling. |
| Access / licence | API key from Sleep Cycle ("contact Sleep Cycle"); sandbox request form; licence page exists (not readable when I fetched it). Commercial terms and pricing not public. | API key self-serve from the dashboard (Live and Test environments); enterprise contract plan decides which metrics (4-stage) you get; invalid sessions are not billed. I did not read pricing. |
| Validation evidence | Vendor page claims "PSG validation" and ongoing FDA/CE submissions; **I found no published numbers or independent study of the SDK.** (The PSG study I found, Bhat 2015, tested a different app, Azumio Sleep Time.) | No vendor numbers read. Peer-reviewed home-PSG study of a sound-based model from the same research area (Tran et al., JMIR 2023, n = 45 nights): 4-stage accuracy 59.4%, kappa 0.416, macro F1 0.582; 3-stage accuracy 76.2%, kappa 0.557; sleep/wake accuracy 88.5%. **I did not establish that it is the model in this SDK.** |

### Recommendation

**Sleep Cycle SDK**, conditional on four things Drowse cannot check without access:

1. A Sleep Cycle API key with `sleepStaging` (and ideally `realTimeSleepStaging`, `audioEvents`).
2. Written confirmation whether the SDK accepts externally captured audio. If it cannot, the pipeline must take its
   samples from the SDK (`AudioEventListener`) instead of its own tap. That is a change to `SleepAudioPipeline`
   (the single owner becomes the SDK), not something to run alongside it.
3. Commercial licence terms that cover an app of Drowse's size.
4. Drowse's own evaluation (below). Neither vendor's accuracy claims are evidence for Drowse's users.

Why: it fits Drowse's offline, privacy-first positioning (on-device after authorization), returns per-epoch
probabilities, reports audio health, and resumes after an app kill. Asleep is the fallback if server processing is
acceptable: self-serve keys are quicker, but audio-derived spectrograms leave the phone, staging needs the enterprise plan,
and the app's privacy copy and "works offline" claim would change.

## Remaining external prerequisites

* A Sleep Cycle API key (or an Asleep key plus the 4-stage plan). None exists in this repository or on this machine;
  nothing was initialised and no inference was run.
* Adding the SPM package, enabling Background Modes > Audio (already needed for tracking), and writing the adapter
  (`SleepStagingProvider`) that maps SDK output to `SleepStagePrediction`. The mapping must copy SDK-supplied
  probabilities and model version only.
* Running it on the iPhone (UDID in the project notes) with the real key. Simulator runs cannot establish overnight
  reliability.

## Evaluation plan (needed before any stage is presented as accurate)

Data

* Synchronised phone audio and expert-scored polysomnography for the same nights: AASM 30 s epochs scored by a
  technologist and reviewed by a sleep physician, blind to the provider output.
* Clock alignment: record a marker event (a clap plus the PSG light-off/event button) and measure the offset between
  phone and PSG clocks; require it under 1 s or correct for it.
* Phone as users place it (bedside, 0.5-1 m, mattress), across phone models, rooms with fans/AC, partners, pets, and
  a spread of age, sex, BMI and AHI. Home nights (level 2 PSG) as well as lab nights.
* Participants held out from any tuning. Report confidence intervals with participants as the resampling unit.

Metrics (computed by `DrowseTests/StagingEvaluation.swift` on two `SleepStageTimeline`s, in seconds, so epoch length
does not matter)

* 4-stage confusion matrix (reference by provider) plus the 3-stage (wake/NREM/REM) and 2-stage (wake/sleep) collapses.
* Per-stage precision and recall (and F1), Cohen's kappa.
* Duration error per night: provider minus reference for total sleep time, sleep onset latency, wake after sleep onset,
  and Light/Deep/REM minutes (Bland-Altman limits of agreement, not only means).
* Usable coverage: share of reference-staged time that has a provider stage. Report accuracy on the covered time
  and accuracy with unavailable/no-data counted as errors, and list nights excluded and why.
* Compare with a majority-class baseline and, on the same nights, the legacy rule-based estimate (which already
  exists for historical recordings) to quantify how wrong it was.

Overnight reliability (separate from accuracy; on a real iPhone)

* 8-hour runs screen-locked and on charger and on battery: gap minutes, restarts, dropped samples.
* Injected interruptions: phone call, alarm, Siri, headphones connect/disconnect, app kill and resume, low power,
  network loss (server providers).

Decision rule: pass/fail thresholds per stage, fixed in advance with a sleep clinician, before looking at provider output.
Deep and REM may be shown only if their own per-stage results pass; otherwise show what passes (for example
wake/sleep) and keep the rest "unavailable".

## What this repository cannot answer yet

* How accurate any provider's Light, Deep or REM is for Drowse's phones, rooms and users.
* Whether Sleep Cycle's SDK accepts external audio, and its licence terms.
* Whether the published sound-staging study corresponds to the Asleep SDK model.
