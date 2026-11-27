# Tonight — Sleep Detective

**Better sleep starts tonight.** A native SwiftUI iOS app that helps people answer: *what should I try tonight, and what happened when I tried it?*

Loop: understand your baseline → choose one small habit change → observe seven nights → review results → decide what to try next.

Not a medical device. No sleep score, no diagnosis, no streaks.

## Run it

Open `SleepTracker.xcodeproj` in Xcode and run the **SleepTracker** scheme on an iPhone simulator or device (iOS 26).

- The shared scheme attaches `Config/Tonight.storekit`, so plans and test prices load when run **from Xcode**. Launching the built app any other way (e.g. `simctl launch`) shows the paywall's "Plans couldn't be loaded" state, by design.
- Demo scenarios: Profile (top-right button) → Demo scenarios: **New user**, **Experiment in progress**, **Completed experiment**. Demo records are labelled "Demo data" everywhere and can be deleted in Profile → Your data.
- Debug launch arguments (compiled out of release builds): `-scenario newUser|inProgress|completed`, `-tab experiments|journal|insights`, `-route result|detail|past` (with `-kind caffeine`), `-showProfile 1`, `-showPaywall 1`, `-connectHealth 1`, `-onboardingStep 0…6`, `-checkIn rested`, `-freshStart 1`, `-fakeSession 1` (synthetic interrupted recording, numbers only), `-finishFakeSession 1`, `-showSleepMode 1`, `-startSleepSession 1`.

## Design system

`Theme/Theme.swift` holds every token: `Palette` (#11191B midnight ground, #F4EFE5 ivory text, #ACC3AE sage accent, #1B2527 surface, muted secondary and faint tertiary text), `Metrics` (24 pt margin, radii, 52 pt controls), serif for key headings only (`.display`, `.serif(.title2)`) with sans for everything else, flat `.card()` and one `.heroCard()` per screen, and one filled `PrimaryButtonStyle` per screen. `Features/Shared/AppTabBar.swift` is the compact bottom navigation. No gradients, glows or shadows. Checked on iPhone 17e (narrow) and iPhone 18 Pro Max (wide).

## Tests

`SleepTrackerUITests/JourneyTests.swift` taps through the real UI on the simulator: new user → onboarding → baseline collection → log a night → relaunch (data persists); active experiment → habit check-in → pause → resume → relaunch; completed experiment → result → decision → next suggestion → Insights; one record per morning. Run with `xcodebuild test -scheme SleepTracker -destination 'platform=iOS Simulator,name=<device>'`.

## Navigation

Four tabs, with Profile (settings, data, membership) behind the person button on each:

| Tab | What it does |
|---|---|
| Tonight | Microphone sleep tracking (Start sleep tracking → dim Sleep mode → "I'm awake: save my night"; recovery card if the app was closed mid-night). One clear action ("Tonight's experiment: try your 2 PM caffeine cutoff."), editable target, seven-night progress, habit question (Yes / No / Not sure), optional reminder (can be paused), morning "How rested do you feel?", small morning summary vs your recent baseline. Baseline collection and "result ready" states. |
| Experiments | Library of five experiments (bedtime consistency, caffeine timing, evening screens, bedroom environment, wind-down), ordered by explicit rules with the reasons shown. Detail: question explored, why it may be worth observing, target, seven planned nights, daily check-in, comparable outcomes, limitations. Result screen and past experiments. |
| Journal | Manual diary: bedtime, wake time (nights across midnight resolved automatically), estimated time asleep separate from time in bed, optional awake time, how rested, adherence, short note. Corrections to imported nights keep the original values. |
| Insights | Finished experiments grouped as promising / unclear / not enough data, simple trends, saved observations, all traceable to dates, sources and number of nights. Gentle guidance only when tiredness or short sleep persists. |

## Rules (explicit and configurable)

- **One night per morning.** Records are keyed by wake day; a second record for the same morning is refused and the user is pointed to the existing one, so nothing is counted twice.
- **Sources and labels.** Imported · Apple Health, Sound estimate · iPhone, Manual, Corrected, Demo data. Priority for one morning: manual/corrected (never replaced) > Apple Health with time asleep > sound estimate > Apple Health time in bed only > demo. Correcting an imported night stores the original values (`Night.imported`), labels it Corrected, and can be undone.
- **Three counts, kept distinct.** *Elapsed* = plan evenings whose morning has arrived (paused days excluded). *Logged* = of those, mornings with any record. *Usable* = of those, records inside 2–16 h, the only ones compared. Logged-but-unusable and no-record nights are explained separately.
- **Baseline and experiment nights never overlap.** Baseline = mornings up to and including the start day, frozen at start; experiment nights = mornings after. The Journal labels each night "Baseline for…" or "Experiment night N".
- **Overnight times** are read as the shorter of "earlier on the wake day" or "the evening before" (11 PM→7 AM = 8 h, 1:30 AM→8 AM = 6.5 h).
- **Observe for longer** adds 7 planned nights; days between finishing and extending are not counted.
- **Storage problems** (can't save, or an unreadable saved file kept aside) show a banner on every tab.
- **Baseline.** Usable nights (2–16 h) in the 14 mornings up to the start day, frozen when the experiment starts. Fewer than 5 → a baseline collection period starts first; the planned experiment begins once there are enough.
- **Result.** At least 5 usable experiment nights and 5 baseline nights, else "Not enough data". Within ±20 min = similar. Restfulness is compared separately (needs 3 check-ins per side; ±15 points). Sleep and restfulness pointing different ways = mixed. Missing nights stay missing and are listed. Results always say "Other changes could also explain the difference." No statistical confidence is claimed.
- **After a result:** continue this routine, observe for longer (+7 planned nights, same baseline), or choose another experiment.
- **Recommendations** (`Core/Insights.swift → Recommender`): stated frustration (+30/+25/+20), bedtimes varying by ≥45 min (+25 bedtime consistency), typical bedtime after 12:30 AM (+10 screens), already tried (−40), already continuing (−100). Each applied rule produces the sentence shown to the user.
- Thresholds live in `ComparisonRules` and are editable in Profile → Comparison rules. Each experiment keeps the rules it started with.

## Microphone sleep tracking

- `Data/SleepRecorder.swift`: AVAudioEngine tap with `.record`/`.measurement`, background audio mode (`Config/Info.plist`) so it keeps listening with the screen locked. Each buffer becomes a loudness number and is discarded; only sound events per minute are stored, flushed every 30 s into `AppData.sleepSession` so a crash loses little.
- `Core/SleepImport.swift → SoundSleepEstimator`: onset = first 15-minute mostly-quiet stretch, wake = end of the last one (active edges trimmed), awake periods = busy runs of ≥3 min in between; under 30 min of estimated sleep → nothing saved. No stages are ever estimated.
- Thresholds (`SoundEstimatorRules`) are provisional and unvalidated against a watch.

## Membership

- Free: sleep history, manual logging, baseline observations, and the first complete experiment.
- Premium: further guided experiments, result comparisons, ongoing personalised plans.
- Test prices in `Config/Tonight.storekit`: Annual $49.99, Monthly $7.99, Lifetime $99.99. Product IDs in `PricingConfig`. No trials are configured or mentioned.
- StoreKit 2 (`Data/Purchases.swift`): products, purchase with verification, `Transaction.updates`, restore (`AppStore.sync()`), Manage subscription sheet. Premium is shown only when a verified entitlement exists.
- The dismissible premium offer appears at the end of onboarding, after the baseline, suggestion and plan.

## Privacy and measurement

- All data is a local JSON file (`Application Support/tonight-data.json`, complete file protection). No account, no server.
- Apple Health: read-only, sleep only. Microphone: no audio is recorded or saved, only per-minute counts. Export (JSON via share sheet) and delete all are in Profile.
- Product measurement (`Data/Analytics.swift`) is a local event log behind `AnalyticsTracking`: onboarding completion, data-source selection, baseline availability, experiment selection/activation, check-ins, result views, second-experiment activation, paywall views, subscription conversion. Properties come from enums only, so sleep values, Health records and journal text can't be recorded. Main metric: completed personal sleep experiments, shown separately from any claim about sleep.

## Architecture

```
Core/      Models, NightWindow, ResultEngine (pure), Recommender + Insights (pure), Day, Fmt, HealthSleepMapper + NightMerger
Data/      AppStore (@Observable state + actions), Persistence, HealthKitSleepProvider, Purchases (StoreKit 2),
           Analytics, Integrations (reminders, protocols), SampleData (demo scenarios)
Features/  Onboarding, Tonight, Experiments, Journal, Insights, Profile (settings + paywall), Shared
Theme/     Palette, typography, cards, buttons, charts
```

Integrations sit behind protocols (`SleepDataProviding`, `HealthAvailability`, `PurchaseProviding`, `ReminderScheduling`, `AnalyticsTracking`, `PersistenceStoring`). All summaries are computed from stored records.

## Platform limitations

- **Apple Health** needs a device with Health and the HealthKit capability enabled on the App ID. The simulator has no sleep data, so imports were checked with logic tests, not real watch data. iOS doesn't tell apps whether read access was granted; a declined permission looks like "no sleep found".
- **Purchases** use the local StoreKit configuration in development. Real prices, tax and availability come from App Store Connect once products are created there.
- **Reminders** are local notifications; their text never contains sleep data.
- **Microphone** tracking is a rough, unvalidated estimate and goes beyond the written spec's MVP scope (added on request). Live recording failed in this machine's simulator (audio server RPC timeout), so it needs one real night on an iPhone to confirm background listening and battery use.
