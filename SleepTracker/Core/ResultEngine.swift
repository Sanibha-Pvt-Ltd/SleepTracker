import Foundation

enum SlotState: Equatable {
    /// A usable recorded night counted toward the comparison.
    case recorded
    /// Evening has passed with no usable night.
    case missing
    case tonight
    case upcoming
}

struct ExperimentProgress {
    /// Non-paused evenings from the start day through today (capped).
    var evenings: [Day]
    /// Evenings whose morning has arrived (evening < today).
    var resolved: [Day]
    var validCount: Int
    /// Evenings whose morning has a record of any kind (usable or not).
    var loggedCount: Int
    /// Today's evening, if the experiment is running tonight.
    var tonight: Day?
    var slots: [SlotState]
    var isReady: Bool
    var canFinishEarly: Bool
    var targetNights: Int

    /// 1-based night number for tonight ("Night 3 of 7"). `nil` once the planned nights are in.
    var tonightNumber: Int? { tonight == nil || isReady ? nil : resolved.count + 1 }
    /// Elapsed evenings with no record at all.
    var missingCount: Int { resolved.count - loggedCount }
    /// Logged, but outside the usable range, so not counted in the comparison.
    var unusableCount: Int { loggedCount - validCount }
}

/// Pure functions implementing the provisional comparison rules documented in `ComparisonRules`.
enum ResultEngine {

    // MARK: Lookups

    static func isUsable(_ n: Night, rules: ComparisonRules) -> Bool {
        n.durationMinutes >= rules.minNightMinutes && n.durationMinutes <= rules.maxNightMinutes
    }

    /// The night whose wake day is `wakeDay`, if it passes the validity rules. One night per morning,
    /// so nothing is counted twice.
    static func validNight(wakeDay: Day, nights: [Night], rules: ComparisonRules) -> Night? {
        nights.first { $0.wakeDay == wakeDay && isUsable($0, rules: rules) }
    }

    static func sourceCounts(_ nights: [Night]) -> [String: Int] {
        var out: [String: Int] = [:]
        for n in nights { out[n.recordKind.label, default: 0] += 1 }
        return out
    }

    static func average(_ values: [Int]) -> Int? {
        values.isEmpty ? nil : Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }

    // MARK: Baseline

    /// Freeze the baseline. Called once, when an experiment starts.
    static func makeBaseline(startDay: Day, nights: [Night], checkIns: [String: RestedLevel], rules: ComparisonRules) -> Baseline {
        let from = startDay - (rules.baselineWindowNights - 1)
        var used: [Night] = []
        var feelings: [RestedLevel] = []
        var d = from
        while d <= startDay {
            if let n = validNight(wakeDay: d, nights: nights, rules: rules) { used.append(n) }
            if let c = checkIns[d.key] { feelings.append(c) }
            d = d + 1
        }
        return Baseline(fromDay: from, toDay: startDay, durations: used.map(\.durationMinutes),
                        checkIns: feelings, sources: sourceCounts(used))
    }

    // MARK: Progress

    static func progress(_ e: Experiment, nights: [Night], today: Day) -> ExperimentProgress {
        let rules = e.rules
        var evenings: [Day] = []
        var d = e.startDay
        let last = e.endedDay.map { min($0, today) } ?? today
        while d <= last && evenings.count < e.maxEvenings {
            if !isPaused(e, on: d) { evenings.append(d) }
            d = d + 1
        }
        let resolved = evenings.filter { $0 < today }
        let valid = resolved.filter { validNight(wakeDay: $0 + 1, nights: nights, rules: rules) != nil }
        let logged = resolved.filter { evening in nights.contains { $0.wakeDay == evening + 1 } }
        let tonight: Day? = (e.status == .active && evenings.last == today) ? today : nil
        let ready = valid.count >= e.targetNights || resolved.count >= e.maxEvenings
        let tonightSlot = (tonight != nil && !ready) ? 1 : 0
        let count = valid.count >= e.targetNights
            ? max(e.targetNights, resolved.count)
            : max(e.targetNights, min(e.maxEvenings, resolved.count + tonightSlot))
        var slots: [SlotState] = []
        for i in 0..<count {
            if i < resolved.count {
                let ok = validNight(wakeDay: resolved[i] + 1, nights: nights, rules: rules) != nil
                slots.append(ok ? .recorded : .missing)
            } else if i == resolved.count && tonightSlot == 1 {
                slots.append(.tonight)
            } else {
                slots.append(.upcoming)
            }
        }
        let early = !ready && resolved.count >= e.targetNights && valid.count >= rules.minValidNights
        return ExperimentProgress(evenings: evenings, resolved: resolved, validCount: valid.count, loggedCount: logged.count,
                                  tonight: tonight, slots: slots, isReady: ready, canFinishEarly: early,
                                  targetNights: e.targetNights)
    }

    static func isPaused(_ e: Experiment, on day: Day) -> Bool {
        e.pauses.contains { day >= $0.from && ($0.to.map { day < $0 } ?? true) }
    }

    // MARK: Result

    static func evaluate(_ e: Experiment, nights: [Night], checkIns: [String: RestedLevel], today: Day) -> ExperimentResult {
        let rules = e.rules
        let p = progress(e, nights: nights, today: today)
        var used: [Night] = []
        var feelings: [RestedLevel] = []
        var missing: [Day] = []
        var yes = 0, no = 0, notSure = 0, none = 0
        for evening in p.resolved {
            let wake = evening + 1
            if let n = validNight(wakeDay: wake, nights: nights, rules: rules) { used.append(n) } else { missing.append(evening) }
            if let c = checkIns[wake.key] { feelings.append(c) }
            switch e.adherence[evening.key] {
            case .yes: yes += 1
            case .no: no += 1
            case .notSure: notSure += 1
            case nil: none += 1
            }
        }
        let durations = used.map(\.durationMinutes)
        let avg = average(durations)
        let base = e.baseline

        var outcome = Outcome.insufficient
        var durVerdict: DurationVerdict?
        var feelVerdict = FeelingVerdict.notEnoughCheckIns
        var diff: Int?
        var shareDiff: Int?

        if feelings.count >= rules.minCheckInsPerSide && base.checkIns.count >= rules.minCheckInsPerSide {
            let es = Double(feelings.filter { $0 == .rested }.count) / Double(feelings.count)
            let bs = Double(base.restedCount) / Double(base.checkIns.count)
            let pts = Int(((es - bs) * 100).rounded())
            shareDiff = pts
            feelVerdict = pts >= rules.restedSharePoints ? .moreRested : (pts <= -rules.restedSharePoints ? .fewerRested : .similar)
        }

        let enough = durations.count >= rules.minValidNights && base.nightCount >= rules.minBaselineNights
        if enough, let a = avg, let b = base.averageMinutes {
            let dd = a - b
            diff = dd
            let dv: DurationVerdict = dd >= rules.similarMinutes ? .longer : (dd <= -rules.similarMinutes ? .shorter : .similar)
            durVerdict = dv
            switch (dv, feelVerdict) {
            case (.longer, .fewerRested), (.shorter, .moreRested): outcome = .disagreement
            case (.longer, _): outcome = .longer
            case (.shorter, _): outcome = .shorter
            case (.similar, _): outcome = .similar
            }
        }

        return ExperimentResult(
            fromDay: p.evenings.first ?? e.startDay, toDay: p.resolved.last ?? e.startDay,
            validNights: durations.count, resolvedEvenings: p.resolved.count, loggedNights: p.loggedCount, durations: durations,
            averageMinutes: avg, checkIns: feelings, adherenceYes: yes, adherenceNo: no,
            adherenceNotSure: notSure, adherenceUnanswered: none, missingEvenings: missing,
            sources: sourceCounts(used), durationVerdict: durVerdict, feelingVerdict: feelVerdict,
            outcome: outcome, durationDiffMinutes: diff, restedShareDiffPoints: shareDiff,
            baselineNights: base.nightCount, finalizedOn: today)
    }

    // MARK: Copy

    /// The headline sentence for a result. Never claims causation.
    static func headline(_ r: ExperimentResult) -> String {
        switch r.outcome {
        case .insufficient:
            return "There aren't enough usable nights to compare yet."
        case .similar:
            return "Your recorded sleep was about the same during this experiment."
        case .longer, .shorter, .disagreement:
            guard let d = r.durationDiffMinutes else { return "There aren't enough usable nights to compare yet." }
            if abs(d) < 1 { return "Your recorded sleep was about the same during this experiment." }
            return "Your recorded sleep averaged \(Fmt.magnitude(d)) \(d > 0 ? "longer" : "shorter") during this experiment."
        }
    }

    static let causationCaveat = "Other changes could also explain the difference."

    /// The restfulness sentence, kept separate from duration.
    static func restfulnessLine(_ r: ExperimentResult, baseline: Baseline) -> String {
        let exp = "\(r.restedCount) of \(r.checkIns.count) check-ins rested during the experiment"
        let base = "\(baseline.restedCount) of \(baseline.checkIns.count) before"
        switch r.feelingVerdict {
        case .notEnoughCheckIns: return "Too few morning check-ins to compare restfulness (\(exp); \(base))."
        case .moreRested: return "You reported feeling rested more often: \(exp), \(base)."
        case .fewerRested: return "You reported feeling rested less often: \(exp), \(base)."
        case .similar: return "Feeling rested was about as common: \(exp), \(base)."
        }
    }
}
