import Foundation

/// Demonstration scenarios. Everything generated here has `source == .sample` and is labelled
/// "Sample data" wherever it appears. Deterministic: the same scenario always yields the same numbers.
enum SampleScenario: String, CaseIterable, Identifiable {
    case empty, active, paused, resultReady, completed, insufficient
    var id: String { rawValue }

    var title: String {
        switch self {
        case .empty: "Empty"
        case .active: "Experiment in progress (night 3 of 7)"
        case .paused: "Experiment paused"
        case .resultReady: "Result ready"
        case .completed: "Completed results (longer, disagreement, similar)"
        case .insufficient: "Insufficient data"
        }
    }

    var detail: String {
        switch self {
        case .empty: "No nights and no experiments."
        case .active: "Caffeine cutoff, started 2 days ago, with sample nights."
        case .paused: "Screens-off experiment paused after 3 nights. Last night is missing."
        case .resultReady: "Seven valid nights recorded. Open Tonight to see the result."
        case .completed: "Three finished experiments. The free experiment is used, so starting another shows the Premium preview."
        case .insufficient: "Fourteen evenings passed, only three valid nights. Shows “Not enough nights to tell”."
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
        let bed = wake.addingTimeInterval(-Double(duration) * 60)
        var n = Night(bedtime: bed, wakeTime: wake, source: .sample)
        if unit(offset, 2) < 0.6 {
            let awakenings = Int(unit(offset, 3) * 4)
            let awake = awakenings * 8
            let deep = Int(Double(duration) * 0.14)
            let rem = Int(Double(duration) * 0.22)
            n.awakenings = awakenings
            n.stages = SleepStages(coreMinutes: max(0, duration - awake - deep - rem),
                                   deepMinutes: deep, remMinutes: rem, awakeMinutes: awake)
        }
        return n
    }

    /// Onboarding preview: ~3 weeks of sample nights ending this morning. No check-ins.
    static func previewNights(from: Day, to: Day) -> [Night] {
        var out: [Night] = []
        var d = from
        let today = Day.today
        while d <= to {
            let off = d.days(to: today) * -1
            out.append(night(wakeDay: d, offset: off, duration: 385 + Int((unit(off, 4) - 0.5) * 90)))
            d = d + 1
        }
        return out
    }

    // MARK: Scenarios

    struct Built {
        var nights: [Night] = []
        var checkIns: [String: RestedLevel] = [:]
        var experiments: [Experiment] = []
    }

    static func build(_ scenario: SampleScenario, rules: ComparisonRules, today: Day) -> Built {
        switch scenario {
        case .empty:
            return Built()

        case .active:
            var b = series(range: -40...0, today: today, mean: { $0 >= -1 ? 425 : 385 }, rested: { $0 >= -1 ? 0.6 : 0.4 })
            b.experiments = [experiment(.caffeine, 14 * 60, start: -2, built: b, rules: rules, today: today, adherence: [true, true])]
            return b

        case .paused:
            var b = series(range: -40...(-1), today: today, mean: { $0 >= -3 ? 405 : 385 }, rested: { _ in 0.4 })
            var e = experiment(.screens, 22 * 60, start: -4, built: b, rules: rules, today: today, adherence: [true, false, true])
            e.status = .paused
            e.pauses = [PauseSpan(from: today - 1, to: nil)]
            b.experiments = [e]
            return b

        case .resultReady:
            var b = series(range: -40...0, today: today, mean: { $0 >= -6 ? 440 : 385 }, rested: { $0 >= -6 ? 0.75 : 0.4 })
            b.experiments = [experiment(.windDown, 20, start: -7, built: b, rules: rules, today: today,
                                        adherence: [true, true, nil, false, true, true, true])]
            return b

        case .completed:
            var b = series(range: -75...0, today: today,
                           mean: { o in
                               if (-44 ... -38).contains(o) { return 430 }       // bedtime experiment
                               if (-21 ... -15).contains(o) { return 430 }       // screens experiment
                               if (-11 ... -5).contains(o) { return 410 }        // caffeine experiment
                               return 385
                           },
                           rested: { o in
                               if (-44 ... -38).contains(o) { return 0.7 }
                               if (-21 ... -15).contains(o) { return 0.2 }
                               if (-11 ... -5).contains(o) { return 0.45 }
                               return 0.45
                           })
            let all = b
            func done(_ kind: ExperimentKind, _ target: Int, _ start: Int, _ yes: [Bool?]) -> Experiment {
                var e = experiment(kind, target, start: start, built: all, rules: rules, today: today, adherence: yes)
                let end = (today + start) + 7
                e.status = .completed
                e.endedDay = end
                e.result = ResultEngine.evaluate(e, nights: all.nights, checkIns: all.checkIns, today: end)
                return e
            }
            b.experiments = [
                done(.bedtime, 23 * 60, -45, [true, true, true, false, true, true, true]),
                done(.screens, 22 * 60, -22, [true, true, false, true, true, true, true]),
                done(.caffeine, 14 * 60, -12, [true, true, true, true, nil, true, true]),
            ]
            return b

        case .insufficient:
            var b = series(range: -40...0, today: today, mean: { _ in 385 }, rested: { _ in 0.4 },
                           skip: { o in (-13 ... -1).contains(o) && ![-13, -9, -4].contains(o) })
            b.experiments = [experiment(.bedtime, 23 * 60, start: -14, built: b, rules: rules, today: today,
                                        adherence: [true, nil, false, true, nil, nil, true, nil, true])]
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
                                   rules: ComparisonRules, today: Day, adherence: [Bool?]) -> Experiment {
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
