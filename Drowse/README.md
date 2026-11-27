# Drowse — a ShutEye-style sleep app (original code)

SwiftUI, iOS 17+, no third-party packages, fully offline.

Open `Drowse.xcodeproj`, run scheme **Drowse** from Xcode (the shared scheme attaches `Config/Drowse.storekit` so the paywall loads plans).

| Tab | Folder | Notes |
|---|---|---|
| Sleep | `Features/Sleep` | AVAudioEngine mic tap (single mic owner), SoundAnalysis snore detection, noise/movement events, per-minute audio/motion quality, breathing rhythm and breath-event measurement, provider-based sleep staging (`Features/Sleep/Staging`; no provider is integrated yet), phone-only stage rules (`SleepStageRuleEngine`: Awake/Light/Deep/REM/Stage unavailable/No data from breathing sounds and movement, shown in the report, not clinically validated, never exported to Health; nights recorded before breath measurement show "Sleep stages unavailable"; older nights are labelled "Legacy rule-based estimate"), Swift Charts, HealthKit write. Observation rules in `Features/Sleep/Observation`. See `docs/sleep-staging.md`, `docs/phone-observations.md`. DEBUG args: `-fakeSession 1…5` |
| Sounds | `Features/Sounds` | 16 procedural sounds (AVAudioSourceNode) plus 5 bundled meditation-music loops (instrument samples + convolution reverb), up to 5-layer mixes, saved mixes, sleep timer with fade |
| Relax | `Features/Relax` | 12 stories, 6 meditations, 3 breathing exercises; AVSpeechSynthesizer narration |
| Alarm | `Features/Alarm` | Smart wake window, synthesized tones, time-sensitive notifications |
| Profile | `Features/Profile` | StoreKit 2 paywall, onboarding, export/delete data |

Limits: audio can't detect REM; smart-window early wake works only while the app is alive; support email in `ProfileAppInfo` is a placeholder; needs a real device for mic/HealthKit/time-sensitive notifications and a signing team for the HealthKit entitlement.
