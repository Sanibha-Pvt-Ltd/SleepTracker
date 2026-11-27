import Foundation

/// Demonstration scenarios. Everything generated here has `source == .sample` and is labelled
/// "Demo data" wherever it appears. Deterministic: the same scenario always yields the same numbers.
enum DemoScenario: String, CaseIterable, Identifiable {
    case newUser, inProgress, completed
    var id: String { rawValue }

    var title: String {
        switch self {
        case .newUser: "New user"
        case .inProgress: "Experiment in progress"
        case .completed: "Completed experiment"
        }
    }

    var detail: String {
        switch self {
        case .newUser: "Starts onboarding with no history, so a baseline collection period begins."
        case .inProgress: "Caffeine cutoff, night 3 of 7, with demo nights and check-ins."
        case .completed: "A wind-down experiment ready to review, plus three past results (promising, unclear, not enough data) in Insights."
        }
    }
}

enum SampleData {
    // MARK: Deterministic randomness

    static func unit(_ a: Int, _ b: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: a &* 7919 &+ b &* 104_729 &+ 12_345)
        x = (x ^ (x >> 30)) &* 0xbf58_476d_1ce4_e5b9
        x = (x ^ (x >> 27)) &* 0x94d0_49bb_1331_11eb
        x ^= x >> 31
        return Double(x >> 11) / Double(1 << 53)
    }

    // MARK: Nights

    static func night(wakeDay: Day, offset: Int, duration: Int) -> Night {
        let wakeMinute = 6 * 60 + 30 + Int(unit(offset, 1) * 60)
        let wake = wakeDay.at(minutes: wakeMinute)
        let inBed = duration + 15 + Int(unit(offset, 8) * 30)
        let bed = wake.addingTimeInterval(-Double(inBed) * 60)
        var n = Night(bedtime: bed, wakeTime: wake, source: .sample)
        n.asleepMinutes = duration
        if unit(offset, 2) < 0.6 {
            n.awakenings = Int(unit(offset, 3) * 4)
        }
        return n
    }

    // MARK: Scenarios

    struct Built {
        var nights: [Night] = []
        var checkIns: [String: RestedLevel] = [:]
        var experiments: [Experiment] = []
        var observations: [SavedObservation] = []
        var concern: Concern?
    }

    static func build(_ scenario: DemoScenario, rules: ComparisonRules, today: Day) -> Built {
        switch scenario {
        case .newUser:
            return Built()

        case .inProgress:
            var b = series(range: -40...0, today: today, mean: { $0 >= -1 ? 425 : 385 }, rested: { $0 >= -1 ? 0.6 : 0.4 })
            b.concern = .tiredInMorning
            var e = experiment(.caffeine, 14 * 60, start: -2, built: b, rules: rules, today: today, adherence: [.yes, .notSure])
            e.recommendationReasons = ["You said “feeling tired in the morning” bothers you most, and this habit is often linked to it."]
            b.experiments = [e]
            return b

        case .completed:
            var b = series(range: -80...0, today: today,
                           mean: { o in
                               if (-60 ... -54).contains(o) { return 432 }       // bedtime: longer, more rested
                               if (-38 ... -32).contains(o) { return 428 }       // screens: longer, fewer rested
                               if (-6 ... 0).contains(o) { return 418 }          // wind-down: ready to review
                               return 386
                           },
                           rested: { o in
                               if (-60 ... -54).contains(o) { return 0.75 }
                               if (-38 ... -32).contains(o) { return 0.15 }
                               if (-6 ... 0).contains(o) { return 0.6 }
                               return 0.42
                           },
                           skip: { o in (-20 ... -14).contains(o) && ![-20, -17].contains(o) })   // bedroom: gaps
            b.concern = .fallingAsleep
            let all = b
            func done(_ kind: ExperimentKind, _ target: Int, _ start: Int, _ yes: [Adherence?], _ decision: ExperimentDecision?) -> Experiment {
                var e = experiment(kind, target, start: start, built: all, rules: rules, today: today, adherence: yes)
                let end = (today + start) + 7
                e.status = .completed
                e.endedDay = end
                e.decision = decision
                e.result = ResultEngine.evaluate(e, nights: all.nights, checkIns: all.checkIns, today: end)
                return e
            }
            let bedtime = done(.bedtime, 23 * 60, -61, [.yes, .yes, .yes, .no, .yes, .yes, .yes], .chooseAnother)
            let screens = done(.screens, 22 * 60, -39, [.yes, .notSure, .no, .yes, .yes, .yes, .yes], .chooseAnother)
            var bedroom = done(.bedroom, 0, -21, [.yes, nil, .no, .yes, nil, nil, .yes], .chooseAnother)
            bedroom.status = .stopped
            var ready = experiment(.windDown, 20, start: -7, built: all, rules: rules, today: today,
                                   adherence: [.yes, .yes, nil, .no, .yes, .notSure, .yes])
            ready.recommendationReasons = ["You said “taking a long time to fall asleep” bothers you most, and this habit is often linked to it."]
            b.experiments = [bedtime, screens, bedroom, ready]
            if let r = bedtime.result {
                b.observations = [SavedObservation(
                    savedAt: (today - 52).date, text: "Going to bed by 11 PM: recorded sleep was longer and I felt rested more often.",
                    experimentID: bedtime.id, experimentTitle: bedtime.planTitle,
                    baselineFrom: bedtime.baseline.fromDay, baselineTo: bedtime.baseline.toDay,
                    experimentFrom: r.fromDay, experimentTo: r.toDay,
                    baselineNights: bedtime.baseline.nightCount, experimentNights: r.validNights,
                    sources: r.sources, categoryRaw: r.category.rawValue)]
            }
            return b
        }
    }

    /// Nights + check-ins for wake offsets (days relative to today). Today's check-in is left blank.
    private static func series(range: ClosedRange<Int>, today: Day, mean: (Int) -> Int, rested: (Int) -> Double,
                               skip: (Int) -> Bool = { _ in false }) -> Built {
        var b = Built()
        for o in range {
            let day = today + o
            if skip(o) { continue }
            let dur = mean(o) + Int((unit(o, 5) - 0.5) * 70)
            b.nights.append(night(wakeDay: day, offset: o, duration: dur))
            if o != 0 && unit(o, 6) < 0.8 {
                let r = unit(o, 7), rate = rested(o)
                b.checkIns[day.key] = r < rate ? .rested : (r < rate + (1 - rate) * 0.6 ? .okay : .tired)
            }
        }
        return b
    }

    /// Uses the same baseline freezing as the real start path. `adherence[i]` answers evening i.
    private static func experiment(_ kind: ExperimentKind, _ target: Int, start: Int, built: Built,
                                   rules: ComparisonRules, today: Day, adherence: [Adherence?]) -> Experiment {
        let startDay = today + start
        var e = Experiment(kind: kind, target: target, startDay: startDay,
                           baseline: ResultEngine.makeBaseline(startDay: startDay, nights: built.nights, checkIns: built.checkIns, rules: rules),
                           rules: rules)
        e.includesSampleData = true
        for (i, a) in adherence.enumerated() {
            if let a { e.adherence[(startDay + i).key] = a }
        }
        return e
    }
}
