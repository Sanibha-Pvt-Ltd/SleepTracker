# Tonight (working name)

> Stop tracking bad sleep. Start testing what helps.

A native SwiftUI prototype: turn existing sleep history into one small change to try tonight, guide one seven-night experiment at a time, then compare recorded sleep and morning feelings with your own baseline. **Not a medical device. All numbers are estimates.**

## Run it

1. Open `SleepTracker.xcodeproj` in Xcode 26 or later (project targets iOS 27, SwiftUI, no third-party packages).
2. Pick an iPhone simulator (or a device with your own signing team) and press Run.
3. First launch shows onboarding. Later launches open the three tabs: **Tonight**, **Experiments**, **Nights**.

To explore every state quickly: **Tonight → gear → Sample scenarios**, then pick one.

| Scenario | What you see |
|---|---|
| Empty | No nights, no experiments |
| Experiment in progress | Caffeine cutoff, "Night 3 of 7", evening question |
| Experiment paused | Paused card, Resume |
| Result ready | Seven valid nights, "See result" |
| Completed results | Longer/similar/disagreement results in Past experiments; free experiment used, so starting another shows the Premium preview |
| Insufficient data | 14 evenings, 4 valid nights → "Not enough nights to tell" |

Loading a scenario replaces local data. All scenario data is `source = .sample` and labelled "Sample data" in the UI. Settings → Delete sample data removes it (and any experiment built on it). Settings → Delete all my data wipes everything.

Debug builds also accept launch arguments (`-scenario active -tab experiments -route result -showSettings 1 -showNightForm 1 -checkIn rested -freshStart 1 -samplePreview 1 -onboardingStep 4 -openLatestNight 1 -fakeSession 1 -finishFakeSession 1 -showSleepMode 1 -startSleepSession 1 -connectHealth 1`), used for screenshots. They're compiled out of release builds.

## What works

- Onboarding (7 steps), no account, no paywall before you see your nights.
- Morning check-in (Tired / Okay / Rested, skippable) that reveals last night's duration and a factual observation after answering.
- Manual night logging/editing/deleting with source labels, "Edited" markers, a 30-night dot trend. Manual bed/wake times are a *logged window*, never measured sleep. Stages/awakenings appear only when a source supplied them; editing a night's times drops everything the source supplied.
- **Apple Health** (read-only, sleep only): connect in onboarding or Settings → Sleep sources. Imports the last 30 nights on connect, and again every time the app comes to the foreground or you tap Sync now.
- **Microphone sleep tracking**: Tonight → Start sleep tracking opens a dim Sleep mode. It keeps listening with the screen locked (background audio mode). In the morning, "I'm awake" estimates the night. If the app was closed overnight, Tonight offers to save what was recorded.
- Five experiments with explanation, limitations, editable target, one daily yes/no question. One at a time. Setup, progress, pause/resume, stop, result, past experiments. Results are frozen when finished or stopped and stay accessible.
- Result screen: baseline vs experiment average recorded sleep with night counts; rested mornings with separate denominators; adherence recorded separately; always "Other changes could also explain the difference."; longer / shorter / similar / insufficient / disagreement.
- Premium gating: the first *complete* experiment is free (a result with "Not enough nights to tell" does not use it up; stopped ones don't count). Nights and results are never gated. Subscription preview is dismissible with unpriced Monthly/Annual placeholders and a disabled button.
- Settings: reminders (real local notifications; permission is requested only when you turn it on), pause mode, comparison rules, data deletion, privacy, safety note.
- Local persistence: one atomic JSON file in Application Support (`tonight-data.json`). An unreadable file is moved aside, not overwritten.
- Dynamic Type (layouts reflow with `ViewThatFits`), VoiceOver labels/values on charts and dots, shapes + text in addition to colour, Reduce Motion respected via `calmAnimation`.

## Provisional comparison rules

Defined in `Core/Models.swift` (`ComparisonRules`), editable in Settings → Comparison rules, and copied onto each experiment when it starts so later changes never rewrite a result. They are heuristics, not validated statistics.

| Rule | Default |
|---|---|
| Valid night | A logged/recorded night between 2 h and 16 h whose wake day matches the morning after an experiment evening |
| Aim for | 7 valid experiment nights |
| Extend | Up to 7 more evenings when nights are missing (paused days don't count) |
| Insufficient | < 5 valid experiment nights **or** < 5 baseline nights → "Not enough nights to tell" |
| Baseline | Valid nights in the 14 mornings up to the start day, **frozen at start** |
| "Similar" sleep | Averages within 20 min |
| Rested comparison | Only mornings with a check-in; needs ≥ 3 on each side; differs at ≥ 15 percentage points |
| Disagreement | Longer sleep but fewer rested mornings, or shorter sleep but more rested |
| Adherence | Yes / No / No answer counted separately; **never** excludes a night |

Logic lives in `Core/ResultEngine.swift` (pure functions).

## Sleep sources

Comparisons use `Night.durationMinutes`: recorded/estimated **time asleep** when the source has it, otherwise the bed-to-wake window.

**Apple Health** (`Data/HealthKitSleepProvider.swift` → `Core/SleepImport.swift`, `HealthSleepMapper`)
- Records more than 2 h apart are separate nights; nights under 1 h (naps) are ignored; one night per wake day.
- Time asleep, stages and awakenings come from **one** source per night, the one with the most time asleep, so a watch and a sleep app writing the same night aren't added together.
- Bed/wake times come from "In bed" records when present. A night with only "In bed" (e.g. iPhone sleep schedule) gets no time-asleep value and is shown as a window.
- iOS never tells apps whether read access was denied, so "no sleep found" is reported instead.

**Microphone** (`Data/SleepRecorder.swift` → `SoundSleepEstimator`)
- Audio is reduced on the audio thread to a loudness value per buffer and discarded. A sound event is a buffer ≥ 12 dB above an adaptive background level (2 s apart at most once). Only **events per minute** are kept, plus –1 for minutes with no audio (e.g. during a call).
- Estimate (provisional, `SoundEstimatorRules`): a minute with ≥ 3 events is "active"; sleep starts at the first 15-minute stretch with ≤ 2 active minutes and ends after the last one; inside that span, runs of ≥ 3 active minutes are awake periods. Under 30 min estimated sleep → nothing saved. No sleep stages are ever estimated from sound.
- The thresholds are untested guesses. Tune them against real nights (e.g. compared with an Apple Watch) before trusting the numbers.

**One night per morning** (`NightMerger`)
1. Nights you typed in or edited are never replaced.
2. Sample nights are replaced by any real night.
3. Apple Health with time asleep > microphone estimate > Apple Health time-in-bed only.
4. A newer reading from the same source updates the old one.

## Architecture

```
Core/      Day, Models, ResultEngine, SleepImport (Health mapping, merge, sound estimate), Formatting   (no UI, no I/O)
Data/      AppStore (@Observable), Persistence, SampleData, HealthKitSleepProvider, SleepRecorder, Integrations
Config/    Info.plist (background audio), SleepTracker.entitlements (HealthKit)
Theme/     Palette, fonts, card/button styles, dot-strip charts
Features/  Onboarding, Tonight, Experiments, Nights, Settings
```

## Unfinished integrations

- **HealthKit on a device:** requires the HealthKit capability on your App ID. Xcode's automatic signing adds it from `Config/SleepTracker.entitlements` when you build to a device with your team. The Simulator has no sleep data unless you add some in its Health app.
- **StoreKit 2:** not connected. `EntitlementProviding` is the seam. No products, prices, purchase, restore, or receipt handling exist; the preview intentionally shows no prices.
- **Microphone estimate is unvalidated.** It hasn't been compared against a reference (watch or sleep lab) yet. It has also only been run in the Simulator (Mac microphone), not overnight on an iPhone. Check battery use and background survival on a real device before relying on it.
- **Not built (by design for this build):** sleep scores, smart alarms, audio recording/playback, snore detection, AI chat, diagnosis, streaks, badges, ads, social.
- **Known gaps:** no unit-test target yet (the engine and importers are pure and test-ready); no iPad-specific layout; no data export; bedtime-consistency experiment doesn't compute actual bedtime variance; no widget/Live Activity for an active recording.
