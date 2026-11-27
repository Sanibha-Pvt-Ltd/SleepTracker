import SwiftUI
import UIKit
import UserNotifications
import Observation

/// Owns alarm runtime behaviour: notification scheduling, the once-a-second in-app wake loop, snoozing and the
/// full-screen ringing window. Started from `AlarmView.init`, so it is running as soon as the app launches.
@Observable
final class SmartAlarmCoordinator {
    static let shared = SmartAlarmCoordinator()

    enum Reason: Equatable {
        case scheduled      // the wake time arrived
        case lightSleep     // smart detection heard movement inside the wake window
        case snoozed        // a snooze ended
        case test           // user tapped "Test"
    }

    struct Ring: Equatable {
        let alarm: SmartAlarm
        let reason: Reason
        let startedAt: Date
    }

    private(set) var ringing: Ring?
    private(set) var snoozedUntil: [UUID: Date] = [:]
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    private(set) var timeSensitiveSetting: UNNotificationSetting = .notSupported

    @ObservationIgnored private let store = SmartAlarmStore.shared
    @ObservationIgnored private let notificationDelegate = AlarmNotificationDelegate()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var rung: [String: Date] = [:]
    @ObservationIgnored private var skips: [UUID: Date]
    @ObservationIgnored private var rescheduleTask: Task<Void, Never>?
    private static let skipsKey = "alarm.skips.v1"

    private init() {
        let raw = UserDefaults.standard.dictionary(forKey: Self.skipsKey) as? [String: Double] ?? [:]
        skips = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in
            UUID(uuidString: k).map { ($0, Date(timeIntervalSince1970: v)) }
        })
    }

    var isAuthorized: Bool {
        authorization == .authorized || authorization == .provisional || authorization == .ephemeral
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        UNUserNotificationCenter.current().delegate = notificationDelegate
        AlarmScheduler.registerCategories()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        }
        Task { @MainActor in self.becameActive() }
    }

    private func becameActive() {
        store.expireOneTimeAlarms()
        pruneSkips()
        Task {
            await refreshAuthorization()
            reschedule()
        }
        if ringing != nil { AlarmRingPresenter.present() }
    }

    func refreshAuthorization() async {
        let s = await AlarmScheduler.settings()
        authorization = s.authorizationStatus
        timeSensitiveSetting = s.timeSensitiveSetting
    }

    func requestPermission() async {
        _ = await AlarmScheduler.requestAuthorization()
        await refreshAuthorization()
        reschedule()
    }

    func alarmsChanged() { reschedule() }

    /// Serialised so a slow earlier run can never overwrite a newer one.
    func reschedule() {
        let previous = rescheduleTask
        rescheduleTask = Task { @MainActor in
            await previous?.value
            await AlarmScheduler.reschedule(alarms: store.alarms, skips: skips)
        }
    }

    // MARK: Wake loop (runs once per second while the process is alive)

    private func tick() {
        let now = Date()
        let listener = AlarmListener.shared
        listener.tick(now: now)
        pruneSkips(now: now)
        rung = rung.filter { now.timeIntervalSince($0.value) < 86_400 }

        if ringing == nil {
            for alarm in store.alarms where alarm.isEnabled {
                // 1. The wake time itself (hard deadline).
                if let fire = alarm.nextFire(after: now.addingTimeInterval(-90)),
                   fire <= now, fire > alarm.armedAt, !isSkipped(alarm, fire) {
                    ring(alarm, reason: .scheduled, fire: fire)
                    break
                }
                // 2. An in-app snooze finishing.
                if let until = snoozedUntil[alarm.id], until <= now {
                    ring(alarm, reason: .snoozed, fire: until)
                    break
                }
                // 3. Smart detection: movement noise inside the wake window.
                if alarm.smartDetection, alarm.windowMinutes > 0, listener.movementDetected,
                   let fire = alarm.nextFire(after: now), alarm.windowStart(forFire: fire) <= now {
                    ring(alarm, reason: .lightSleep, fire: fire)
                    break
                }
            }
        }
        store.expireOneTimeAlarms(now: now)
        if listener.isListening, !store.alarms.contains(where: { $0.isEnabled && $0.smartDetection && $0.windowMinutes > 0 }) {
            listener.stop()
        }
    }

    private func isSkipped(_ alarm: SmartAlarm, _ fire: Date) -> Bool {
        guard let s = skips[alarm.id] else { return false }
        return abs(s.timeIntervalSince(fire)) < 60
    }

    private func pruneSkips(now: Date = .now) {
        let before = skips.count
        skips = skips.filter { $0.value > now.addingTimeInterval(-60) }
        if skips.count != before { persistSkips(); reschedule() }
    }

    private func persistSkips() {
        let raw = Dictionary(uniqueKeysWithValues: skips.map { ($0.key.uuidString, $0.value.timeIntervalSince1970) })
        UserDefaults.standard.set(raw, forKey: Self.skipsKey)
    }

    // MARK: Ringing

    private func key(_ alarm: SmartAlarm, _ date: Date, snoozed: Bool) -> String {
        "\(snoozed ? "snooze-" : "")\(alarm.id.uuidString)@\(Int(date.timeIntervalSince1970 / 60))"
    }

    private func ring(_ alarm: SmartAlarm, reason: Reason, fire: Date) {
        let k = key(alarm, fire, snoozed: reason == .snoozed)
        guard ringing == nil, rung[k] == nil || reason == .test else { return }
        rung[k] = .now
        snoozedUntil[alarm.id] = nil
        AlarmScheduler.cancelSnooze(alarmID: alarm.id)
        AlarmListener.shared.stop()
        AlarmTonePlayer.shared.startRinging(alarm.tone)
        ringing = Ring(alarm: alarm, reason: reason, startedAt: .now)

        switch reason {
        case .scheduled, .lightSleep:
            if reason == .lightSleep {
                // The wake-time notification is now redundant; keep it from ringing a second time.
                skips[alarm.id] = fire
                persistSkips()
                if !alarm.isRepeating { Task { await AlarmScheduler.removePending(alarm: alarm) } }
            }
            if !alarm.isRepeating { store.setEnabled(alarm.id, false) } else { reschedule() }
        case .snoozed, .test:
            break
        }
        AlarmRingPresenter.present()
    }

    /// Rings the given alarm immediately (used by the Test button).
    func test(_ alarm: SmartAlarm) {
        ring(alarm, reason: .test, fire: .now)
    }

    func stopRinging() {
        guard let r = ringing else { return }
        AlarmTonePlayer.shared.stop()
        AlarmScheduler.clearDelivered(alarmID: r.alarm.id)
        ringing = nil
        AlarmRingPresenter.dismiss()
    }

    func snooze() {
        guard let r = ringing, r.alarm.snoozeMinutes > 0 else { return }
        let until = Date().addingTimeInterval(Double(r.alarm.snoozeMinutes) * 60)
        snoozedUntil[r.alarm.id] = until
        AlarmScheduler.scheduleSnooze(for: r.alarm, at: until)
        stopRinging()
    }

    // MARK: Notification callbacks

    func notificationArrived(alarmID: UUID, date: Date, snoozed: Bool) {
        guard let alarm = store.alarms.first(where: { $0.id == alarmID }) else { return }
        ring(alarm, reason: snoozed ? .snoozed : .scheduled, fire: date)
    }

    func notificationResponse(alarmID: UUID, action: String, date: Date, snoozed: Bool) {
        guard let alarm = store.alarms.first(where: { $0.id == alarmID }) else { return }
        switch action {
        case AlarmScheduler.snoozeAction:
            guard alarm.snoozeMinutes > 0 else { return }
            let until = Date().addingTimeInterval(Double(alarm.snoozeMinutes) * 60)
            snoozedUntil[alarm.id] = until
            AlarmScheduler.scheduleSnooze(for: alarm, at: until)
        case AlarmScheduler.stopAction:
            snoozedUntil[alarm.id] = nil
            AlarmScheduler.cancelSnooze(alarmID: alarm.id)
        default:
            // Tapped the notification body: show the ringing screen unless it is long stale.
            if Date().timeIntervalSince(date) < 30 * 60 {
                ring(alarm, reason: snoozed ? .snoozed : .scheduled, fire: date)
            }
        }
    }
}

/// Presents the ringing screen in its own window so it appears above every tab and sheet.
enum AlarmRingPresenter {
    private static var window: UIWindow?
    private static var previousKey: UIWindow?

    static func present() {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .first(where: { $0.activationState == .foregroundActive }) else { return }
        previousKey = scene.windows.first(where: \.isKeyWindow)
        let w = UIWindow(windowScene: scene)
        w.windowLevel = .alert + 1
        w.rootViewController = UIHostingController(rootView: AlarmRingView())
        w.makeKeyAndVisible()
        window = w
    }

    static func dismiss() {
        window?.isHidden = true
        window = nil
        previousKey?.makeKey()
        previousKey = nil
    }
}
