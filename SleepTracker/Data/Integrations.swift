import Foundation
import UserNotifications

// MARK: - Sleep data sources

/// Anything that can supply nights: `HealthKitSleepProvider` (real Apple Health). Results are merged by
/// wake day via `NightMerger`, so a morning is never counted twice.
protocol SleepDataProviding {
    var source: SleepSource { get }
    func requestAccess() async throws
    func nights(from: Day, to: Day) async throws -> [Night]
}

/// Lets the store ask whether Health exists on this device before requesting access.
protocol HealthAvailability {
    var isAvailable: Bool { get }
}

// MARK: - Reminders (real local notifications)

enum ReminderAuthorization { case granted, denied }

protocol ReminderScheduling {
    func requestAuthorization() async -> ReminderAuthorization
    func schedule(minutes: Int) async
    func cancel() async
}

struct LocalNotificationScheduler: ReminderScheduling {
    private let identifier = "tonight.evening-reminder"

    func requestAuthorization() async -> ReminderAuthorization {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        return granted ? .granted : .denied
    }

    func schedule(minutes: Int) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        let content = UNMutableNotificationContent()
        content.title = "Tonight"
        content.body = "Time to wind down. Open Tonight for today's one small change."
        var comps = DateComponents()
        comps.hour = (minutes / 60) % 24
        comps.minute = minutes % 60
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }

    func cancel() async {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }
}
