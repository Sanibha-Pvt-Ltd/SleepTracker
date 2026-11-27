import Foundation
import HealthKit

enum HealthAccessError: Error { case unavailable }

/// Reads sleep from Apple Health. Read-only: Tonight never writes to Health.
///
/// Note: iOS doesn't tell apps whether read access was granted (a privacy rule). If the user declines,
/// queries simply return nothing, so the UI reports "no sleep found" rather than "permission denied".
struct HealthKitSleepProvider: SleepDataProviding, HealthAvailability {
    private let store = HKHealthStore()
    private let sleepType = HKCategoryType(.sleepAnalysis)

    var source: SleepSource { .healthKit }
    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestAccess() async throws {
        guard isAvailable else { throw HealthAccessError.unavailable }
        try await store.requestAuthorization(toShare: [], read: [sleepType])
    }

    /// Nights whose wake day falls in `from...to`.
    func nights(from: Day, to: Day) async throws -> [Night] {
        guard isAvailable else { throw HealthAccessError.unavailable }
        // Start the evening before `from` so the first night is complete.
        let start = (from - 1).at(minutes: 12 * 60)
        let end = (to + 1).date
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: sleepType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let samples = try await descriptor.result(for: store)
        let segments = samples.compactMap { s -> SleepSegment? in
            guard let kind = Self.kind(s.value) else { return nil }
            return SleepSegment(start: s.startDate, end: s.endDate, kind: kind,
                                sourceID: s.sourceRevision.source.bundleIdentifier)
        }
        return HealthSleepMapper.nights(from: segments).filter { $0.wakeDay >= from && $0.wakeDay <= to }
    }

    private static func kind(_ raw: Int) -> SleepSegment.Kind? {
        switch HKCategoryValueSleepAnalysis(rawValue: raw) {
        case .inBed: .inBed
        case .asleepUnspecified: .asleepUnspecified
        case .asleepCore: .core
        case .asleepDeep: .deep
        case .asleepREM: .rem
        case .awake: .awake
        default: nil
        }
    }
}
