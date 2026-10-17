import Foundation

enum SlotState: Equatable {
    /// A valid recorded night counted toward the comparison.
    case recorded
    /// Evening has passed with no valid night.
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
    /// Today's evening, if the experiment is running tonight.
    var tonight: Day?
    var slots: [SlotState]
    var isReady: Bool
    var canFinishEarly: Bool

    var tonightIndex: Int? { tonight == nil ? nil : evenings.count }
    var slotCount: Int { slots.count }
}

/// Pure functions implementing the provisional comparison rules documented in `ComparisonRules`.
enum ResultEngine {

    // MARK: Lookups

    /// The night whose wake day is `wakeDay`, if it passes the validity rules.
    static func validNight(wakeDay: Day, nights: [Night], rules: ComparisonRules) -> Night? {
        nights.first {
            $0.wakeDay == wakeDay
                && $0.durationMinutes >= rules.minNightMinutes
                && $0.durationMinutes <= rules.maxNightMinutes
        }
    }

    // MARK: Baseline

    /// Freeze the baseline. Called once, when an experiment starts.
    static func makeBaseline(startDay: Day, nights: [Night], checkIns: [String: RestedLevel], rules: ComparisonRules) -> Baseline {
        let from = startDay - (rules.baselineWindowNights - 1)
        var durations: [Int] = []
        var feelings: [RestedLevel] = []
        var d = from
        while d <= startDay {
            if let n = validNight(wakeDay: d, nights: nights, rules: rules) { durations.append(n.durationMinutes) }
            if let c = checkIns[d.key] { feelings.append(c) }
            d = d + 1
        }
        return Baseline(fromDay: from, toDay: startDay, durations: durations, checkIns: feelings)
    }

    // MARK: Progress

    static func progress(_ e: Experiment, nights: [Night], today: Day) -> ExperimentProgress {
        let rules = e.rules
        var evenings: [Day] = []
        var d = e.startDay
        let last = e.endedDay.map { min($0, today) } ?? today
        while d <= last && evenings.count < rules.maxEvenings {
            if !isPaused(e, on: d) { evenings.append(d) }
            d = d + 1
        }
        let resolved = evenings.filter { $0 < today }
        let valid = resolved.filter { validNight(wakeDay: $0 + 1, nights: nights, rules: rules) != nil }
        let running = e.status == .active
        let tonight: Day? = (running && evenings.last == today) ? today : nil
        let ready = valid.count >= rules.targetValidNights || resolved.count >= rules.maxEvenings
        let tonightSlot = (tonight != nil && !ready) ? 1 : 0
        let count = valid.count >= rules.targetValidNights
            ? max(rules.targetValidNights, resolved.count)
            : max(rules.targetValidNights, min(rules.maxEvenings, resolved.count + tonightSlot))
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
        let early = !ready && resolved.count >= rules.targetValidNights && valid.count >= rules.minValidNights
        return ExperimentProgress(evenings: evenings, resolved: resolved, validCount: valid.count,
                                  tonight: tonight, slots: slots, isReady: ready, canFinishEarly: early)
    }

    static func isPaused(_ e: Experiment, on day: Day) -> Bool {
        e.pauses.contains { day >= $0.from && ($0.to.map { day < $0 } ?? true) }
    }

    // MARK: Result

    static func evaluate(_ e: Experiment, nights: [Night], checkIns: [String: RestedLevel], today: Day) -> ExperimentResult {
        let rules = e.rules
        let p = progress(e, nights: nights, today: today)
        var durations: [Int] = []
        var feelings: [RestedLevel] = []
        var yes = 0, no = 0, none = 0
        for evening in p.resolved {
            let wake = evening + 1
            if let n = validNight(wakeDay: wake, nights: nights, rules: rules) { durations.append(n.durationMinutes) }
            if let c = checkIns[wake.key] { feelings.append(c) }
            switch e.adherence[evening.key] {
            case .some(true): yes += 1
            case .some(false): no += 1
            case .none: none += 1
            }
        }
        let avg = durations.isEmpty ? nil : Int((Double(durations.reduce(0, +)) / Double(durations.count)).rounded())
        let base = e.baseline

        var outcome = Outcome.insufficient
        var durVerdict: DurationVerdict?
        var feelVerdict = FeelingVerdict.notEnoughCheckIns
        var diff: Int?
        var shareDiff: Int?

        let enough = durations.count >= rules.minValidNights && base.nightCount >= rules.minBaselineNights
        if enough, let a = avg, let b = base.averageMinutes {
            let dd = a - b
            diff = dd
            durVerdict = dd >= rules.similarMinutes ? .longer : (dd <= -rules.similarMinutes ? .shorter : .similar)
            if feelings.count >= rules.minCheckInsPerSide && base.checkIns.count >= rules.minCheckInsPerSide {
                let es = Double(feelings.filter { $0 == .rested }.count) / Double(feelings.count)
                let bs = Double(base.restedCount) / Double(base.checkIns.count)
                let pts = Int(((es - bs) * 100).rounded())
                shareDiff = pts
                feelVerdict = pts >= rules.restedSharePoints ? .moreRested : (pts <= -rules.restedSharePoints ? .fewerRested : .similar)
            }
            switch (durVerdict!, feelVerdict) {
            case (.longer, .fewerRested), (.shorter, .moreRested): outcome = .disagreement
            case (.longer, _): outcome = .longer
            case (.shorter, _): outcome = .shorter
            case (.similar, _): outcome = .similar
            }
        }

        return ExperimentResult(
            validNights: durations.count, resolvedEvenings: p.resolved.count, durations: durations,
            averageMinutes: avg, checkIns: feelings, adherenceYes: yes, adherenceNo: no,
            adherenceUnanswered: none, durationVerdict: durVerdict, feelingVerdict: feelVerdict,
            outcome: outcome, durationDiffMinutes: diff, restedShareDiffPoints: shareDiff,
            baselineNights: base.nightCount, finalizedOn: today)
    }
}
