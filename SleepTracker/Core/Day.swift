import Foundation

/// A calendar day in the user's current calendar. Used instead of `Date` wherever the
/// question is "which morning/evening", so DST and time zones never shift a night.
struct Day: Hashable, Comparable, Codable {
    var year: Int
    var month: Int
    var day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year; self.month = month; self.day = day
    }

    init(_ date: Date) {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 2000, month: c.month ?? 1, day: c.day ?? 1)
    }

    static var today: Day { Day(Date()) }

    /// Midnight at the start of this day.
    var date: Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day)) ?? Date()
    }

    func adding(days n: Int) -> Day {
        Day(Calendar.current.date(byAdding: .day, value: n, to: date) ?? date)
    }

    /// Whole days from `self` to `other` (negative if `other` is earlier).
    func days(to other: Day) -> Int {
        Calendar.current.dateComponents([.day], from: date, to: other.date).day ?? 0
    }

    /// The moment `minutes` after midnight on this day.
    func at(minutes: Int) -> Date {
        Calendar.current.date(byAdding: .minute, value: minutes, to: date) ?? date
    }

    var key: String { String(format: "%04d-%02d-%02d", year, month, day) }

    static func < (a: Day, b: Day) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    static func + (d: Day, n: Int) -> Day { d.adding(days: n) }
    static func - (d: Day, n: Int) -> Day { d.adding(days: -n) }
}
