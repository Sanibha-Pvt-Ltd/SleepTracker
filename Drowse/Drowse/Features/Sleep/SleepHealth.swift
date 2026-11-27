import Foundation
import HealthKit
import UserNotifications

/// Apple Health integration: write-only access to sleep analysis. Every call degrades to a no-op when Health is
/// unavailable or the user denied access.
enum SleepHealth {
    private static let store = HKHealthStore()
    private static let type = HKCategoryType(.sleepAnalysis)
    private static let nightKey = "DrowseNightID"

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    static var isAuthorized: Bool { isAvailable && store.authorizationStatus(for: type) == .sharingAuthorized }

    /// Presents the system sheet if needed. Returns true when writing is allowed afterwards.
    static func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: [type], read: [])
        } catch {
            return false
        }
        return isAuthorized
    }

    /// One sleep-analysis sample to write.
    struct SampleSpec: Equatable {
        var value: HKCategoryValueSleepAnalysis
        var from: Date
        var to: Date
    }

    /// What Drowse writes for a night. Time in bed is always written. Stage samples (awake/core/deep/REM) are written
    /// only for nights whose stages were predicted by an identified inference provider; legacy rule-based estimates and
    /// nights with unavailable stages export no stages.
    static func sampleSpecs(for night: SleepNight) -> [SampleSpec] {
        var specs = [SampleSpec(value: .inBed, from: night.start, to: night.end)]
        switch night.stageSource {
        case .notApplicable:
            // Tracked without a microphone: the user's own bedtime-to-wake span, no stage claims.
            specs.append(SampleSpec(value: .asleepUnspecified, from: night.start, to: night.end))
        case .legacyRules, .unavailable:
            break
        case .provider:
            // Awake time counts only between the first and last sleep segment.
            let segments = night.summary.phases.filter { $0.phase.isStage }
            let firstSleep = segments.firstIndex { $0.phase != .awake }
            let lastSleep = segments.lastIndex { $0.phase != .awake }
            for (i, seg) in segments.enumerated() {
                let from = night.date(atMinute: seg.startMinute), to = min(night.end, night.date(atMinute: seg.endMinute))
                switch seg.phase {
                case .light: specs.append(SampleSpec(value: .asleepCore, from: from, to: to))
                case .deep: specs.append(SampleSpec(value: .asleepDeep, from: from, to: to))
                case .rem: specs.append(SampleSpec(value: .asleepREM, from: from, to: to))
                case .awake:
                    if let firstSleep, let lastSleep, i > firstSleep, i < lastSleep { specs.append(SampleSpec(value: .awake, from: from, to: to)) }
                case .unavailable, .unknown: break
                }
            }
        }
        return specs
    }

    /// Saves a finished night (see `sampleSpecs`). Returns true on success.
    static func save(_ night: SleepNight) async -> Bool {
        guard isAuthorized else { return false }
        var meta: [String: Any] = [nightKey: night.id.uuidString]
        if case .provider(let provider) = night.stageSource { meta["DrowseStageProvider"] = provider.label }
        let samples = sampleSpecs(for: night).map {
            HKCategorySample(type: type, value: $0.value.rawValue, start: $0.from, end: $0.to, metadata: meta)
        }
        do {
            try await store.save(samples)
            return true
        } catch {
            return false
        }
    }

    /// Removes the samples Drowse wrote for a night that the user deleted.
    static func delete(nightID: UUID) async {
        guard isAuthorized else { return }
        let predicate = HKQuery.predicateForObjects(withMetadataKey: nightKey, allowedValues: [nightID.uuidString])
        _ = try? await store.deleteObjects(of: type, predicate: predicate)
    }
}

/// Local bedtime reminder (repeats daily at bedtime minus the lead time).
enum SleepReminder {
    private static let identifier = "app.drowse.sleep.bedtime-reminder"

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func sync(_ settings: SleepSettings) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        guard settings.reminderEnabled else { return }

        let fire = ((settings.bedtimeMinutes - settings.reminderLeadMinutes) % 1440 + 1440) % 1440
        var comps = DateComponents()
        comps.hour = fire / 60
        comps.minute = fire % 60

        let content = UNMutableNotificationContent()
        content.title = "Time to wind down"
        content.body = settings.reminderLeadMinutes == 0
            ? "It's your bedtime. Start sleep tracking when you're in bed."
            : "Bedtime is in \(settings.reminderLeadMinutes) minutes. Put your phone by the bed and start sleep tracking."
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content,
                                            trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: true))
        center.add(request)
    }
}
