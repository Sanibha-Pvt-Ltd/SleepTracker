import Foundation
import Observation

/// One of five gentle, procedurally synthesized wake-up tones.
enum AlarmTone: String, Codable, CaseIterable, Identifiable {
    case softChimes, morningDew, sunriseGlow, musicBox, singingBowl

    var id: String { rawValue }

    var name: String {
        switch self {
        case .softChimes: return "Soft Chimes"
        case .morningDew: return "Morning Dew"
        case .sunriseGlow: return "Sunrise Glow"
        case .musicBox: return "Music Box"
        case .singingBowl: return "Singing Bowl"
        }
    }

    var detail: String {
        switch self {
        case .softChimes: return "Slow, glassy bell notes"
        case .morningDew: return "Light marimba arpeggios"
        case .sunriseGlow: return "A warm, swelling pad"
        case .musicBox: return "A tiny lullaby melody"
        case .singingBowl: return "Deep, ringing bowl"
        }
    }

    var symbol: String {
        switch self {
        case .softChimes: return "bell.fill"
        case .morningDew: return "drop.fill"
        case .sunriseGlow: return "sunrise.fill"
        case .musicBox: return "music.note"
        case .singingBowl: return "circle.hexagongrid.fill"
        }
    }
}

struct SmartAlarm: Identifiable, Codable, Equatable {
    var id = UUID()
    var hour = 7
    var minute = 0
    var label = ""
    var isEnabled = true
    /// Calendar weekday numbers (1 = Sunday ... 7 = Saturday). Empty = one-time alarm.
    var repeatDays: Set<Int> = []
    /// Minutes before the wake time during which the alarm may go off early (0 = exact time only).
    var windowMinutes = 20
    var tone: AlarmTone = .softChimes
    /// Minutes between snoozes; 0 disables snooze.
    var snoozeMinutes = 9
    /// Allow an early wake inside the window when Drowse is listening and hears movement noise.
    var smartDetection = false
    /// For one-time alarms: the occurrence this alarm is armed for.
    var scheduledFor: Date?
    /// When this alarm was last created, edited or switched on. An occurrence earlier than this never rings.
    var armedAt = Date.distantPast

    static let windowOptions = [0, 10, 20, 30]
    static let snoozeOptions = [0, 5, 9, 10, 15]

    var isRepeating: Bool { !repeatDays.isEmpty }

    var displayLabel: String { label.trimmingCharacters(in: .whitespaces).isEmpty ? "Alarm" : label }

    func timeText(calendar: Calendar = .current) -> String {
        var c = DateComponents(); c.hour = hour; c.minute = minute
        let d = calendar.date(from: c) ?? .now
        return d.formatted(date: .omitted, time: .shortened)
    }

    func windowStartText(calendar: Calendar = .current) -> String {
        var c = DateComponents(); c.hour = hour; c.minute = minute
        let d = (calendar.date(from: c) ?? .now).addingTimeInterval(-Double(windowMinutes) * 60)
        return d.formatted(date: .omitted, time: .shortened)
    }

    var repeatSummary: String {
        if repeatDays.isEmpty { return "Once" }
        if repeatDays.count == 7 { return "Every day" }
        if repeatDays == [2, 3, 4, 5, 6] { return "Weekdays" }
        if repeatDays == [1, 7] { return "Weekends" }
        let symbols = Calendar.current.shortWeekdaySymbols
        return repeatDays.sorted().map { symbols[$0 - 1] }.joined(separator: " ")
    }

    /// Next time the wake time (window end) occurs strictly after `date`.
    func nextFire(after date: Date, calendar: Calendar = .current) -> Date? {
        var match = DateComponents(); match.hour = hour; match.minute = minute; match.second = 0
        if repeatDays.isEmpty {
            return calendar.nextDate(after: date, matching: match, matchingPolicy: .nextTime)
        }
        return repeatDays.compactMap { day -> Date? in
            var m = match; m.weekday = day
            return calendar.nextDate(after: date, matching: m, matchingPolicy: .nextTime)
        }.min()
    }

    func windowStart(forFire fire: Date) -> Date { fire.addingTimeInterval(-Double(windowMinutes) * 60) }
}

/// Persisted list of alarms (JSON in Application Support).
@Observable
final class SmartAlarmStore {
    static let shared = SmartAlarmStore()

    private(set) var alarms: [SmartAlarm] = []

    @ObservationIgnored private let fileURL: URL

    private init() {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        let folder = dir.appendingPathComponent("Drowse", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("alarms.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([SmartAlarm].self, from: data) {
            alarms = decoded
        }
    }

    var sortedAlarms: [SmartAlarm] {
        alarms.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }

    /// The enabled alarm that will fire soonest, and when.
    func nextAlarm(after date: Date = .now) -> (alarm: SmartAlarm, fire: Date)? {
        alarms.filter(\.isEnabled)
            .compactMap { a in a.nextFire(after: date).map { (a, $0) } }
            .min { $0.1 < $1.1 }
    }

    func save(_ alarm: SmartAlarm) {
        var a = alarm
        a.scheduledFor = (a.isEnabled && !a.isRepeating) ? a.nextFire(after: .now) : nil
        a.armedAt = .now
        if let i = alarms.firstIndex(where: { $0.id == a.id }) { alarms[i] = a } else { alarms.append(a) }
        persist()
    }

    func delete(_ id: UUID) {
        alarms.removeAll { $0.id == id }
        persist()
    }

    func setEnabled(_ id: UUID, _ on: Bool) {
        guard var a = alarms.first(where: { $0.id == id }) else { return }
        a.isEnabled = on
        save(a)
    }

    /// Disables one-time alarms whose occurrence has passed.
    func expireOneTimeAlarms(now: Date = .now) {
        var changed = false
        for i in alarms.indices where alarms[i].isEnabled && !alarms[i].isRepeating {
            if let t = alarms[i].scheduledFor, t <= now {
                alarms[i].isEnabled = false
                alarms[i].scheduledFor = nil
                changed = true
            }
        }
        if changed { persist(reschedule: false) }
    }

    private func persist(reschedule: Bool = true) {
        if let data = try? JSONEncoder().encode(alarms) {
            try? data.write(to: fileURL, options: .atomic)
        }
        if reschedule { SmartAlarmCoordinator.shared.alarmsChanged() }
    }
}
