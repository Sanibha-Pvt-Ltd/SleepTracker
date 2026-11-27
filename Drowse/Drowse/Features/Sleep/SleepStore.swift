import Foundation
import Observation

/// Sleep history + crash-recovery checkpoint, stored as JSON under Application Support/Drowse/Sleep.
@Observable
final class SleepStore {
    static let shared = SleepStore()

    /// Newest night first.
    private(set) var nights: [SleepNight] = []

    @ObservationIgnored private var persistenceEnabled = true

    private init() { load() }

    // MARK: Paths

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Drowse/Sleep", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var nightsURL: URL { directory.appendingPathComponent("nights.json") }
    private static var checkpointURL: URL { directory.appendingPathComponent("active-session.json") }

    static func clipsDirectory(for nightID: UUID) -> URL {
        directory.appendingPathComponent("Clips", isDirectory: true).appendingPathComponent(nightID.uuidString, isDirectory: true)
    }

    func clipURL(night: SleepNight, clip: SleepClip) -> URL {
        Self.clipsDirectory(for: night.id).appendingPathComponent(clip.file)
    }

    // MARK: Nights

    var latest: SleepNight? { nights.first }

    func night(_ id: UUID) -> SleepNight? { nights.first { $0.id == id } }

    func add(_ night: SleepNight) {
        nights.removeAll { $0.id == night.id }
        nights.append(night)
        nights.sort { $0.end > $1.end }
        persist()
    }

    func delete(_ id: UUID) {
        guard let night = night(id) else { return }
        nights.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: Self.clipsDirectory(for: id))
        SleepReanalysisStore.shared.delete(night: id)
        persist()
        if night.savedToHealth { Task { await SleepHealth.delete(nightID: id) } }
    }

    func deleteClip(_ clipID: UUID, in nightID: UUID) {
        guard let i = nights.firstIndex(where: { $0.id == nightID }),
              let c = nights[i].clips.firstIndex(where: { $0.id == clipID }) else { return }
        try? FileManager.default.removeItem(at: clipURL(night: nights[i], clip: nights[i].clips[c]))
        nights[i].clips.remove(at: c)
        persist()
    }

    func markSavedToHealth(_ id: UUID, _ saved: Bool = true) {
        guard let i = nights.firstIndex(where: { $0.id == id }) else { return }
        nights[i].savedToHealth = saved
        persist()
    }

    /// Stores provider output for a saved night and rebuilds its summary from the timeline.
    func updateStaging(_ id: UUID, _ record: SleepStagingRecord) {
        guard let i = nights.firstIndex(where: { $0.id == id }) else { return }
        let wasSaved = nights[i].savedToHealth
        nights[i] = SleepAnalyzer.updating(nights[i], with: record)
        nights[i].savedToHealth = wasSaved
        persist()
    }

    /// Nights whose wake-up day falls in the last `days` days (oldest first), for the weekly trend.
    func recentNights(days: Int) -> [SleepNight] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -(days - 1), to: Calendar.current.startOfDay(for: Date())) ?? .distantPast
        return nights.filter { $0.wakeDay >= cutoff }.sorted { $0.end < $1.end }
    }

    // MARK: Checkpoint

    /// Writes the active session's checkpoint. Returns the bytes written, or the error (logged by the session).
    @discardableResult
    func writeCheckpoint(_ checkpoint: SleepCheckpoint) -> Result<Int, Error> {
        guard persistenceEnabled else { return .success(0) }
        do {
            let data = try JSONEncoder().encode(checkpoint)
            try data.write(to: Self.checkpointURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return .success(data.count)
        } catch {
            return .failure(error)
        }
    }

    func loadCheckpoint() -> SleepCheckpoint? {
        guard let data = try? Data(contentsOf: Self.checkpointURL) else { return nil }
        return try? JSONDecoder().decode(SleepCheckpoint.self, from: data)
    }

    func clearCheckpoint() { try? FileManager.default.removeItem(at: Self.checkpointURL) }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: Self.nightsURL),
              let decoded = try? JSONDecoder().decode([SleepNight].self, from: data) else { return }
        // Saved nights are kept exactly as recorded. Nights from before inference providers (no `staging`) keep
        // their rule-based estimate and are labelled "Legacy rule-based estimate"; they are never re-analysed.
        nights = decoded.sorted { $0.end > $1.end }
    }

    private func persist() {
        guard persistenceEnabled, let data = try? JSONEncoder().encode(nights) else { return }
        try? data.write(to: Self.nightsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    #if DEBUG
    /// Replaces the in-memory history with synthetic nights and stops writing to disk so real data is never touched.
    func debugReplace(with fake: [SleepNight]) {
        persistenceEnabled = false
        nights = fake.sorted { $0.end > $1.end }
    }
    #endif
}

// MARK: - Settings

@Observable
final class SleepSettings {
    static let shared = SleepSettings()

    /// Minutes after midnight.
    var bedtimeMinutes: Int { didSet { defaults.set(bedtimeMinutes, forKey: Keys.bedtime) } }
    var reminderEnabled: Bool { didSet { defaults.set(reminderEnabled, forKey: Keys.reminder) } }
    /// How long before bedtime the reminder fires.
    var reminderLeadMinutes: Int { didSet { defaults.set(reminderLeadMinutes, forKey: Keys.lead) } }
    var saveSnoreClips: Bool { didSet { defaults.set(saveSnoreClips, forKey: Keys.clips) } }
    var saveToHealth: Bool { didSet { defaults.set(saveToHealth, forKey: Keys.health) } }
    /// Start tracking and Sleep mode automatically at bedtime (see `SleepAutoStart` for the iOS limits).
    var autoStartEnabled: Bool { didSet { defaults.set(autoStartEnabled, forKey: Keys.autoStart) } }

    @ObservationIgnored private let defaults = UserDefaults.standard

    private enum Keys {
        static let bedtime = "sleep.bedtimeMinutes"
        static let reminder = "sleep.reminderEnabled"
        static let lead = "sleep.reminderLead"
        static let clips = "sleep.saveSnoreClips"
        static let health = "sleep.saveToHealth"
        static let autoStart = "sleep.autoStartEnabled"
    }

    private init() {
        let d = UserDefaults.standard
        bedtimeMinutes = d.object(forKey: Keys.bedtime) as? Int ?? 23 * 60
        reminderEnabled = d.bool(forKey: Keys.reminder)
        reminderLeadMinutes = d.object(forKey: Keys.lead) as? Int ?? 30
        saveSnoreClips = d.object(forKey: Keys.clips) as? Bool ?? true
        saveToHealth = d.bool(forKey: Keys.health)
        autoStartEnabled = d.bool(forKey: Keys.autoStart)
    }
}
