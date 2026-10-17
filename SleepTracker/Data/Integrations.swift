import Foundation
import UserNotifications

// MARK: - Sleep data sources

/// Anything that can supply nights: `HealthKitSleepProvider` (real Apple Health) and
/// `SampleSleepProvider` (labelled demonstration data). Results are merged by wake day via `NightMerger`.
protocol SleepDataProviding {
    var source: SleepSource { get }
    func requestAccess() async throws
    func nights(from: Day, to: Day) async throws -> [Night]
}

/// Labelled demonstration data for the "Preview with sample data" option. Requests no permission.
struct SampleSleepProvider: SleepDataProviding {
    var source: SleepSource { .sample }
    func requestAccess() async throws {}   // No permission is involved. Nothing is requested.
    func nights(from: Day, to: Day) async throws -> [Night] {
        SampleData.previewNights(from: from, to: to)
    }
}

// MARK: - Membership (StoreKit 2 seam)

struct PlanPlaceholder: Identifiable {
    let id: String
    let name: String
    let note: String
}

/// A future StoreKit 2 implementation will derive `isPremium` from `Transaction.currentEntitlements`
/// and load real `Product`s (so prices come from the App Store, never hard-coded).
///
/// UNFINISHED: this prototype has no products, no purchase flow, and no receipts.
protocol EntitlementProviding {
    var isPremium: Bool { get }
    var plans: [PlanPlaceholder] { get }
}

struct PrototypeEntitlements: EntitlementProviding {
    var isPremium: Bool { false }
    var plans: [PlanPlaceholder] {
        [PlanPlaceholder(id: "monthly", name: "Monthly", note: "Price comes from the App Store once purchases are connected."),
         PlanPlaceholder(id: "annual", name: "Annual", note: "Price comes from the App Store once purchases are connected.")]
    }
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
