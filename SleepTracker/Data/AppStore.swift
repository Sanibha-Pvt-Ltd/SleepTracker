import Foundation
import Observation

enum AppTab: Hashable { case tonight, experiments, nights }

enum ExperimentRoute: Hashable {
    case setup(ExperimentKind)
    case progress(UUID)
    case result(UUID)
    case past
}

enum NightSaveError: Error, Equatable {
    case invalidWindow
    case duplicate
    var message: String {
        switch self {
        case .invalidWindow: "Wake time must be after bedtime, and the window can't exceed 16 hours."
        case .duplicate: "A night is already logged for that morning. Edit it instead."
        }
    }
}

/// What happened when a microphone recording was finished.
enum SleepTrackingOutcome: Equatable {
    case saved(Night)
    /// A night that ranks higher (entered by you, or Apple Health with time asleep) already exists for that morning.
    case keptExisting(Night)
    /// The recording was too short or too noisy to estimate any sleep. Nothing was saved.
    case noSleepDetected(recordedMinutes: Int)
}

@Observable
final class AppStore {
    var data: AppData { didSet { persistence.save(data) } }
    var now = Date()
    var selectedTab: AppTab = .tonight
    var experimentsPath: [ExperimentRoute] = []
    var showSubscriptionPreview = false
    var reminderNotice: String?
    /// Result of the last Apple Health connect/sync, shown in onboarding and Settings.
    var healthNotice: String?
    var isSyncingHealth = false
    /// Result of the last finished microphone recording, shown on Tonight.
    var sleepTrackingOutcome: SleepTrackingOutcome?
    /// Error starting a recording (permission, audio hardware), shown on Tonight.
    var sleepTrackingError: String?
    var showSleepMode = false
    let recorder: SleepRecorder

    @ObservationIgnored private let persistence: PersistenceStoring
    @ObservationIgnored private let entitlements: EntitlementProviding
    @ObservationIgnored private let reminders: ReminderScheduling
    @ObservationIgnored private let healthProvider: HealthKitSleepProvider
    @ObservationIgnored private let sampleProvider: SleepDataProviding

    init(persistence: PersistenceStoring = JSONFilePersistence(),
         entitlements: EntitlementProviding = PrototypeEntitlements(),
         reminders: ReminderScheduling = LocalNotificationScheduler(),
         healthProvider: HealthKitSleepProvider = HealthKitSleepProvider(),
         sampleProvider: SleepDataProviding = SampleSleepProvider(),
         recorder: SleepRecorder = SleepRecorder()) {
        self.persistence = persistence
        self.entitlements = entitlements
        self.reminders = reminders
        self.healthProvider = healthProvider
        self.sampleProvider = sampleProvider
        self.recorder = recorder
        self.data = persistence.load()
        recorder.onMinutes = { [weak self] minutes in self?.appendSessionMinutes(minutes) }
        #if DEBUG
        // Dev aid: `-scenario active -tab experiments` on the launch command line.
        let args = UserDefaults.standard
        if let name = args.string(forKey: "scenario"), let s = SampleScenario(rawValue: name) { loadScenario(s) }
        if args.bool(forKey: "freshStart") { data = AppData() }
        if args.bool(forKey: "samplePreview") {
            data.nights = SampleData.previewNights(from: today - 20, to: today)
            data.dataPath = .samplePreview
        }
        if let level = args.string(forKey: "checkIn").flatMap(RestedLevel.init(rawValue:)) {
            data.checkIns[today.key] = level
        }
        switch args.string(forKey: "tab") {
        case "experiments": selectedTab = .experiments
        case "nights": selectedTab = .nights
        default: break
        }
        if let route = args.string(forKey: "route") {
            let e = activeExperiment ?? pastExperiments.first
            switch route {
            case "progress": if let e { experimentsPath = [.progress(e.id)] }
            case "result": if let e { experimentsPath = [.result(e.id)] }
            case "setup": experimentsPath = [.setup(.bedtime)]
            case "past": experimentsPath = [.past]
            default: break
            }
            if !experimentsPath.isEmpty { selectedTab = .experiments }
        }
        // `-fakeSession 1`: a synthetic 7.5 h recording the app "was closed during" (no audio involved).
        if args.bool(forKey: "fakeSession") {
            let minutes = (0..<450).map { m -> Int in
                if m < 25 || m >= 440 { return 5 }            // settling in / getting up
                if (210..<218).contains(m) { return 4 }       // a stretch awake
                return Int(SampleData.unit(m, 9) * 2.4)       // occasional quiet rustles (0–2)
            }
            let start = Date().addingTimeInterval(-450 * 60)
            data.sleepSession = SleepSession(startedAt: start, minutes: minutes, lastUpdated: Date())
        }
        if args.bool(forKey: "finishFakeSession") { finishInterruptedSession() }
        // `-startSleepSession 1`: starts real microphone listening on launch.
        if args.bool(forKey: "startSleepSession") {
            Task { try? await Task.sleep(for: .seconds(3)); await startSleepTracking() }   // after the app is active, like a real tap
        }
        // `-connectHealth 1`: shows the real Apple Health permission sheet on launch.
        if args.bool(forKey: "connectHealth") { Task { await connectHealth() } }
        // `-showSleepMode 1`: shows the Sleep mode screen (UI only; pair with -fakeSession 1).
        if args.bool(forKey: "showSleepMode") { showSleepMode = true }
        #endif
    }

    // MARK: Clock

    var today: Day { Day(now) }
    func refreshClock() { now = Date() }

    // MARK: Nights

    var nights: [Night] { data.nights.sorted { $0.wakeTime > $1.wakeTime } }
    var hasSampleNights: Bool { data.nights.contains { $0.source == .sample } }

    func night(id: UUID) -> Night? { data.nights.first { $0.id == id } }
    func night(wakeDay: Day) -> Night? { data.nights.first { $0.wakeDay == wakeDay } }
    func checkIn(on day: Day) -> RestedLevel? { data.checkIns[day.key] }

    /// Valid nights in the last `days` mornings ending at `day`.
    func validNights(endingAt day: Day, days: Int) -> [Night] {
        let from = day - (days - 1)
        return data.nights.filter {
            $0.wakeDay >= from && $0.wakeDay <= day
                && $0.durationMinutes >= data.rules.minNightMinutes && $0.durationMinutes <= data.rules.maxNightMinutes
        }
    }

    /// Validates and saves. `feeling` is the morning check-in for the (new) wake day; `nil` clears it.
    @discardableResult
    func saveNight(_ night: Night, feeling: RestedLevel?) -> NightSaveError? {
        let window = night.wakeTime.timeIntervalSince(night.bedtime) / 60
        guard window > 0, window <= 960 else { return .invalidWindow }
        if data.nights.contains(where: { $0.wakeDay == night.wakeDay && $0.id != night.id }) { return .duplicate }
        var n = night
        if let i = data.nights.firstIndex(where: { $0.id == n.id }) {
            let old = data.nights[i]
            n.edited = old.edited || old.bedtime != n.bedtime || old.wakeTime != n.wakeTime
            data.nights[i] = n
            if old.wakeDay != n.wakeDay { data.checkIns[old.wakeDay.key] = nil }
        } else {
            data.nights.append(n)
        }
        data.checkIns[n.wakeDay.key] = feeling
        if feeling != nil { data.skippedCheckIns.removeAll { $0 == n.wakeDay.key } }
        return nil
    }

    func deleteNight(id: UUID) {
        data.nights.removeAll { $0.id == id }
    }

    // MARK: Morning check-in

    func setCheckIn(_ level: RestedLevel?, on day: Day) {
        data.checkIns[day.key] = level
        data.skippedCheckIns.removeAll { $0 == day.key }
    }

    func skipCheckIn(on day: Day) {
        if !data.skippedCheckIns.contains(day.key) { data.skippedCheckIns.append(day.key) }
    }

    func hasSkippedCheckIn(on day: Day) -> Bool { data.skippedCheckIns.contains(day.key) }

    /// Average of valid nights in the 14 mornings before `day` (excludes `day`), if at least 3.
    func recentAverage(before day: Day) -> (minutes: Int, count: Int)? {
        let n = validNights(endingAt: day - 1, days: 14)
        guard n.count >= 3 else { return nil }
        return (Int((Double(n.map(\.durationMinutes).reduce(0, +)) / Double(n.count)).rounded()), n.count)
    }

    // MARK: Experiments

    var activeExperiment: Experiment? { data.experiments.first { $0.status.isRunning } }
    var pastExperiments: [Experiment] {
        data.experiments.filter { !$0.status.isRunning }.sorted { $0.startDay > $1.startDay }
    }
    func experiment(id: UUID) -> Experiment? { data.experiments.first { $0.id == id } }

    func progress(for e: Experiment) -> ExperimentProgress {
        ResultEngine.progress(e, nights: data.nights, today: today)
    }

    func result(for e: Experiment) -> ExperimentResult {
        e.result ?? ResultEngine.evaluate(e, nights: data.nights, checkIns: data.checkIns, today: today)
    }

    var isPremium: Bool { entitlements.isPremium || data.prototypePremiumOverride }
    var plans: [PlanPlaceholder] { entitlements.plans }

    /// The first complete experiment is free. "Complete" = finished (not stopped) with enough data to compare.
    var freeExperimentUsed: Bool {
        data.experiments.contains { $0.status == .completed && $0.result?.outcome != .insufficient }
    }
    var canStartExperiment: Bool { activeExperiment == nil && (isPremium || !freeExperimentUsed) }
    var needsPremiumToStart: Bool { activeExperiment == nil && !isPremium && freeExperimentUsed }

    /// Number of valid baseline nights that would be frozen if an experiment started today.
    func baselinePreview() -> Baseline {
        ResultEngine.makeBaseline(startDay: today, nights: data.nights, checkIns: data.checkIns, rules: data.rules)
    }

    @discardableResult
    func startExperiment(kind: ExperimentKind, target: Int) -> Experiment? {
        guard canStartExperiment else { return nil }
        var e = Experiment(kind: kind, target: target, startDay: today, baseline: baselinePreview(), rules: data.rules)
        e.includesSampleData = data.nights.contains { $0.source == .sample }
        data.experiments.append(e)
        Task { await applyReminders() }
        return e
    }

    private func update(_ id: UUID, _ change: (inout Experiment) -> Void) {
        guard let i = data.experiments.firstIndex(where: { $0.id == id }) else { return }
        var e = data.experiments[i]
        change(&e)
        data.experiments[i] = e
    }

    func setAdherence(_ value: Bool?, experiment id: UUID, evening: Day) {
        update(id) { $0.adherence[evening.key] = value }
    }

    func pause(_ id: UUID) {
        update(id) { e in
            guard e.status == .active else { return }
            e.status = .paused
            e.pauses.append(PauseSpan(from: today, to: nil))
        }
        Task { await applyReminders() }
    }

    func resume(_ id: UUID) {
        update(id) { e in
            guard e.status == .paused else { return }
            e.status = .active
            if let i = e.pauses.indices.last, e.pauses[i].to == nil {
                // Resuming on the same day it was paused removes the empty span.
                if e.pauses[i].from == today { e.pauses.remove(at: i) } else { e.pauses[i].to = today }
            }
        }
        Task { await applyReminders() }
    }

    /// Stop early. The partial comparison is kept (and labelled) in past experiments.
    func stop(_ id: UUID) {
        update(id) { e in
            e.status = .stopped
            e.endedDay = today
            if let i = e.pauses.indices.last, e.pauses[i].to == nil { e.pauses[i].to = today }
            e.result = ResultEngine.evaluate(e, nights: data.nights, checkIns: data.checkIns, today: today)
        }
        Task { await applyReminders() }
    }

    /// Freeze the result of a ready (or early-finishable) experiment.
    func finish(_ id: UUID) {
        update(id) { e in
            e.status = .completed
            e.endedDay = today
            if let i = e.pauses.indices.last, e.pauses[i].to == nil { e.pauses[i].to = today }
            e.result = ResultEngine.evaluate(e, nights: data.nights, checkIns: data.checkIns, today: today)
        }
        Task { await applyReminders() }
    }

    // MARK: Onboarding

    func setConcern(_ c: Concern?) { data.concern = c }

    /// Loads labelled sample nights. Requests no permission and reads nothing from Apple Health.
    func loadSamplePreview() async {
        let nights = (try? await sampleProvider.nights(from: today - 20, to: today)) ?? []
        data.dataPath = .samplePreview
        for n in nights where self.night(wakeDay: n.wakeDay) == nil { data.nights.append(n) }
    }

    func chooseManualPath() { data.dataPath = .manual }
    func chooseMicrophonePath() { data.dataPath = .microphone }

    // MARK: Apple Health

    var healthAvailable: Bool { healthProvider.isAvailable }
    var healthConnected: Bool { data.healthConnectedAt != nil }

    /// Shows the iOS Health permission sheet, then imports the last 30 nights.
    /// Returns the number of nights found in Health.
    @discardableResult
    func connectHealth() async -> Int {
        healthNotice = nil
        do {
            try await healthProvider.requestAccess()
        } catch {
            healthNotice = healthAvailable
                ? "Couldn't open the Apple Health permission screen: \(error.localizedDescription)"
                : "Apple Health isn't available on this device."
            return 0
        }
        data.healthConnectedAt = data.healthConnectedAt ?? Date()
        data.dataPath = .healthKit
        return await syncHealth()
    }

    /// Re-reads the last 30 nights from Apple Health and merges them. Safe to call often.
    @discardableResult
    func syncHealth(days: Int = 30) async -> Int {
        guard healthConnected, !isSyncingHealth else { return 0 }
        isSyncingHealth = true
        defer { isSyncingHealth = false }
        do {
            let incoming = try await healthProvider.nights(from: today - (days - 1), to: today)
            var nights = data.nights
            let summary = NightMerger.merge(incoming, into: &nights)
            if nights != data.nights { data.nights = nights }
            data.healthLastSync = Date()
            healthNotice = Self.describe(found: incoming.count, summary)
            return incoming.count
        } catch {
            healthNotice = "Couldn't read Apple Health: \(error.localizedDescription)"
            return 0
        }
    }

    private static func describe(found: Int, _ s: MergeSummary) -> String {
        guard found > 0 else {
            return "No sleep found in Apple Health for the last 30 days. If you didn't allow sleep access, you can turn it on in the Health app → your profile → Apps → Tonight."
        }
        var parts = ["Found \(Fmt.plural(found, "night")) in Apple Health"]
        if s.added > 0 { parts.append("\(s.added) added") }
        if s.updated > 0 { parts.append("\(s.updated) updated") }
        if s.kept > 0 { parts.append("\(s.kept) kept as you entered them") }
        return parts.joined(separator: " · ") + "."
    }

    func disconnectHealth() {
        data.healthConnectedAt = nil
        data.healthLastSync = nil
        healthNotice = "Apple Health won't sync any more. Nights already imported stay. To remove Tonight's access completely, use the Health app → your profile → Apps → Tonight."
    }

    // MARK: Microphone sleep tracking

    var sleepSession: SleepSession? { data.sleepSession }
    /// A recording exists but the app isn't listening (it was closed or crashed during the night).
    var hasInterruptedSession: Bool { data.sleepSession != nil && !recorder.isRecording }

    func startSleepTracking() async {
        sleepTrackingError = nil
        sleepTrackingOutcome = nil
        guard data.sleepSession == nil else { return }
        switch recorder.access {
        case .denied:
            sleepTrackingError = "Microphone access is off for Tonight. Turn it on in the iOS Settings app → Tonight → Microphone."
            return
        case .notAsked:
            guard await recorder.requestAccess() else {
                sleepTrackingError = "Tonight needs the microphone to estimate sleep from sound. You can still log nights by hand."
                return
            }
        case .allowed: break
        }
        do {
            try recorder.start()
        } catch {
            sleepTrackingError = "Couldn't start listening: \(error)"
            return
        }
        data.sleepSession = SleepSession(startedAt: Date(), lastUpdated: Date())
        showSleepMode = true
    }

    private func appendSessionMinutes(_ minutes: [Int]) {
        guard data.sleepSession != nil else { return }
        data.sleepSession?.minutes.append(contentsOf: minutes)
        data.sleepSession?.lastUpdated = Date()
    }

    /// "I'm awake": stop listening, estimate the night, and save it.
    @discardableResult
    func stopSleepTracking() -> SleepTrackingOutcome? {
        appendSessionMinutes(recorder.stop())
        guard let session = data.sleepSession else { return nil }
        showSleepMode = false
        return finish(session, endedAt: Date())
    }

    /// Saves what was recorded before the app was closed. The night ends at the last saved minute.
    @discardableResult
    func finishInterruptedSession() -> SleepTrackingOutcome? {
        guard let session = data.sleepSession, !recorder.isRecording else { return nil }
        let end = session.startedAt.addingTimeInterval(Double(session.minutes.count) * 60)
        return finish(session, endedAt: max(end, session.startedAt))
    }

    func discardSleepSession() {
        _ = recorder.stop()
        data.sleepSession = nil
        showSleepMode = false
    }

    private func finish(_ session: SleepSession, endedAt: Date) -> SleepTrackingOutcome {
        data.sleepSession = nil
        let outcome: SleepTrackingOutcome
        if let night = SoundSleepEstimator.night(startedAt: session.startedAt, endedAt: endedAt, minutes: session.minutes) {
            var nights = data.nights
            let summary = NightMerger.merge([night], into: &nights)
            data.nights = nights
            if summary.kept > 0, let existing = self.night(wakeDay: night.wakeDay) {
                outcome = .keptExisting(existing)
            } else {
                outcome = .saved(self.night(wakeDay: night.wakeDay) ?? night)
            }
        } else {
            outcome = .noSleepDetected(recordedMinutes: session.minutes.count)
        }
        sleepTrackingOutcome = outcome
        return outcome
    }

    func completeOnboarding() { data.onboardingComplete = true }

    // MARK: Reminders

    func setReminder(enabled: Bool, minutes: Int) async {
        reminderNotice = nil
        if enabled {
            if await reminders.requestAuthorization() == .denied {
                data.reminder = ReminderSettings(enabled: false, minutes: minutes)
                reminderNotice = "Notifications are turned off for Tonight. You can allow them in the iOS Settings app."
                return
            }
        }
        data.reminder = ReminderSettings(enabled: enabled, minutes: minutes)
        await applyReminders()
    }

    /// Reminders are silenced while an experiment is paused.
    func applyReminders() async {
        if data.reminder.enabled && activeExperiment?.status != .paused {
            await reminders.schedule(minutes: data.reminder.minutes)
        } else {
            await reminders.cancel()
        }
    }

    // MARK: Data management

    func loadScenario(_ s: SampleScenario) {
        let built = SampleData.build(s, rules: data.rules, today: today)
        data.nights = built.nights
        data.checkIns = built.checkIns
        data.skippedCheckIns = []
        _ = recorder.stop()
        data.sleepSession = nil
        sleepTrackingOutcome = nil
        data.experiments = built.experiments
        data.dataPath = .samplePreview
        data.onboardingComplete = true
        experimentsPath = []
        Task { await applyReminders() }
    }

    /// Removes sample nights, and any experiments/results built on them.
    func deleteSampleData() {
        let sampleDays = Set(data.nights.filter { $0.source == .sample }.map { $0.wakeDay.key })
        data.nights.removeAll { $0.source == .sample }
        for k in sampleDays { data.checkIns[k] = nil }
        data.experiments.removeAll { $0.includesSampleData }
        experimentsPath = []
        Task { await applyReminders() }
    }

    func deleteAllData() {
        _ = recorder.stop()
        persistence.erase()
        let rules = data.rules
        data = AppData()
        data.rules = rules
        healthNotice = nil
        sleepTrackingOutcome = nil
        showSleepMode = false
        experimentsPath = []
        selectedTab = .tonight
        Task { await applyReminders() }
    }

    func replayOnboarding() { data.onboardingComplete = false }

    func resetRules() { data.rules = .standard }
}
