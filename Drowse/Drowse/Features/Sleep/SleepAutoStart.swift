import Foundation
import UserNotifications
import Observation

/// Starts sleep tracking at bedtime without a tap, within what iOS allows.
///
/// iOS only lets an app begin microphone capture while it is in the foreground, so there are two paths:
/// 1. Drowse is open (Sleep tab, phone on the charger): at bedtime it starts tracking and Sleep mode by itself.
/// 2. Drowse is closed or the phone is locked: a bedtime notification offers "Start tracking". Opening it starts
///    tracking and Sleep mode immediately.
@Observable
final class SleepAutoStart {
    static let shared = SleepAutoStart()

    /// Set when the user opens Drowse from the bedtime notification. The Sleep tab consumes it.
    var pendingStart = false

    static let categoryID = "DROWSE_SLEEP_START"
    static let startAction = "DROWSE_SLEEP_START_ACTION"
    static let userInfoKey = "sleepAutoStart"
    private static let identifier = "app.drowse.sleep.auto-start"
    private static let lastDayKey = "sleep.autoStartLastDay"
    /// How long after bedtime the foreground path may still start tracking.
    private static let windowMinutes = 10

    private init() {}

    static func category() -> UNNotificationCategory {
        let start = UNNotificationAction(identifier: startAction, title: "Start tracking", options: [.foreground])
        return UNNotificationCategory(identifier: categoryID, actions: [start], intentIdentifiers: [], options: [])
    }

    /// Schedules (or removes) the daily bedtime notification.
    static func sync(_ settings: SleepSettings) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        guard settings.autoStartEnabled else { return }

        var comps = DateComponents()
        comps.hour = settings.bedtimeMinutes / 60
        comps.minute = settings.bedtimeMinutes % 60
        let content = UNMutableNotificationContent()
        content.title = "Time to sleep"
        content.body = "Tap to start sleep tracking. Put your phone by the bed."
        content.sound = .default
        content.categoryIdentifier = categoryID
        content.userInfo = [userInfoKey: true]
        center.add(UNNotificationRequest(identifier: identifier, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)))
    }

    /// True when the foreground path should start tracking now: enabled, inside the bedtime window, and not
    /// already started for tonight's window.
    static func shouldStartNow(settings: SleepSettings, now: Date = .now) -> Bool {
        guard settings.autoStartEnabled, minutesSinceBedtime(settings, now: now) < windowMinutes else { return false }
        return UserDefaults.standard.string(forKey: lastDayKey) != windowKey(settings, now: now)
    }

    static func markStarted(settings: SleepSettings, now: Date = .now) {
        UserDefaults.standard.set(windowKey(settings, now: now), forKey: lastDayKey)
    }

    /// Minutes until bedtime (0 when inside the window after it, otherwise 1...1439).
    static func minutesUntilBedtime(_ settings: SleepSettings, now: Date = .now) -> Int {
        (settings.bedtimeMinutes - minutesOfDay(now) + 1440) % 1440
    }

    private static func minutesSinceBedtime(_ settings: SleepSettings, now: Date) -> Int {
        (minutesOfDay(now) - settings.bedtimeMinutes + 1440) % 1440
    }

    private static func minutesOfDay(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// One id per bedtime window, so a window that crosses midnight still counts as one night.
    private static func windowKey(_ settings: SleepSettings, now: Date) -> String {
        let start = now.addingTimeInterval(-Double(minutesSinceBedtime(settings, now: now)) * 60)
        return Calendar.current.startOfDay(for: start).formatted(.iso8601.year().month().day())
    }
}
