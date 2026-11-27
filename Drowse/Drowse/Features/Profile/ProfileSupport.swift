import AVFoundation
import Foundation
import HealthKit
import Observation
import SwiftUI
import UIKit
import UserNotifications
import UniformTypeIdentifiers

/// UserDefaults keys owned by the Profile feature. Other features may read them.
enum ProfileKeys {
    static let onboarded = "drowse.onboarded"
    static let name = "drowse.profile.name"
    /// "metric" or "imperial"
    static let units = "drowse.units"
    static let haptics = "drowse.haptics"
    static let sleepGoalHours = "drowse.sleepGoalHours"
    /// Usual bedtime as minutes after midnight.
    static let bedtimeMinutes = "drowse.bedtimeMinutes"
    static let reminderEnabled = "drowse.reminder.enabled"
    static let reminderLeadMinutes = "drowse.reminder.leadMinutes"
}

enum ProfileDefaults {
    static let sleepGoalHours = 8.0
    static let bedtimeMinutes = 23 * 60
    static let reminderLeadMinutes = 30
}

/// App metadata and support contact.
enum ProfileAppInfo {
    /// Address used by the "Contact support" and "Send feedback" rows.
    static let supportEmail = "support@drowse.app"
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    static func mailURL(subject: String) -> URL? {
        let body = "\n\n—\nDrowse \(version)\niOS \(UIDevice.current.systemVersion)\n\(UIDevice.current.model)"
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = supportEmail
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body),
        ]
        return components.url
    }
}

// MARK: - Time helpers

enum ProfileClock {
    /// A Date today at the given minutes after midnight (used by DatePicker and formatting).
    static func date(fromMinutes minutes: Int) -> Date {
        let start = Calendar.current.startOfDay(for: .now)
        return Calendar.current.date(byAdding: .minute, value: minutes, to: start) ?? start
    }

    static func minutes(from date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func label(minutes: Int) -> String {
        date(fromMinutes: minutes).formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Haptics

enum ProfileHaptics {
    private static var enabled: Bool {
        UserDefaults.standard.object(forKey: ProfileKeys.haptics) as? Bool ?? true
    }

    static func tap() {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func success() {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

// MARK: - Wind-down reminder

/// A daily local notification sent `lead` minutes before the user's usual bedtime.
enum ProfileReminder {
    static let identifier = "drowse.profile.windDown"

    /// Asks for notification permission if needed and schedules the reminder. Returns false when not permitted.
    static func enable(bedtimeMinutes: Int, leadMinutes: Int) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { return false }
        await schedule(bedtimeMinutes: bedtimeMinutes, leadMinutes: leadMinutes)
        return true
    }

    /// Replaces the pending request (used when bedtime or lead time changes).
    static func schedule(bedtimeMinutes: Int, leadMinutes: Int) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        let fire = ((bedtimeMinutes - leadMinutes) % 1440 + 1440) % 1440
        var parts = DateComponents()
        parts.hour = fire / 60
        parts.minute = fire % 60

        let content = UNMutableNotificationContent()
        content.title = "Time to wind down"
        content.body = leadMinutes == 0
            ? "It's your bedtime. Dim the lights and ease into sleep."
            : "Your bedtime is at \(ProfileClock.label(minutes: bedtimeMinutes)). Dim the lights and start easing into sleep."
        content.sound = .default

        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: true)
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }
}

// MARK: - Permissions

enum ProfilePermissionState: Equatable {
    case notAsked
    case allowed
    case denied
    case unavailable

    var label: String {
        switch self {
        case .notAsked: "Not set up"
        case .allowed: "Allowed"
        case .denied: "Turned off"
        case .unavailable: "Unavailable"
        }
    }
}

/// Reads and requests the permissions Drowse uses (microphone, Health, notifications).
@Observable
final class ProfilePermissions {
    private(set) var microphone: ProfilePermissionState = .notAsked
    private(set) var health: ProfilePermissionState = .notAsked
    private(set) var notifications: ProfilePermissionState = .notAsked

    @ObservationIgnored private var healthStore: HKHealthStore?

    private var sleepType: HKCategoryType { HKCategoryType(.sleepAnalysis) }

    init() {
        if HKHealthStore.isHealthDataAvailable() { healthStore = HKHealthStore() }
    }

    func refresh() async {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: microphone = .allowed
        case .denied: microphone = .denied
        default: microphone = .notAsked
        }

        if let store = healthStore {
            switch store.authorizationStatus(for: sleepType) {
            case .sharingAuthorized: health = .allowed
            case .sharingDenied: health = .denied
            default: health = .notAsked
            }
        } else {
            health = .unavailable
        }

        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: notifications = .allowed
        case .denied: notifications = .denied
        default: notifications = .notAsked
        }
    }

    func requestMicrophone() async {
        _ = await AVAudioApplication.requestRecordPermission()
        await refresh()
    }

    func requestHealth() async {
        guard let store = healthStore else { return }
        try? await store.requestAuthorization(toShare: [sleepType], read: [sleepType])
        await refresh()
    }

    func requestNotifications() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await refresh()
    }

    static func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - Local data export / deletion

enum ProfileDataStore {
    struct Summary: Equatable {
        var fileCount: Int
        var bytes: Int64
    }

    nonisolated private static var applicationSupport: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    }

    nonisolated private static var wipeRoots: [URL] {
        let manager = FileManager.default
        return [
            manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
            manager.urls(for: .documentDirectory, in: .userDomainMask).first,
            manager.urls(for: .cachesDirectory, in: .userDomainMask).first,
            manager.temporaryDirectory,
        ].compactMap { $0 }
    }

    /// Every `*.json` file under Application Support.
    nonisolated static func jsonFiles() -> [URL] {
        guard let root = applicationSupport,
              let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
              ) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator where url.pathExtension.lowercased() == "json" {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                result.append(url)
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    nonisolated static func summary() -> Summary {
        var bytes: Int64 = 0
        let files = jsonFiles()
        for url in files {
            bytes += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return Summary(fileCount: files.count, bytes: bytes)
    }

    /// Writes one JSON document containing preferences and every JSON file, and returns its URL.
    nonisolated static func writeExport() throws -> URL {
        let rootComponents = applicationSupport?.standardizedFileURL.pathComponents.count ?? 0
        var files: [[String: Any]] = []
        for url in jsonFiles() {
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { continue }
            let relative = url.standardizedFileURL.pathComponents.dropFirst(rootComponents).joined(separator: "/")
            files.append(["path": relative, "content": object])
        }

        var preferences: [String: Any] = [:]
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() where key.hasPrefix("drowse.") {
            if let safe = jsonSafe(value) { preferences[key] = safe }
        }

        let info = Bundle.main.infoDictionary
        let root: [String: Any] = [
            "app": "Drowse",
            "appVersion": info?["CFBundleShortVersionString"] as? String ?? "",
            "exportedAt": ISO8601DateFormatter().string(from: .now),
            "preferences": preferences,
            "files": files,
        ]
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])

        let day = ISO8601DateFormatter().string(from: .now).prefix(10)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Drowse-Export-\(day).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    nonisolated private static func jsonSafe(_ value: Any) -> Any? {
        switch value {
        case let value as String: return value
        case let value as NSNumber: return value
        case let value as Date: return ISO8601DateFormatter().string(from: value)
        case let value as Data: return value.base64EncodedString()
        case let value as [Any]: return value.compactMap { jsonSafe($0) }
        case let value as [String: Any]: return value.compactMapValues { jsonSafe($0) }
        default: return nil
        }
    }

    /// Removes everything Drowse stores locally: files, preferences and scheduled notifications.
    /// Records already written to Apple Health are not touched.
    static func deleteEverything() throws {
        let manager = FileManager.default
        var firstError: Error?
        for root in wipeRoots {
            let items = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            for item in items where !item.lastPathComponent.hasPrefix("com.apple.") {
                do { try manager.removeItem(at: item) } catch { firstError = firstError ?? error }
            }
        }
        if let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
        }
        UserDefaults.standard.set(true, forKey: ProfileKeys.onboarded)
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        if let firstError { throw firstError }
    }
}

/// The exported JSON document, generated lazily when the user picks a share destination.
struct ProfileExportFile: Transferable {
    nonisolated static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { _ in
            SentTransferredFile(try ProfileDataStore.writeExport(), allowAccessingOriginalFile: false)
        }
    }
}
