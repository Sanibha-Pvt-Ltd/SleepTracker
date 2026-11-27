# Phone-only observation prototype (rules, unvalidated)

Code: `Drowse/Features/Sleep/Observation/` (`BreathingDetector.swift`, `SleepRuleEngine.swift`,
`SleepObservationReport.swift`, `EvaluationRecorder.swift`), measurements added in `SleepAudioPipeline.swift`,
tests in `DrowseTests/SleepObservationTests.swift`.

Status: prototype for evaluation only. The app's user-facing stages are unchanged ("Sleep stages unavailable", legacy
nights labelled as such). The rule engine's output is shown only in the DEBUG "Observation debug" screen (wave icon in a
night's report). Nothing here is exported to Apple Health.

## Measurements (per minute, timestamped from the night's start)

| Signal | Source | Quality check |
|---|---|---|
| Usable audio seconds | mic buffers that are not digital silence (< -120 dBFS) or NaN | < 45 s = `partial`; 0 / uncovered = `missing` |
| Clipping | buffers reaching full scale (|sample| >= 0.999) | > 1% of buffers = `clipped` |
| Level | mean dBFS (existing) | only when audio is usable |
| Sound and movement events | adaptive noise-floor tracker (existing) | movement only for events >= +10 dB over the floor |
| Speech, snoring, coughs | Apple SoundAnalysis classifier (existing) | |
| Phone motion | accelerometer, share of 10 Hz samples with a jerk > 0.02 g | sample count; < 300 of ~600 = `partial` (not used) |
| Breathing rhythm | `BreathingDetector` (below) | status per minute: detected / notPeriodic / flatSignal / transientsDominate / insufficientAudio |

Missing-data and invalid-audio handling from earlier work is unchanged: digital silence never counts as a quiet room,
gaps are never filled, uncovered minutes are "No data".

## Breathing rhythm: what was measured

Method: band-pass the mic signal around the breath-noise band (about 250-1,900 Hz), RMS per 100 ms, then per minute:
normalise by the minute's own median (so loudness cannot matter), clip transients, remove drift (8 s), smooth (0.5 s),
and require a strong autocorrelation peak at a period of 1.5-10 s (6-40 breaths/min) with a clear swing before it and a
repeat at twice the period. Otherwise the minute's breathing is "not detected".

Reliability on controlled synthetic signals (`/tmp/breath` harness; 20 one-minute samples per row; breath bursts with
10% rate jitter in white background noise; "SNR" = breath-noise burst RMS relative to background):

| Condition | Result |
|---|---|
| SNR -15 dB | detected 0/20 |
| SNR -10 dB | 1/20 |
| SNR -5 dB | 20/20 (rate within 15%: 17) |
| SNR 0 to +10 dB | 20/20 (rate within 15%: 18-19) |
| Inhale and exhale equally loud | correct rate 17/20, other rate 3/20 |
| Irregular breathing (40% jitter) | detected 1/20 (by design: no stable rhythm) |
| White noise, loud white noise (x300), rumble | 0/100 false detections each |
| Fan with slow drift | 0/100 |
| Noise with random loud transients | 1/100 |
| Machine noise modulated at 15/min | 20/20, **indistinguishable from breathing** |

What this does NOT show: whether an iPhone 0.5-1 m from a sleeper actually hears breathing above the room's noise.
Quiet nasal breathing is often below a room's noise floor; snoring and heavy breathing are not. Real-world detection
rate is unknown until the overnight recordings below are analysed. The detector cannot say whose breathing it hears.

## Rules (`SleepRuleConfig`, version `observational-rules-v1`)

Observed layer (per minute): audio quality, motion quality, `activity` = noData / activity (speech >= 30%, >= 2
movement-strength events, or phone motion >= 10% of samples with good motion data) / soundOnly (weaker sound events,
coughs) / quiet; breathing status.

Inferred layer, each minute carries the reasons (`code` + text) that produced it:

| Rule | Decision |
|---|---|
| R1 | no usable audio -> **No data** |
| R2 | speech, or activity with more activity within ±2 min -> **Awake (observed activity)**; a single activity minute -> stays unavailable (`R2.brief-activity`); breathing measured in an activity minute -> `R2.conflict`, activity wins; snoring with speech -> `R2.conflict-snore` |
| R3 | **Asleep (likely)** only for >= 10 minutes of positive evidence (regular breathing 8-24/min with peak strength >= 0.55, or sustained snoring) with no activity; breathing-rate variation across the stretch <= 15%; up to 2 quiet minutes without a detected rhythm may be bridged; activity or missing audio always breaks a stretch. Shorter or irregular stretches stay unavailable with the reason |
| R4 | everything else -> **Stage unavailable**, with why: quiet and still but no breathing rhythm (looks the same as lying awake or an empty room), partial or clipped audio, sound events below movement strength, phone completely still ("no information") |
| (stages) | Light/Deep/REM are not produced by these rules; see the stage rule engine below |

Night notes: share of measured minutes with a breathing rhythm; "No breathing rhythm was detected at any time" when none;
"phone did not move all night" when the accelerometer saw nothing.

No sleep-cycle templates, target percentages or smoothing toward normal-looking totals exist anywhere.

## Stage rule engine (`SleepStageRuleEngine`, `stage-rules-v2`) — not clinically validated

Always on, in debug and release builds. The report's "Sleep stages" card shows the engine's real per-minute output
(subtitle "Estimated from your breathing sounds and movement — not a medical measurement") for every night with breath
measurements; nights recorded before breath measurement existed still show "Sleep stages unavailable". The home screen's
last-night card shows the Deep and REM minutes. The debug text report lists every output with rule ID, reason,
measurements and missing inputs, and each output is logged (os_log category `stage-rules`). Never exported to Apple
Health (Health only receives provider predictions); no score, efficiency or "time asleep" is derived from these stages.

Inputs per minute, all measured on the phone:

| Feature | Source |
|---|---|
| Breaths found, count, mean interval, interval CV (variability), coverage (share of 10 s windows with a breath), contrast | `BreathEventDetector`: individual breath-noise bursts, **no regularity assumption**. Intervals and CV exist only when breaths were reliably detected |
| Rhythm strength | `BreathingDetector` (autocorrelation), which by design only finds steady rhythms |
| Activity, audio quality, motion quality, sound events | observation layer (`SleepRuleEngine.observe`) |
| Context | activity within ±3 min, sound events within ±5 min, breath evidence in the previous 90 min |

Rules (every output records its rule ID, reason, measurements, missing inputs and engine version):

| ID | Output | Evidence required |
|---|---|---|
| S0 | No data | no usable audio |
| S1 | Awake | observed activity (speech ≥ 30%, ≥ 2 movement-strength events, or phone motion ≥ 10% of samples) in this minute AND another activity minute within ±2 min. A single minute (e.g. one burst of TV speech) is not Awake |
| gate | (none) | "breath evidence": good audio, no activity in this minute or within ±3 min, breaths reliably detected, rate 8-27/min. Only stretches of ≥ 10 evidence minutes (≤ 1 bridged quiet minute) are considered sleep at all |
| S2 | Deep (hypothesis) | inside a stretch: interval CV ≤ 0.08 AND rhythm strength ≥ 0.6 AND no sound events within ±5 min, for ≥ 10 consecutive minutes |
| S3 | REM (hypothesis) | inside a stretch: interval CV ≥ 0.20 AND coverage ≥ 0.8 AND contrast ≥ 6 (stricter detection quality), for ≥ 5 consecutive minutes, AND ≥ 30 breath-evidence minutes in the previous 90 min |
| S4 | Light (hypothesis) | inside a stretch: 0.08 < interval CV ≤ 0.18, for ≥ 5 consecutive minutes |
| S9 | Stage unavailable | everything else, with why: breaths not detected, activity nearby, too short, CV between 0.18 and 0.20, regular but not Deep-qualified, variable but detection not good enough, rate out of range, older night without breath measurements |

Why these thresholds (all provisional, none fitted to sleep data): CV 0.08 / 0.18 / 0.20 separate the synthetic test cases
(regular ≈ 0.03-0.05, moderately jittered ≈ 0.1-0.15, irregular ≈ 0.25-0.4) and follow the hypothesis that breathing is
most regular in N3 and most variable in REM; the run lengths (10/5/5 min) stop single minutes from flipping stages; the
REM prior-sleep requirement reflects that REM rarely starts a night; the stricter REM detection quality guards against
noise posing as variability. A minute that fails breath detection never has a CV, so it can never satisfy S3.

Breath-event detector, synthetic measurements (20 one-minute samples per cell, breath bursts in white noise):

| Breathing | SNR -10 dB | -5 dB | 0 dB | +5 dB |
|---|---|---|---|---|
| regular (5% jitter): events / rhythm detector | 0 / 8 | 0 / 20 | 20 / 20 | 20 / 20 |
| moderate (20%) | 0 / 0 | 0 / 1 | 20 / 5 | 20 / 4 |
| irregular (40%) | 0 / 0 | 0 / 0 | 20 / 1 | 20 / 1 |

When detected, the measured interval CV was within ±0.01 of the true CV and the rate within 5%. False detections per
100 noise minutes: white 0, rumble 0, fan with drift 0, random transients 1, **machine modulated at 15/min: 100**.

Known failure cases (tests named `testKnownFailure_` document some of them):
* A machine cycling its noise at a breathing pace (CPAP, oscillating fan) is labelled Deep; irregular machine bursts can be REM.
* Lying awake perfectly still with audible calm breathing gets Light or Deep.
* A bed partner's or pet's breathing is indistinguishable from the user's.
* Inhale and exhale are merged only within 2.2 s; long exhales can add extra "breaths" and inflate CV (possible false REM).
* Quiet nasal breathing below the room's noise (< 0 dB SNR for the event detector) gives no breaths, so no sleep stage.
* Nothing here has been compared with polysomnography or any commercial tracker.

## What the phone can and cannot observe

Reliable (measured directly, quality-checked): whether audio was captured, loudness, sound events and their strength,
speech/snoring/coughs (Apple's classifier; its accuracy in bedrooms is not validated here), phone motion when the phone is
on the mattress.

Uncertain: breathing rhythm in real bedrooms (only synthetic reliability so far); whose sound it is; whether a quiet,
still person is awake or asleep (calm, regular breathing while lying awake will be called "Asleep (likely)"); anything
about Light/Deep/REM.

## Verified on the iPhone 15 (2026-10-22, debug build)

| Check | How | Result |
|---|---|---|
| Short session, per-minute measurements | `-fakeSession 4 -debugAutoStopSeconds 300 -debugMinimumMinutes 1` launched with `devicectl`; files copied off | 5 minutes, each with ~60 s usable audio, ~594 accelerometer samples, level, events, breathing status; report written |
| Backgrounded for 1 minute (Settings app opened) | same run | no gap: audio seconds 60 per minute, motion samples ~595 |
| Screen locked for the whole 5 minutes | user pressed the side button | no gap: 59.8-60 s audio and 593-595 motion samples per minute; the session stopped and saved while locked |
| Evaluation recording | timeline + m4a copied and decoded | 300 s of audio, per-minute level matches the pipeline's level within 1 dB, timeline checkpoints every 60 s |
| App killed mid-recording | relaunch with `--terminate-existing` after 150 s, 60 s segments | segments 000 and 001 readable, the open segment lost (as designed) |
| Debug observation screen, "Record next night's audio" toggle | `DrowseUITests/ObservationDeviceTests` (simulator: the device run needs an Xcode account for signing the UI test runner) | screen renders the report incl. the SLEEP STAGES section, toggle switches on, the next session records |

Fixed during verification: the recorder failed silently when the microphone ran at 96 kHz (simulator; AAC rejects it):
audio is now resampled to 16 kHz and any write failure is written into `timeline.json`. An unfinished m4a is unreadable,
so recordings are now written in 10-minute segments.

Not verified: a full 8-hour night (battery, heat, memory), interruptions by phone calls or alarms, Bluetooth route changes,
the debug screen tapped by hand on the phone itself, and breathing detection on a real sleeper (nobody was breathing near the
phone in these tests: every minute was `notPeriodic`).

## When tracking stops early (termination diagnostics and recovery)

Incident 2026-10-23: tracking started 03:00:29 and the last checkpoint was 06:16:42; Drowse was not running when the user
woke, and the night was saved from the recovery alert at 08:31. No crash, watchdog, memory (jetsam) or CPU report for
Drowse exists on the phone for that day, and the iPhone's system log could not be read from the Mac (needs `sudo log
collect` or an on-device sysdiagnose), so **why iOS ended the app is unknown**. Evidence kept in
`diagnostics/2026-10-23-night/`.

What Drowse now records so the next stop can be explained:

* `Application Support/Drowse/Sleep/Diagnostics/<session-id>.jsonl`, one line per event, flushed to disk immediately:
  `session-start` (build, binary date, OS, stage-rules version, sample rate), a `heartbeat` every minute (memory footprint
  MB, thermal state, app state, protected data, battery/charging, other audio, input route, audio engine running, tap
  backlog and dropped buffers, last minute's audio seconds), and every interruption (with reason), route change, media
  services lost/reset, engine restart (with result), app background/foreground/terminate, memory warning, thermal and
  low-power change, failed checkpoint write.
* `Diagnostics/MetricKit/`: MetricKit payloads as iOS delivers them (about daily), including `applicationExitMetrics`
  (background exits by reason: memory limit, memory pressure, watchdog, CPU limit, suspended with locked file, abnormal,
  normal) and crash/hang diagnostics.

Recovery: the next launch stamps the checkpoint with the time it found it (`noticedAt`). Saving the night keeps every
checkpointed minute as recorded and stores `lastRecorded`…`noticedAt` (capped at 12 h) as uncovered minutes (No data) plus
a `recordingStop` marker with the last diagnostics event and heartbeat. The report shows "Recording stopped early" and
keeps three durations apart: Session (start until reopened, an upper bound), Recorded (minutes with audio) and Estimated
sleep (Light + Deep + REM from the stage rules, recorded minutes only). Starting a new night while an unfinished one is
pending now saves it instead of deleting it. Loss on termination: at most the last 30 s of observations; in debug
evaluation recordings, the open 10-minute segment (a `recovery.json` is written next to the finished ones).

Hardening (not proven to be the cause): the tap-to-analysis queue is capped at 48 buffers (about 4 s); excess buffers are
dropped and counted, never invented, so a stalled analysis cannot grow memory overnight. A media-services reset now
rebuilds the audio engine instead of reusing the invalid one.

## Collecting your first overnight recording

Before bed (phone unlocked, on the Mac, Xcode installed):

1. Install the debug build: `cd Drowse && xcodebuild -project Drowse.xcodeproj -scheme Drowse -destination 'generic/platform=iOS' -derivedDataPath /tmp/dd-device -allowProvisioningUpdates build`
   then `xcrun devicectl device install app --device 00008120-001C194A0169A01E /tmp/dd-device/Build/Products/Debug-iphoneos/Drowse.app`.
2. On the phone: Sleep tab > open any night with sound > wave icon (top right) > turn on **Record next night's audio for
   evaluation**.
3. Free space: about 14 MB per hour (about 120 MB for a night).
4. Reference: wear an Apple Watch with Sleep Focus / sleep tracking on, if you have one.
5. Place the phone as a user would: bedside, 0.5-1 m from your head, charger connected, Do Not Disturb on. Note fans/AC, a
   partner or pet in the room.
6. Start Sleep Tracking in Drowse at lights out. You can lock the phone. Stop it when you get up.

In the morning (phone connected and unlocked):

7. Copy everything off:
   ```
   mkdir -p ~/drowse-eval && cd ~/drowse-eval
   D=00008120-001C194A0169A01E
   xcrun devicectl device copy from --device $D --domain-type appDataContainer --domain-identifier sanibha.Drowse --source Documents/EvaluationRecordings --destination ./EvaluationRecordings
   xcrun devicectl device copy from --device $D --domain-type appDataContainer --domain-identifier sanibha.Drowse --source "Library/Application Support/Drowse/Sleep/nights.json" --destination ./nights.json
   ```
   The night's folder is the newest `EvaluationRecordings/<night id>/` with `night-000.m4a ...` and `timeline.json`.
   Check: `afinfo night-000.m4a`, play with `afplay night-000.m4a` or QuickTime.
8. The debug report for that night is on the phone (report > wave icon > Share text report); AirDrop it to the Mac.
9. Watch reference: Health app > your profile > Export All Health Data (sleep stages are in `export.xml`).
10. Turn the recording toggle off again and delete the recordings from the phone after copying (they contain everything
    said in the room). Deleting the night in Drowse does not delete `EvaluationRecordings`; reinstalling the app does.

Also useful, once each: an "empty room" night (phone recording, nobody in bed) and a 30-60 minute "lying awake quietly"
session, to measure false "Asleep (likely)" minutes directly.

Evaluation then: run the detector offline on the recording, compare minute by minute against the reference
(sleep/wake agreement, breathing detection rate during reference sleep, false "asleep" minutes in the empty-room and
awake sessions). A Watch is a consumer reference, not ground truth; a sleep study is needed for stage claims.

## Offline finding: night of 24 Oct (full audio, 343 min) — breathing recognition

Method: the app's detectors and a per-band modulation analysis (log band energy, 100 ms frames, 15 s drift removal,
spectral peak 0.12-0.6 Hz) run on the recorded audio (`diagnostics/2026-10-25-night/`).

* The 250-1900 Hz breath detector reproduces the phone's own result (0 steady-rhythm minutes; 188 minutes with too few
  breaths). A steeper filter finds fewer "breaths", so most earlier detections there were low-frequency rumble.
* A steady modulation exists only in the 2.4-7.9 kHz bands: 206 of 343 minutes at a rate of 10.05 /min, in steady runs
  far above a shuffled-minute control (150 vs 95th percentile 91 minutes). It is absent in the first 50 minutes (awake,
  restless), starts about 03:11-03:20, and persists to 07:58 with gaps around 06:11-06:40.
* **Its rate is too constant to be breathing:** mean 10.05 /min, SD 0.13 /min over 206 minutes (range 9.6-10.4), within
  the measurement resolution of a 60 s window. Human breathing rate wanders by more than that between minutes and
  across sleep stages. The pattern fits a machine cycle of about 6 s (oscillating fan, cooler, humidifier) that began
  when the user finished moving about at ~03:10. This is inference, not proof: no recording with the machine off exists.
* Consequence: using this band would label ~4.5 hours as very regular breathing (Deep). That is the documented
  "breathing-paced machine" failure, so the detector was not changed. A decisive test is a recording of the same bed
  with the machine off (or the phone away from it).
