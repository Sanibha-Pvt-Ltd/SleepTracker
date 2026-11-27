import Foundation
import Observation

enum AppTab: Hashable { case tonight, experiments, journal, insights }

enum ExperimentRoute: Hashable {
    case detail(ExperimentKind)
    case result(UUID)
    case past
}

enum NightSaveError: Error, Equatable {
    case invalidWindow
    case asleepExceedsWindow
    case duplicate(existing: UUID)
    var message: String {
        switch self {
        case .invalidWindow: "Wake time must be after bedtime, and time in bed can't be more than 16 hours."
        case .asleepExceedsWindow: "Time asleep plus time awake can't be longer than time in bed."
        case .duplicate: "That morning already has a record. Open it to correct it, so the night isn't counted twice."
        }
    }
}

/// One journal entry as typed by the user. Clock times are minutes after midnight.
struct JournalEntry: Equatable {
    var nightID: UUID?
    var wakeDay: Day
    var bedMinutes: Int
    var wakeMinutes: Int
    var asleepMinutes: Int?
    var awakeMinutes: Int?
    var feeling: RestedLevel?
    var adherence: Adherence?
    var note: String

    /// Resolved window (handles nights across midnight).
    var window: (bedtime: Date, wakeTime: Date) {
        NightWindow.resolve(wakeDay: wakeDay, bedMinutes: bedMinutes, wakeMinutes: wakeMinutes)
    }
    var windowMinutes: Int { Int(window.wakeTime.timeIntervalSince(window.bedtime) / 60) }
}

enum LoadState<Value: Equatable>: Equatable {
    case idle, loading, loaded(Value), failed(String)
}

/// What happened when a microphone recording was finished.
enum SleepTrackingOutcome: Equatable {
    case saved(Night)
    /// A night that ranks higher (entered or corrected by you, or Apple Health with time asleep) already exists.
    case keptExisting(Night)
    /// The recording was too short or too noisy to estimate any sleep. Nothing was saved.
    case noSleepDetected(recordedMinutes: Int)
}

/// Product-measurement counts (Settings → Product measurement). Engagement only, never evidence of better sleep.
struct ProductMetrics {
    var completedExperiments: Int
    var counts: [(AnalyticsEvent, Int)]
}

@MainActor
@Observable
final class AppStore {
    var data: AppData { didSet { storageIssue = persistence.save(data) } }
    /// Shown as a banner on every tab when saving or loading fails.
    var storageIssue: String?
    var now = Date()
    var selectedTab: AppTab = .tonight
    var experimentsPath: [ExperimentRoute] = []
    var showProfile = false
    var showPaywall = false
    var reminderNotice: String?

    /// Apple Health: last connect/sync message and loading flag.
    var healthNotice: String?
    var healthError: String?
    var isSyncingHealth = false

    /// Purchases.
    var offers: LoadState<[PlanOffer]> = .idle
    var entitlement: Entitlement?
    var purchasingID: String?
    var purchaseMessage: String?
    var purchaseError: String?
    var isRestoring = false

    /// Microphone sleep tracking.
    var sleepTrackingOutcome: SleepTrackingOutcome?
    var sleepTrackingError: String?
    var showSleepMode = false
    let recorder: SleepRecorder

    @ObservationIgnored private let persistence: PersistenceStoring
    @ObservationIgnored private let reminders: ReminderScheduling
    @ObservationIgnored private let healthProvider: SleepDataProviding & HealthAvailability
    @ObservationIgnored private let purchases: PurchaseProviding
    @ObservationIgnored let analytics: AnalyticsTracking
    @ObservationIgnored private var transactionTask: Task<Void, Never>?

    init(persistence: PersistenceStoring = JSONFilePersistence(),
         reminders: ReminderScheduling = LocalNotificationScheduler(),
         healthProvider: SleepDataProviding & HealthAvailability = HealthKitSleepProvider(),
         purchases: PurchaseProviding = StoreKitPurchases(),
         analytics: AnalyticsTracking = LocalAnalytics(),
         recorder: SleepRecorder = SleepRecorder()) {
        self.persistence = persistence
        self.reminders = reminders
        self.healthProvider = healthProvider
        self.purchases = purchases
        self.analytics = analytics
        self.recorder = recorder
        self.data = persistence.load()
        self.storageIssue = persistence.loadIssue
        recorder.onMinutes = { [weak self] minutes in self?.appendSessionMinutes(minutes) }
        transactionTask = purchases.observeTransactions { [weak self] in await self?.refreshEntitlement() }
        #if DEBUG
        applyDebugLaunchArguments()
        #endif
    }

    // MARK: Clock

    var today: Day { Day(now) }
    func refreshClock() { now = Date() }

    // MARK: Nights

    /// Newest first.
    var nights: [Night] { data.nights.sorted { $0.wakeTime > $1.wakeTime } }
    var isDemo: Bool { data.demoScenario != nil || data.nights.contains { $0.source == .sample } }

    func night(id: UUID) -> Night? { data.nights.first { $0.id == id } }
    func night(wakeDay: Day) -> Night? { data.nights.first { $0.wakeDay == wakeDay } }
    func checkIn(on day: Day) -> RestedLevel? { data.checkIns[day.key] }
    func isUsable(_ n: Night) -> Bool { ResultEngine.isUsable(n, rules: data.rules) }

    /// Usable nights in the last `days` mornings ending at `day`.
    func usableNights(endingAt day: Day, days: Int) -> [Night] {
        let from = day - (days - 1)
        return data.nights.filter { $0.wakeDay >= from && $0.wakeDay <= day && isUsable($0) }
    }

    /// Average of usable nights in the 14 mornings before `day` (excludes `day`), if at least 3.
    func recentAverage(before day: Day) -> TracedAverage? {
        Insights.average(nights: data.nights, from: day - 14, to: day - 1, rules: data.rules, minimum: 3)
    }

    /// Prefills the journal form for an existing night, or a new one for `wakeDay`.
    func journalEntry(for wakeDay: Day) -> JournalEntry {
        if let n = night(wakeDay: wakeDay) { return journalEntry(editing: n) }
        let evening = wakeDay - 1
        return JournalEntry(nightID: nil, wakeDay: wakeDay, bedMinutes: 23 * 60, wakeMinutes: 7 * 60,
                            asleepMinutes: nil, awakeMinutes: nil, feeling: checkIn(on: wakeDay),
                            adherence: experimentCovering(evening: evening).flatMap { $0.adherence[evening.key] }, note: "")
    }

    func journalEntry(editing n: Night) -> JournalEntry {
        let evening = n.wakeDay - 1
        return JournalEntry(nightID: n.id, wakeDay: n.wakeDay, bedMinutes: NightWindow.clockMinutes(n.bedtime),
                            wakeMinutes: NightWindow.clockMinutes(n.wakeTime), asleepMinutes: n.asleepMinutes,
                            awakeMinutes: n.awakeMinutes, feeling: checkIn(on: n.wakeDay),
                            adherence: experimentCovering(evening: evening).flatMap { $0.adherence[evening.key] },
                            note: n.note ?? "")
    }

    /// Saves a journal entry. New entries become manual nights. Edits to an imported or demo night become a
    /// correction: the source's original values are kept in `imported` and the night is labelled "Corrected".
    @discardableResult
    func saveJournalEntry(_ entry: JournalEntry) -> NightSaveError? {
        let w = entry.window
        let window = entry.windowMinutes
        guard window > 0, window <= 960 else { return .invalidWindow }
        if (entry.asleepMinutes ?? 0) + (entry.awakeMinutes ?? 0) > window { return .asleepExceedsWindow }
        let wakeDay = Day(w.wakeTime)
        if let other = data.nights.first(where: { $0.wakeDay == wakeDay && $0.id != entry.nightID }) {
            return .duplicate(existing: other.id)
        }
        let note = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = entry.nightID, let i = data.nights.firstIndex(where: { $0.id == id }) {
            let old = data.nights[i]
            var n = old
            n.bedtime = w.bedtime
            n.wakeTime = w.wakeTime
            n.asleepMinutes = entry.asleepMinutes
            n.awakeMinutes = entry.awakeMinutes
            n.note = note.isEmpty ? nil : String(note.prefix(280))
            let measurementsChanged = n.currentValues != old.currentValues
            if measurementsChanged && old.source != .manual && old.imported == nil {
                n.imported = old.currentValues
                // Source-only details no longer match the corrected window.
                n.awakenings = nil
                n.stages = nil
            }
            data.nights[i] = n
            if old.wakeDay != n.wakeDay { data.checkIns[old.wakeDay.key] = nil }
        } else {
            var n = Night(bedtime: w.bedtime, wakeTime: w.wakeTime, source: .manual)
            n.asleepMinutes = entry.asleepMinutes
            n.awakeMinutes = entry.awakeMinutes
            n.note = note.isEmpty ? nil : String(note.prefix(280))
            data.nights.append(n)
        }
        setCheckIn(entry.feeling, on: wakeDay)
        let evening = wakeDay - 1
        if let e = experimentCovering(evening: evening) {
            setAdherence(entry.adherence, experiment: e.id, evening: evening)
        }
        return nil
    }

    /// Undo a correction: restores the values the source originally supplied.
    func revertCorrection(id: UUID) {
        guard let i = data.nights.firstIndex(where: { $0.id == id }), let orig = data.nights[i].imported else { return }
        var n = data.nights[i]
        n.bedtime = orig.bedtime
        n.wakeTime = orig.wakeTime
        n.asleepMinutes = orig.asleepMinutes
        n.awakeMinutes = orig.awakeMinutes
        n.awakenings = orig.awakenings
        n.stages = orig.stages
        n.imported = nil
        data.nights[i] = n
    }

    func deleteNight(id: UUID) {
        data.nights.removeAll { $0.id == id }
    }

    // MARK: Night roles

    /// Where a night sits relative to the active (or latest) experiment: kept separate so baseline nights are
    /// never confused with experiment nights.
    enum NightRole: Equatable {
        case baseline(title: String)
        case experiment(title: String, number: Int)
    }

    func role(of n: Night) -> NightRole? {
        for e in data.experiments.sorted(by: { $0.startDay > $1.startDay }) {
            if n.wakeDay >= e.baseline.fromDay && n.wakeDay <= e.baseline.toDay {
                return .baseline(title: e.planTitle)
            }
            let p = progress(for: e)
            if let i = p.evenings.firstIndex(of: n.wakeDay - 1) {
                return .experiment(title: e.planTitle, number: i + 1)
            }
        }
        return nil
    }

    // MARK: Morning check-in

    func setCheckIn(_ level: RestedLevel?, on day: Day) {
        let had = data.checkIns[day.key] != nil
        data.checkIns[day.key] = level
        data.skippedCheckIns.removeAll { $0 == day.key }
        if level != nil && !had { analytics.track(.morningCheckInCompleted, nil) }
    }

    func skipCheckIn(on day: Day) {
        if !data.skippedCheckIns.contains(day.key) { data.skippedCheckIns.append(day.key) }
    }

    func hasSkippedCheckIn(on day: Day) -> Bool { data.skippedCheckIns.contains(day.key) }

    // MARK: Experiments

    var activeExperiment: Experiment? { data.experiments.first { $0.status.isRunning } }
    var pastExperiments: [Experiment] {
        data.experiments.filter { !$0.status.isRunning }.sorted { $0.startDay > $1.startDay }
    }
    func experiment(id: UUID) -> Experiment? { data.experiments.first { $0.id == id } }

    /// The experiment (running or past) whose plan includes `evening`, if any.
    func experimentCovering(evening: Day) -> Experiment? {
        data.experiments.first { e in
            let p = ResultEngine.progress(e, nights: data.nights, today: max(today, evening + 1))
            return p.evenings.contains(evening)
        }
    }

    func progress(for e: Experiment) -> ExperimentProgress {
        ResultEngine.progress(e, nights: data.nights, today: today)
    }

    /// Frozen result for finished experiments; live computation for running ones.
    func result(for e: Experiment) -> ExperimentResult {
        e.result ?? ResultEngine.evaluate(e, nights: data.nights, checkIns: data.checkIns, today: today)
    }

    /// Journal notes written during the experiment's evenings (shown on the result).
    func notes(for e: Experiment) -> [(day: Day, text: String)] {
        let r = result(for: e)
        return data.nights
            .filter { $0.wakeDay >= r.fromDay + 1 && $0.wakeDay <= r.toDay + 1 && $0.note != nil }
            .sorted { $0.wakeDay < $1.wakeDay }
            .map { ($0.wakeDay, $0.note ?? "") }
    }

    var recommendations: RecommendationSet {
        Recommender.recommend(concern: data.concern, nights: data.nights, experiments: data.experiments,
                              rules: data.rules, today: today)
    }

    var isPremium: Bool { entitlement != nil }

    /// Complete = finished (not stopped) with enough data to compare.
    var completedExperimentCount: Int {
        data.experiments.filter { $0.status == .completed && $0.result?.outcome != .insufficient }.count
    }
    var freeExperimentUsed: Bool { completedExperimentCount >= PricingConfig.freeExperimentAllowance }
    var canStartExperiment: Bool { activeExperiment == nil && (isPremium || !freeExperimentUsed) }
    var needsPremiumToStart: Bool { activeExperiment == nil && !isPremium && freeExperimentUsed }

    /// The baseline that would be frozen if an experiment started today.
    func baselinePreview() -> Baseline {
        ResultEngine.makeBaseline(startDay: today, nights: data.nights, checkIns: data.checkIns, rules: data.rules)
    }
    var hasEnoughBaseline: Bool { baselinePreview().nightCount >= data.rules.minBaselineNights }

    func selectExperiment(_ kind: ExperimentKind) {
        analytics.track(.experimentSelected, .experiment(kind))
    }

    @discardableResult
    func startExperiment(kind: ExperimentKind, target: Int, reasons: [String] = []) -> Experiment? {
        guard canStartExperiment else { return nil }
        let hadPrevious = !data.experiments.isEmpty
        var e = Experiment(kind: kind, target: target, startDay: today, baseline: baselinePreview(), rules: data.rules)
        e.recommendationReasons = reasons
        e.includesSampleData = data.nights.contains { $0.source == .sample }
        data.experiments.append(e)
        data.baselineCollection = nil
        analytics.track(.experimentActivated, .experiment(kind))
        if hadPrevious { analytics.track(.secondExperimentActivated, .experiment(kind)) }
        Task { await applyReminders() }
        return e
    }

    private func update(_ id: UUID, _ change: (inout Experiment) -> Void) {
        guard let i = data.experiments.firstIndex(where: { $0.id == id }) else { return }
        var e = data.experiments[i]
        change(&e)
        data.experiments[i] = e
    }

    func setAdherence(_ value: Adherence?, experiment id: UUID, evening: Day) {
        let had = experiment(id: id)?.adherence[evening.key] != nil
        update(id) { $0.adherence[evening.key] = value }
        if value != nil && !had { analytics.track(.habitCheckInCompleted, nil) }
    }

    /// Changing the target mid-experiment is allowed and recorded, so the result can mention it.
    func changeTarget(_ id: UUID, to target: Int) {
        update(id) { e in
            guard e.target != target else { return }
            e.targetChanges.append(TargetChange(day: today, from: e.target, to: target))
            e.target = target
        }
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

    /// Freezes the result and records what the user decided to do next.
    func decide(_ id: UUID, _ decision: ExperimentDecision) {
        update(id) { e in
            if e.status.isRunning {
                e.status = .completed
                e.endedDay = today
                if let i = e.pauses.indices.last, e.pauses[i].to == nil { e.pauses[i].to = today }
                e.result = ResultEngine.evaluate(e, nights: data.nights, checkIns: data.checkIns, today: today)
            }
            e.decision = decision
        }
        analytics.track(.experimentCompleted, experiment(id: id).map { .experiment($0.kind) })
        Task { await applyReminders() }
    }

    /// "Observe for longer": adds seven more planned nights. The frozen baseline is unchanged.
    func observeLonger(_ id: UUID) {
        update(id) { e in
            e.extraNights += e.rules.targetValidNights
            e.status = .active
            // Days between finishing and extending weren't observed under the plan, so they don't count.
            if let end = e.endedDay, end < today { e.pauses.append(PauseSpan(from: end, to: today)) }
            e.endedDay = nil
            e.result = nil
            e.decision = nil
            if let i = e.pauses.indices.last, e.pauses[i].to == nil { e.pauses[i].to = today }
        }
        Task { await applyReminders() }
    }

    func markResultViewed(_ id: UUID) {
        analytics.track(.resultViewed, experiment(id: id).map { .experiment($0.kind) })
    }

    // MARK: Baseline collection

    func startBaselineCollection(kind: ExperimentKind, target: Int, reasons: [String]) {
        data.baselineCollection = BaselineCollection(startedOn: today, plannedKind: kind, plannedTarget: target, reasons: reasons)
    }

    /// Usable nights in the baseline window right now, and how many are needed.
    var baselineCollectionProgress: (have: Int, need: Int) {
        (baselinePreview().nightCount, data.rules.minBaselineNights)
    }

    @discardableResult
    func startPlannedExperiment() -> Experiment? {
        guard let c = data.baselineCollection, hasEnoughBaseline else { return nil }
        return startExperiment(kind: c.plannedKind, target: c.plannedTarget, reasons: c.reasons)
    }

    func updatePlannedExperiment(kind: ExperimentKind, target: Int) {
        data.baselineCollection?.plannedKind = kind
        data.baselineCollection?.plannedTarget = target
    }

    func cancelBaselineCollection() { data.baselineCollection = nil }

    // MARK: Saved observations

    func observationText(for e: Experiment) -> String {
        let r = result(for: e)
        return "\(e.planTitle): \(ResultEngine.headline(r)) \(ResultEngine.restfulnessLine(r, baseline: e.baseline))"
    }

    func saveObservation(for id: UUID, text: String? = nil) {
        guard let e = experiment(id: id), !isObservationSaved(experimentID: id) else { return }
        let r = result(for: e)
        data.observations.insert(SavedObservation(
            savedAt: Date(), text: text ?? observationText(for: e), experimentID: e.id, experimentTitle: e.planTitle,
            baselineFrom: e.baseline.fromDay, baselineTo: e.baseline.toDay, experimentFrom: r.fromDay, experimentTo: r.toDay,
            baselineNights: e.baseline.nightCount, experimentNights: r.validNights, sources: r.sources,
            categoryRaw: r.category.rawValue), at: 0)
    }

    func isObservationSaved(experimentID: UUID) -> Bool {
        data.observations.contains { $0.experimentID == experimentID }
    }

    func deleteObservation(id: UUID) {
        data.observations.removeAll { $0.id == id }
    }

    // MARK: Insights

    var trends: SleepTrends {
        Insights.trends(nights: data.nights, checkIns: data.checkIns, rules: data.rules, today: today)
    }

    var persistentDifficulty: PersistentDifficulty? {
        Insights.persistentDifficulty(nights: data.nights, checkIns: data.checkIns, rules: data.rules, today: today)
    }

    // MARK: Onboarding

    func setConcern(_ c: Concern?) { data.concern = c }

    func chooseManualPath() {
        data.dataPath = .manual
        analytics.track(.dataSourceSelected, .source(.manual))
    }

    /// Called when the onboarding baseline step is shown.
    func recordBaselineAvailability() {
        analytics.track(hasEnoughBaseline ? .baselineAvailable : .baselineInsufficient, nil)
    }

    func completeOnboarding() {
        data.onboardingComplete = true
        analytics.track(.onboardingCompleted, .source(data.dataPath))
    }

    func replayOnboarding() { data.onboardingComplete = false }

    // MARK: Apple Health

    var healthAvailable: Bool { healthProvider.isAvailable }
    var healthConnected: Bool { data.healthConnectedAt != nil }

    /// Shows the iOS Health permission sheet, then imports the last 30 nights. Returns nights found.
    /// Only a successful read marks Health as connected; nothing is shown as connected otherwise.
    @discardableResult
    func connectHealth() async -> Int {
        healthNotice = nil
        healthError = nil
        guard healthAvailable else {
            healthError = "Apple Health isn't available on this device. You can log nights in the Journal instead."
            return 0
        }
        isSyncingHealth = true
        do {
            try await healthProvider.requestAccess()
        } catch {
            isSyncingHealth = false
            healthError = "Couldn't open the Apple Health permission screen: \(error.localizedDescription)"
            return 0
        }
        isSyncingHealth = false
        data.healthConnectedAt = data.healthConnectedAt ?? Date()
        data.dataPath = .healthKit
        analytics.track(.dataSourceSelected, .source(.healthKit))
        return await syncHealth()
    }

    /// Re-reads the last 30 nights from Apple Health and merges them. Safe to call often.
    @discardableResult
    func syncHealth(days: Int = 30) async -> Int {
        guard healthConnected, !isSyncingHealth else { return 0 }
        isSyncingHealth = true
        healthError = nil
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
            healthError = "Couldn't read Apple Health: \(error.localizedDescription)"
            return 0
        }
    }

    private static func describe(found: Int, _ s: MergeSummary) -> String {
        guard found > 0 else {
            return "No sleep found in Apple Health for the last 30 days. If you didn't allow sleep access, turn it on in the Health app → your profile → Apps → Tonight."
        }
        var parts = ["Found \(Fmt.plural(found, "night")) in Apple Health"]
        if s.added > 0 { parts.append("\(s.added) added") }
        if s.updated > 0 { parts.append("\(s.updated) updated") }
        if s.kept > 0 { parts.append("\(s.kept) kept as you entered or corrected them") }
        return parts.joined(separator: " · ") + "."
    }

    func disconnectHealth() {
        data.healthConnectedAt = nil
        data.healthLastSync = nil
        healthError = nil
        healthNotice = "Apple Health won't sync any more. Nights already imported stay. To remove access completely, use the Health app → your profile → Apps → Tonight."
    }

    // MARK: Microphone sleep tracking

    var sleepSession: SleepSession? { data.sleepSession }
    /// A recording exists but the app isn't listening (it was closed or crashed during the night).
    var hasInterruptedSession: Bool { data.sleepSession != nil && !recorder.isRecording }

    func chooseMicrophonePath() {
        data.dataPath = .microphone
        analytics.track(.dataSourceSelected, .source(.microphone))
    }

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
                sleepTrackingError = "Tonight needs the microphone to estimate sleep from sound. You can still log nights in the Journal."
                return
            }
        case .allowed: break
        }
        do {
            try recorder.start()
        } catch {
            sleepTrackingError = "Couldn't start listening: \(error.localizedDescription)"
            return
        }
        data.sleepSession = SleepSession(startedAt: Date(), lastUpdated: Date())
        showSleepMode = true
    }

    private func appendSessionMinutes(_ minutes: [Int]) {
        guard data.sleepSession != nil, !minutes.isEmpty else { return }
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

    // MARK: Reminders

    func setReminder(enabled: Bool, minutes: Int) async {
        reminderNotice = nil
        if enabled, await reminders.requestAuthorization() == .denied {
            data.reminder.enabled = false
            data.reminder.minutes = minutes
            reminderNotice = "Notifications are turned off for Tonight. You can allow them in the iOS Settings app."
            return
        }
        data.reminder.enabled = enabled
        data.reminder.minutes = minutes
        if enabled { data.reminder.paused = false }
        await applyReminders()
    }

    func setRemindersPaused(_ paused: Bool) async {
        data.reminder.paused = paused
        await applyReminders()
    }

    /// Reminders are silenced while paused, or while the experiment is paused.
    func applyReminders() async {
        let r = data.reminder
        if r.enabled && !r.paused && activeExperiment?.status != .paused {
            await reminders.schedule(minutes: r.minutes)
        } else {
            await reminders.cancel()
        }
    }

    // MARK: Purchases

    /// Root-level paywall sheet. Inside another sheet (Profile), present `PaywallView` locally instead.
    func presentPaywall() { showPaywall = true }

    /// Called by `PaywallView` when it appears.
    func paywallShown() { analytics.track(.paywallViewed, nil) }

    func loadOffers() async {
        if case .loading = offers { return }
        offers = .loading
        do {
            let loaded = try await purchases.loadOffers()
            offers = loaded.isEmpty
                ? .failed("No plans were returned. Purchases need products set up in App Store Connect, or the app run from Xcode with its StoreKit test configuration. Nothing has been charged.")
                : .loaded(loaded)
        } catch {
            offers = .failed("Plans couldn't be loaded (\(error.localizedDescription)). Check your connection, then try again. Nothing has been charged.")
        }
        await refreshEntitlement()
    }

    func purchase(_ offer: PlanOffer) async {
        purchaseMessage = nil
        purchaseError = nil
        purchasingID = offer.id
        defer { purchasingID = nil }
        do {
            switch try await purchases.purchase(productID: offer.id) {
            case .purchased:
                await refreshEntitlement()
                if isPremium {
                    purchaseMessage = "Premium is active."
                    analytics.track(.subscriptionPurchased, .product(offer.kind))
                }
            case .pending:
                purchaseMessage = "Your purchase is waiting for approval. Premium unlocks once it's approved."
            case .cancelled:
                break
            }
        } catch {
            purchaseError = error.localizedDescription
        }
    }

    func restorePurchases() async {
        purchaseMessage = nil
        purchaseError = nil
        isRestoring = true
        defer { isRestoring = false }
        do {
            try await purchases.restore()
            await refreshEntitlement()
            purchaseMessage = isPremium ? "Purchases restored. Premium is active." : "No previous Premium purchase was found for this Apple Account."
        } catch {
            purchaseError = "Couldn't restore purchases: \(error.localizedDescription)"
        }
    }

    func refreshEntitlement() async {
        entitlement = await purchases.currentEntitlement()
    }

    // MARK: Product measurement

    var metrics: ProductMetrics {
        let recs = analytics.records()
        let counts = AnalyticsEvent.allCases.map { ev in (ev, recs.filter { $0.event == ev }.count) }
        return ProductMetrics(completedExperiments: completedExperimentCount, counts: counts)
    }

    // MARK: Data management

    func loadScenario(_ s: DemoScenario) {
        let built = SampleData.build(s, rules: data.rules, today: today)
        var d = AppData()
        d.rules = data.rules
        d.reminder = data.reminder
        d.nights = built.nights
        d.checkIns = built.checkIns
        d.experiments = built.experiments
        d.observations = built.observations
        d.concern = built.concern
        d.dataPath = .demo
        d.demoScenario = s.title
        d.onboardingComplete = s != .newUser
        _ = recorder.stop()
        sleepTrackingOutcome = nil
        showSleepMode = false
        data = d
        experimentsPath = []
        selectedTab = .tonight
        Task { await applyReminders() }
    }

    /// Removes demo nights and anything built on them.
    func deleteDemoData() {
        let demoDays = Set(data.nights.filter { $0.source == .sample }.map { $0.wakeDay.key })
        let demoExperiments = Set(data.experiments.filter(\.includesSampleData).map(\.id))
        data.nights.removeAll { $0.source == .sample }
        for k in demoDays { data.checkIns[k] = nil }
        data.experiments.removeAll { $0.includesSampleData }
        data.observations.removeAll { $0.experimentID.map(demoExperiments.contains) ?? false }
        data.demoScenario = nil
        if data.dataPath == .demo { data.dataPath = .manual }
        experimentsPath = []
        Task { await applyReminders() }
    }

    /// Writes a readable JSON copy of everything stored, for the share sheet.
    func exportData() throws -> URL {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tonight-export-\(today.key).json")
        try e.encode(data).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    func deleteAllData() {
        _ = recorder.stop()
        sleepTrackingOutcome = nil
        showSleepMode = false
        persistence.erase()
        analytics.erase()
        let rules = data.rules
        data = AppData()
        data.rules = rules
        healthNotice = nil
        healthError = nil
        experimentsPath = []
        selectedTab = .tonight
        showProfile = false
        Task { await applyReminders() }
    }

    func resetRules() { data.rules = .standard }

    // MARK: Debug

    #if DEBUG
    /// Dev aid, compiled out of release builds. Examples:
    /// `-scenario inProgress -tab insights`, `-route result`, `-showProfile 1`, `-showPaywall 1`, `-journalNew 1`.
    private func applyDebugLaunchArguments() {
        let args = UserDefaults.standard
        if let name = args.string(forKey: "scenario"), let s = DemoScenario(rawValue: name) { loadScenario(s) }
        if args.bool(forKey: "freshStart") { data = AppData() }
        if let level = args.string(forKey: "checkIn").flatMap(RestedLevel.init(rawValue:)) {
            data.checkIns[today.key] = level
        }
        switch args.string(forKey: "tab") {
        case "experiments": selectedTab = .experiments
        case "journal": selectedTab = .journal
        case "insights": selectedTab = .insights
        default: break
        }
        if let route = args.string(forKey: "route") {
            let e = activeExperiment ?? pastExperiments.first
            switch route {
            case "result": if let e { experimentsPath = [.result(e.id)] }
            case "detail": experimentsPath = [.detail(ExperimentKind(rawValue: args.string(forKey: "kind") ?? "") ?? .caffeine)]
            case "past": experimentsPath = [.past]
            default: break
            }
            if !experimentsPath.isEmpty { selectedTab = .experiments }
        }
        if args.bool(forKey: "showProfile") { showProfile = true }
        if args.bool(forKey: "showPaywall") { showPaywall = true }
        if args.bool(forKey: "connectHealth") { Task { await connectHealth() } }
        // `-fakeSession 1`: a synthetic 7.5 h recording the app "was closed during" (numbers only, no audio).
        if args.bool(forKey: "fakeSession") {
            let minutes = (0..<450).map { m -> Int in
                if m < 25 || m >= 440 { return 5 }            // settling in / getting up
                if (210..<218).contains(m) { return 4 }       // a stretch awake
                return Int(SampleData.unit(m, 9) * 2.4)       // occasional quiet rustles (0–2)
            }
            data.sleepSession = SleepSession(startedAt: Date().addingTimeInterval(-450 * 60), minutes: minutes, lastUpdated: Date())
        }
        if args.bool(forKey: "finishFakeSession") { finishInterruptedSession() }
        if args.bool(forKey: "showSleepMode") { showSleepMode = true }
        // `-startSleepSession 1`: starts real microphone listening shortly after launch.
        if args.bool(forKey: "startSleepSession") {
            Task { try? await Task.sleep(for: .seconds(3)); await startSleepTracking() }
        }
    }
    #endif
}
