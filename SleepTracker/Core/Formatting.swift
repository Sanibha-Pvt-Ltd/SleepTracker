import Foundation

enum Fmt {
    /// "7h 05m"
    static func duration(_ minutes: Int) -> String {
        let m = max(0, minutes)
        return "\(m / 60)h \(String(format: "%02d", m % 60))m"
    }

    /// "7 hours 5 minutes" for VoiceOver.
    static func spokenDuration(_ minutes: Int) -> String {
        let m = max(0, minutes)
        let h = m / 60, r = m % 60
        switch (h, r) {
        case (0, _): return "\(r) minutes"
        case (_, 0): return "\(h) \(h == 1 ? "hour" : "hours")"
        default: return "\(h) \(h == 1 ? "hour" : "hours") \(r) minutes"
        }
    }

    /// "38 min" / "1h 05m" (unsigned magnitude).
    static func magnitude(_ minutes: Int) -> String {
        let m = abs(minutes)
        return m < 60 ? "\(m) min" : duration(m)
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// Minutes after midnight → "2 PM" or "2:30 PM".
    static func clock(_ minutes: Int) -> String {
        let date = Day.today.at(minutes: ((minutes % 1440) + 1440) % 1440)
        return minutes % 60 == 0
            ? date.formatted(.dateTime.hour())
            : date.formatted(.dateTime.hour().minute())
    }

    static func shortDate(_ day: Day) -> String {
        day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    static func longDate(_ day: Day) -> String {
        day.date.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    static func monthTitle(_ day: Day) -> String {
        day.date.formatted(.dateTime.month(.wide).year())
    }

    static func percent(_ num: Int, of den: Int) -> String {
        den == 0 ? "–" : "\(Int((Double(num) / Double(den) * 100).rounded()))%"
    }

    static func plural(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(n) \(n == 1 ? singular : (plural ?? singular + "s"))"
    }
}
