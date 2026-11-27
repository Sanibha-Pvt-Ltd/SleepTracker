import Foundation

/// Everything the app stores. One local JSON document; no account, no network.
struct AppData: Codable, Equatable {
    var schemaVersion = 2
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
    /// Set once the user connects Apple Health; nights then sync automatically.
    var healthConnectedAt: Date?
    var healthLastSync: Date?
    /// Observations the user chose to keep (Insights).
    var observations: [SavedObservation] = []
    /// Collecting nights before the first experiment can start.
    var baselineCollection: BaselineCollection?
    /// Title of the loaded demonstration scenario, if any. Drives the "Demo" banner.
    var demoScenario: String?
    /// An overnight microphone recording in progress (or one the app was closed during).
    var sleepSession: SleepSession?
}

protocol PersistenceStoring {
    func load() -> AppData
    /// Returns a message if the data couldn't be written, so the app can say so instead of failing silently.
    func save(_ data: AppData) -> String?
    func erase()
    /// Set once if the saved file couldn't be read at launch (a copy is kept aside).
    var loadIssue: String? { get }
}

/// Atomic JSON file in Application Support. An unreadable file is moved aside, not overwritten.
final class JSONFilePersistence: PersistenceStoring {
    let url: URL
    private(set) var loadIssue: String?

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
            loadIssue = "Your saved data couldn't be read, so Tonight started fresh. The old file was kept as \(aside.lastPathComponent) in the app's storage."
            return AppData()
        }
    }

    func save(_ data: AppData) -> String? {
        do {
            try encoder.encode(data).write(to: url, options: [.atomic, .completeFileProtection])
            return nil
        } catch {
            return "Your latest changes couldn't be saved on this device (\(error.localizedDescription)). Check that the device has free space."
        }
    }

    func erase() {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Test/preview persistence.
final class InMemoryPersistence: PersistenceStoring {
    var stored = AppData()
    var loadIssue: String? { nil }
    func load() -> AppData { stored }
    func save(_ data: AppData) -> String? { stored = data; return nil }
    func erase() { stored = AppData() }
}
