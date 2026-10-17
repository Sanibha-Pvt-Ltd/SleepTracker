import Foundation

/// Everything the app stores. One local JSON document; no account, no network.
struct AppData: Codable, Equatable {
    var schemaVersion = 1
    var onboardingComplete = false
    var concern: Concern?
    var dataPath: DataPath = .manual
    var nights: [Night] = []
    /// Morning check-ins keyed by wake `Day.key`.
    var checkIns: [String: RestedLevel] = [:]
    /// Mornings where the user chose to skip the check-in.
    var skippedCheckIns: [String] = []
    var experiments: [Experiment] = []
    var rules = ComparisonRules.standard
    var reminder = ReminderSettings()
    /// Testing aid only. Never a purchase.
    var prototypePremiumOverride = false
    // Optional so files saved by earlier builds still decode.
    /// Set once the user connects Apple Health; nights then sync automatically.
    var healthConnectedAt: Date?
    var healthLastSync: Date?
    /// An overnight microphone recording in progress (or one the app was closed during).
    var sleepSession: SleepSession?
}

protocol PersistenceStoring {
    func load() -> AppData
    func save(_ data: AppData)
    func erase()
}

/// Atomic JSON file in Application Support. An unreadable file is moved aside, not overwritten.
struct JSONFilePersistence: PersistenceStoring {
    let url: URL

    init(filename: String = "tonight-data.json") {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        url = base.appendingPathComponent(filename)
    }

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func load() -> AppData {
        guard let raw = try? Data(contentsOf: url) else { return AppData() }
        do {
            return try decoder.decode(AppData.self, from: raw)
        } catch {
            let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            return AppData()
        }
    }

    func save(_ data: AppData) {
        guard let raw = try? encoder.encode(data) else { return }
        try? raw.write(to: url, options: [.atomic, .completeFileProtection])
    }

    func erase() {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Test/preview persistence.
final class InMemoryPersistence: PersistenceStoring {
    var stored = AppData()
    func load() -> AppData { stored }
    func save(_ data: AppData) { stored = data }
    func erase() { stored = AppData() }
}
