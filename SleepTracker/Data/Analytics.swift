import Foundation

/// Product-measurement events. Deliberately coarse: no sleep values, no dates of nights, no journal text,
/// no Health records. Properties are limited to the fixed tags below.
enum AnalyticsEvent: String, Codable, CaseIterable {
    case onboardingCompleted
    case dataSourceSelected
    case baselineAvailable
    case baselineInsufficient
    case experimentSelected
    case experimentActivated
    case secondExperimentActivated
    case morningCheckInCompleted
    case habitCheckInCompleted
    case resultViewed
    case experimentCompleted
    case paywallViewed
    case subscriptionPurchased

    var label: String {
        switch self {
        case .onboardingCompleted: "Onboarding completed"
        case .dataSourceSelected: "Data source selected"
        case .baselineAvailable: "Baseline available at onboarding"
        case .baselineInsufficient: "Baseline collection needed"
        case .experimentSelected: "Experiment selected"
        case .experimentActivated: "Experiment activated"
        case .secondExperimentActivated: "Second experiment activated"
        case .morningCheckInCompleted: "Morning check-in completed"
        case .habitCheckInCompleted: "Habit check-in completed"
        case .resultViewed: "Result viewed"
        case .experimentCompleted: "Experiment completed"
        case .paywallViewed: "Premium offer viewed"
        case .subscriptionPurchased: "Subscription conversion"
        }
    }
}

/// The only property values allowed. Built from enums, so free text can't reach analytics.
struct AnalyticsTag: Codable, Equatable {
    let raw: String
    private init(_ raw: String) { self.raw = raw }
    static func source(_ p: DataPath) -> AnalyticsTag { .init("source.\(p.rawValue)") }
    static func experiment(_ k: ExperimentKind) -> AnalyticsTag { .init("experiment.\(k.rawValue)") }
    static func product(_ kind: PlanKind) -> AnalyticsTag { .init("plan.\(kind.rawValue)") }
}

struct AnalyticsRecord: Codable, Equatable {
    var event: AnalyticsEvent
    var at: Date
    var tag: AnalyticsTag?
}

protocol AnalyticsTracking {
    func track(_ event: AnalyticsEvent, _ tag: AnalyticsTag?)
    func records() -> [AnalyticsRecord]
    func erase()
}

/// Keeps events on this device only, in a file separate from sleep data. A real backend would replace this
/// type behind `AnalyticsTracking` and receive exactly the same coarse records.
final class LocalAnalytics: AnalyticsTracking {
    private let url: URL
    private var cache: [AnalyticsRecord]
    private let cap = 2000

    init(filename: String = "tonight-analytics.json") {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        url = base.appendingPathComponent(filename)
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        cache = (try? Data(contentsOf: url)).flatMap { try? d.decode([AnalyticsRecord].self, from: $0) } ?? []
    }

    func track(_ event: AnalyticsEvent, _ tag: AnalyticsTag?) {
        cache.append(AnalyticsRecord(event: event, at: Date(), tag: tag))
        if cache.count > cap { cache.removeFirst(cache.count - cap) }
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        if let raw = try? e.encode(cache) { try? raw.write(to: url, options: [.atomic]) }
    }

    func records() -> [AnalyticsRecord] { cache }

    func erase() {
        cache = []
        try? FileManager.default.removeItem(at: url)
    }
}

final class InMemoryAnalytics: AnalyticsTracking {
    private var stored: [AnalyticsRecord] = []
    func track(_ event: AnalyticsEvent, _ tag: AnalyticsTag?) { stored.append(AnalyticsRecord(event: event, at: Date(), tag: tag)) }
    func records() -> [AnalyticsRecord] { stored }
    func erase() { stored = [] }
}
