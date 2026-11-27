import Foundation

// MARK: - Recommendations

struct Recommendation: Identifiable, Equatable {
    var kind: ExperimentKind
    var score: Int
    /// Plain-language reasons, one per rule that applied. Shown wherever the recommendation appears.
    var reasons: [String]
    var id: ExperimentKind { kind }
}

struct RecommendationSet: Equatable {
    var ranked: [Recommendation]
    /// Applies to the whole list (e.g. "Not enough history yet").
    var note: String?
    var top: Recommendation? { ranked.first }
    func reasons(for kind: ExperimentKind) -> [String] { ranked.first { $0.kind == kind }?.reasons ?? [] }
}

/// Explicit, documented rules. Each rule adds points and one sentence explaining itself. No model, no hidden weights.
///
/// 1. Stated frustration: experiments related to it get +30 (most related), +25, +20.
/// 2. History (needs ≥ `minBaselineNights` usable nights in the last 14 mornings):
///    - Bedtimes varying by ≥ 45 min (standard deviation) → bedtime consistency +25.
///    - Typical bedtime after 12:30 AM → evening screens +10.
/// 3. Previous experiments: already tried → −40; already continuing as a routine → −100 (always last).
/// Ties keep the library order.
enum Recommender {
    static let libraryOrder: [ExperimentKind] = [.caffeine, .bedtime, .screens, .windDown, .bedroom]

    static func recommend(concern: Concern?, nights: [Night], experiments: [Experiment],
                          rules: ComparisonRules, today: Day) -> RecommendationSet {
        var score: [ExperimentKind: Int] = [:]
        var reasons: [ExperimentKind: [String]] = [:]
        func add(_ k: ExperimentKind, _ pts: Int, _ why: String) {
            score[k, default: 0] += pts
            reasons[k, default: []].append(why)
        }

        if let c = concern, c != .notSure {
            for (i, k) in c.relatedKinds.enumerated() {
                add(k, 30 - 5 * i, "You said “\(c.label.lowercased())” bothers you most, and this habit is often linked to it.")
            }
        }

        var note: String?
        let recent = nights.filter { $0.wakeDay > today - 14 && $0.wakeDay <= today && ResultEngine.isUsable($0, rules: rules) }
        if recent.count >= rules.minBaselineNights {
            let beds = recent.map { bedtimeMinutes($0.bedtime) }
            let sd = standardDeviation(beds)
            if sd >= 45 {
                add(.bedtime, 25, "Your bedtimes over the last \(recent.count) nights varied by about ±\(Int(sd.rounded())) minutes.")
            }
            if let med = median(beds), med > 24 * 60 + 30 {
                add(.screens, 10, "Your typical bedtime over the last \(recent.count) nights was \(Fmt.clock(med % 1440)), after 12:30 AM.")
            }
        } else {
            note = "Only \(Fmt.plural(recent.count, "usable night")) in the last two weeks, so your history isn't used yet. Suggestions are based on what you told us."
        }

        for e in experiments where !e.status.isRunning {
            if e.decision == .continueRoutine {
                add(e.kind, -100, "You're already continuing this routine.")
            } else {
                let when = Fmt.shortDate(e.startDay)
                let what = e.result.map { $0.category.title.lowercased() } ?? "stopped early"
                add(e.kind, -40, "You tried this from \(when) (\(what)).")
            }
        }

        let running = Set(experiments.filter { $0.status.isRunning }.map(\.kind))
        let ranked = libraryOrder.enumerated()
            .filter { !running.contains($0.element) }
            .sorted { a, b in
                let sa = score[a.element, default: 0], sb = score[b.element, default: 0]
                return sa != sb ? sa > sb : a.offset < b.offset
            }
            .map { k in
                Recommendation(kind: k.element, score: score[k.element, default: 0],
                               reasons: reasons[k.element] ?? ["No specific rule applied. A simple, general starting point."])
            }
        return RecommendationSet(ranked: ranked, note: note)
    }

    /// Minutes after noon-to-noon midnight, so 11 PM = 1380 and 1 AM = 1500 (keeps late nights ordered).
    static func bedtimeMinutes(_ d: Date) -> Int {
        let m = NightWindow.clockMinutes(d)
        return m < 12 * 60 ? m + 1440 : m
    }

    static func standardDeviation(_ v: [Int]) -> Double {
        guard v.count > 1 else { return 0 }
        let mean = Double(v.reduce(0, +)) / Double(v.count)
        return (v.map { pow(Double($0) - mean, 2) }.reduce(0, +) / Double(v.count)).squareRoot()
    }

    static func median(_ v: [Int]) -> Int? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

// MARK: - Trends

/// A summary that can always be traced back to its dates, sources and sample size.
struct TracedAverage: Equatable {
    var minutes: Int
    var nights: Int
    var from: Day
    var to: Day
    var sources: [String: Int]

    var trace: String { Insights.trace(nights: nights, from: from, to: to, sources: sources) }
}

struct BedtimeRange: Equatable {
    var typical: Int          // minutes after midnight
    var earlyQuartile: Int
    var lateQuartile: Int
    var nights: Int
    var from: Day
    var to: Day
}

struct RestedShare: Equatable {
    var rested: Int
    var total: Int
    var from: Day
    var to: Day
}

struct SleepTrends: Equatable {
    var last30: TracedAverage?
    var last7: TracedAverage?
    var previous7: TracedAverage?
    var bedtimes: BedtimeRange?
    var rested14: RestedShare?
}

struct PersistentDifficulty: Equatable {
    var reason: String
}

enum Insights {
    static func trace(nights: Int, from: Day, to: Day, sources: [String: Int]) -> String {
        let src = sources.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        return "\(Fmt.plural(nights, "night")) · \(Fmt.shortDate(from)) – \(Fmt.shortDate(to))" + (src.isEmpty ? "" : " · \(src)")
    }

    /// Average of usable nights whose wake day is in `from...to`. `nil` below `minimum` nights.
    static func average(nights: [Night], from: Day, to: Day, rules: ComparisonRules, minimum: Int) -> TracedAverage? {
        let used = nights.filter { $0.wakeDay >= from && $0.wakeDay <= to && ResultEngine.isUsable($0, rules: rules) }
        guard used.count >= max(1, minimum), let avg = ResultEngine.average(used.map(\.durationMinutes)) else { return nil }
        return TracedAverage(minutes: avg, nights: used.count, from: from, to: to, sources: ResultEngine.sourceCounts(used))
    }

    static func trends(nights: [Night], checkIns: [String: RestedLevel], rules: ComparisonRules, today: Day) -> SleepTrends {
        var t = SleepTrends()
        t.last30 = average(nights: nights, from: today - 29, to: today, rules: rules, minimum: 3)
        t.last7 = average(nights: nights, from: today - 6, to: today, rules: rules, minimum: 3)
        t.previous7 = average(nights: nights, from: today - 13, to: today - 7, rules: rules, minimum: 3)

        let recent = nights.filter { $0.wakeDay > today - 30 && $0.wakeDay <= today && ResultEngine.isUsable($0, rules: rules) }
        if recent.count >= 5 {
            let beds = recent.map { Recommender.bedtimeMinutes($0.bedtime) }.sorted()
            let q = { (p: Double) in beds[min(beds.count - 1, Int((Double(beds.count - 1) * p).rounded()))] }
            t.bedtimes = BedtimeRange(typical: q(0.5) % 1440, earlyQuartile: q(0.25) % 1440, lateQuartile: q(0.75) % 1440,
                                      nights: recent.count, from: today - 29, to: today)
        }

        var rested = 0, total = 0
        var d = today - 13
        while d <= today {
            if let c = checkIns[d.key] { total += 1; if c == .rested { rested += 1 } }
            d = d + 1
        }
        if total > 0 { t.rested14 = RestedShare(rested: rested, total: total, from: today - 13, to: today) }
        return t
    }

    /// Gentle guidance trigger: most recent mornings tired, or very short recorded sleep, over two weeks.
    /// Never shown from fewer than 10 records.
    static func persistentDifficulty(nights: [Night], checkIns: [String: RestedLevel], rules: ComparisonRules, today: Day) -> PersistentDifficulty? {
        var tired = 0, total = 0
        var d = today - 13
        while d <= today {
            if let c = checkIns[d.key] { total += 1; if c == .tired { tired += 1 } }
            d = d + 1
        }
        if total >= 10 && Double(tired) / Double(total) >= 0.7 {
            return PersistentDifficulty(reason: "You felt tired on \(tired) of your last \(total) morning check-ins.")
        }
        if let avg = average(nights: nights, from: today - 13, to: today, rules: rules, minimum: 10), avg.minutes < 5 * 60 {
            return PersistentDifficulty(reason: "Your recorded sleep averaged \(Fmt.duration(avg.minutes)) over \(Fmt.plural(avg.nights, "night")).")
        }
        return nil
    }
}
