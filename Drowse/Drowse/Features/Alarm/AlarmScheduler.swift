import Foundation
import UserNotifications

/// Local-notification scheduling for alarms. One notification per alarm per repeat day, fired at the wake time
/// (the end of the smart window), so the alarm still sounds when the app is not running.
enum AlarmScheduler {
    static let alarmPrefix = "drowse.alarm."
    static let snoozePrefix = "drowse.snooze."
    static let categoryID = "DROWSE_ALARM"
    static let snoozeAction = "DROWSE_SNOOZE"
    static let stopAction = "DROWSE_STOP"

    static var center: UNUserNotificationCenter { .current() }

    static func registerCategories() {
        let snooze = UNNotificationAction(identifier: snoozeAction, title: "Snooze", options: [])
        let stop = UNNotificationAction(identifier: stopAction, title: "Stop", options: [.destructive])
        let cat = UNNotificationCategory(identifier: categoryID, actions: [snooze, stop], intentIdentifiers: [], options: [])
        center.setNotificationCategories([cat, SleepAutoStart.category()])
    }

    static func settings() async -> UNNotificationSettings {
        await center.notificationSettings()
    }

    static func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    private static func content(for alarm: SmartAlarm, snoozed: Bool) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = snoozed ? "\(alarm.displayLabel) (snoozed)" : alarm.displayLabel
        c.body = "Good morning. Time to wake up gently."
        c.interruptionLevel = .timeSensitive
        c.categoryIdentifier = categoryID
        c.userInfo = ["alarmID": alarm.id.uuidString, "snooze": alarm.snoozeMinutes, "snoozed": snoozed]
        if let file = AlarmToneSynth.ensureNotificationSound(for: alarm.tone) {
            c.sound = UNNotificationSound(named: UNNotificationSoundName(file))
        } else {
            c.sound = .default
        }
        return c
    }

    /// Replaces all scheduled wake-up notifications with ones matching `alarms`.
    /// `skips` maps an alarm to a deadline that has already been handled (woken early): the matching weekday is
    /// left out until that time has passed.
    static func reschedule(alarms: [SmartAlarm], skips: [UUID: Date], now: Date = .now) async {
        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(alarmPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)

        let status = await settings().authorizationStatus
        guard status == .authorized || status == .provisional || status == .ephemeral else { return }

        let cal = Calendar.current
        for alarm in alarms where alarm.isEnabled {
            let c = content(for: alarm, snoozed: false)
            if alarm.isRepeating {
                let skipWeekday = skips[alarm.id].flatMap { $0 > now ? cal.component(.weekday, from: $0) : nil }
                for day in alarm.repeatDays where day != skipWeekday {
                    var comps = DateComponents()
                    comps.weekday = day; comps.hour = alarm.hour; comps.minute = alarm.minute
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                    let req = UNNotificationRequest(identifier: "\(alarmPrefix)\(alarm.id.uuidString).\(day)", content: c, trigger: trigger)
                    try? await center.add(req)
                }
            } else if let fire = alarm.scheduledFor, fire > now {
                let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let req = UNNotificationRequest(identifier: "\(alarmPrefix)\(alarm.id.uuidString).once", content: c, trigger: trigger)
                try? await center.add(req)
            }
        }
    }

    static func scheduleSnooze(for alarm: SmartAlarm, at date: Date) {
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let req = UNNotificationRequest(identifier: snoozePrefix + alarm.id.uuidString,
                                        content: content(for: alarm, snoozed: true), trigger: trigger)
        center.add(req)
    }

    static func cancelSnooze(alarmID: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [snoozePrefix + alarmID.uuidString])
    }

    static func clearDelivered(alarmID: UUID) {
        Task {
            let delivered = await center.deliveredNotifications()
            let ids = delivered.filter { ($0.request.content.userInfo["alarmID"] as? String) == alarmID.uuidString }
                .map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    /// Removes the pending one-time/day notification for the occurrence at `fire` (used after an early wake).
    static func removePending(alarm: SmartAlarm) async {
        let ids = await center.pendingNotificationRequests().map(\.identifier)
            .filter { $0.hasPrefix(alarmPrefix + alarm.id.uuidString) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }
}

/// Receives notification callbacks (not main-actor isolated) and forwards them to the coordinator.
final class AlarmNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let info = notification.request.content.userInfo
        // Bedtime notification while Drowse is open: the Sleep tab starts tracking itself, so show no banner.
        if info[SleepAutoStart.userInfoKey] != nil { return [] }
        let id = (info["alarmID"] as? String).flatMap(UUID.init(uuidString:))
        let snoozed = info["snoozed"] as? Bool ?? false
        let date = notification.date
        if let id {
            await MainActor.run { SmartAlarmCoordinator.shared.notificationArrived(alarmID: id, date: date, snoozed: snoozed) }
        }
        return []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if info[SleepAutoStart.userInfoKey] != nil {
            if response.actionIdentifier == SleepAutoStart.startAction || response.actionIdentifier == UNNotificationDefaultActionIdentifier {
                await MainActor.run { SleepAutoStart.shared.pendingStart = true }
            }
            return
        }
        guard let id = (info["alarmID"] as? String).flatMap(UUID.init(uuidString:)) else { return }
        let action = response.actionIdentifier
        let snoozed = info["snoozed"] as? Bool ?? false
        let date = response.notification.date
        await MainActor.run {
            SmartAlarmCoordinator.shared.notificationResponse(alarmID: id, action: action, date: date, snoozed: snoozed)
        }
    }
}
