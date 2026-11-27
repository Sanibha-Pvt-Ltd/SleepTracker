import Foundation

// MARK: - Apple Health records → nights

/// One Apple Health sleep-analysis record, reduced to what the app needs. Kept free of HealthKit types
/// so the mapping below is a plain function that can be tested without a device.
struct SleepSegment: Equatable {
    enum Kind: Equatable { case inBed, asleepUnspecified, core, deep, rem, awake }
    var start: Date
    var end: Date
    var kind: Kind
    /// The app or device that wrote the record (bundle identifier).
    var sourceID: String

    var isAsleep: Bool { kind == .asleepUnspecified || kind == .core || kind == .deep || kind == .rem }
    var minutes: Double { max(0, end.timeIntervalSince(start) / 60) }
}

enum HealthSleepMapper {
    /// Records further apart than this belong to different nights.
    static let sessionGap: TimeInterval = 2 * 3600
    /// Sessions shorter than this (e.g. naps) are ignored.
    static let minimumSessionMinutes = 60.0

    /// Groups records into nights (one per wake day).
    ///
    /// - Time asleep, stages, and awakenings come from a single source per night: the one that recorded
    ///   the most time asleep. Several apps writing the same night would otherwise be double-counted.
    /// - Bedtime/wake time come from "In bed" records when any exist, otherwise from the asleep records.
    /// - A night with only "In bed" records gets no time-asleep value; it is shown as a window.
    /// - Stages only appear when the source recorded Core/Deep/REM. Awakenings only when it recorded Awake.
    static func nights(from segments: [SleepSegment]) -> [Night] {
        let sorted = segments.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        var sessions: [[SleepSegment]] = []
        var sessionEnd = Date.distantPast
        for s in sorted {
            if sessions.isEmpty || s.start.timeIntervalSince(sessionEnd) > sessionGap {
                sessions.append([s])
            } else {
                sessions[sessions.count - 1].append(s)
            }
            sessionEnd = max(sessionEnd, s.end)
        }

        var byDay: [Day: Night] = [:]
        for session in sessions {
            guard let night = night(from: session) else { continue }
            if let existing = byDay[night.wakeDay], existing.windowMinutes >= night.windowMinutes { continue }
            byDay[night.wakeDay] = night
        }
        return byDay.values.sorted { $0.wakeTime < $1.wakeTime }
    }

    private static func night(from session: [SleepSegment]) -> Night? {
        let asleepBySource = Dictionary(grouping: session.filter(\.isAsleep), by: \.sourceID)
        let chosen = asleepBySource.max { a, b in
            let ma = unionMinutes(a.value), mb = unionMinutes(b.value)
            return ma == mb ? !a.key.hasPrefix("com.apple") && b.key.hasPrefix("com.apple") : ma < mb
        }
        let inBed = session.filter { $0.kind == .inBed }
        let windowSource = inBed.isEmpty ? (chosen?.value ?? []) : inBed
        guard let start = windowSource.map(\.start).min(), var end = windowSource.map(\.end).max() else { return nil }

        var night = Night(bedtime: start, wakeTime: end, source: .healthKit)
        if let (sourceID, asleep) = chosen {
            // An in-bed record that ends before the last asleep record would truncate the night.
            end = max(end, asleep.map(\.end).max() ?? end)
            night.wakeTime = end
            night.bedtime = min(start, asleep.map(\.start).min() ?? start)
            night.asleepMinutes = Int(unionMinutes(asleep).rounded())

            let fromSource = session.filter { $0.sourceID == sourceID }
            let awake = fromSource.filter { $0.kind == .awake }
            let core = fromSource.filter { $0.kind == .core }, deep = fromSource.filter { $0.kind == .deep }
            let rem = fromSource.filter { $0.kind == .rem }
            if !(core.isEmpty && deep.isEmpty && rem.isEmpty) {
                night.stages = SleepStages(coreMinutes: Int(unionMinutes(core).rounded()),
                                           deepMinutes: Int(unionMinutes(deep).rounded()),
                                           remMinutes: Int(unionMinutes(rem).rounded()),
                                           awakeMinutes: Int(unionMinutes(awake).rounded()))
            }
            if !awake.isEmpty, let firstAsleep = asleep.map(\.start).min(), let lastAsleep = asleep.map(\.end).max() {
                // Awake periods between falling asleep and the final wake-up.
                night.awakenings = awake.filter { $0.start >= firstAsleep && $0.end <= lastAsleep && $0.minutes >= 1 }.count
            }
        }
        guard Double(night.windowMinutes) >= minimumSessionMinutes else { return nil }
        return night
    }

    /// Total minutes covered, counting overlaps once.
    static func unionMinutes(_ segments: [SleepSegment]) -> Double {
        var total = 0.0
        var current: (Date, Date)?
        for s in segments.sorted(by: { $0.start < $1.start }) {
            if let c = current, s.start <= c.1 {
                current = (c.0, max(c.1, s.end))
            } else {
                if let c = current { total += c.1.timeIntervalSince(c.0) }
                current = (s.start, s.end)
            }
        }
        if let c = current { total += c.1.timeIntervalSince(c.0) }
        return total / 60
    }
}

// MARK: - Merging imported nights

struct MergeSummary: Equatable {
    var added = 0
    var updated = 0
    /// Nights skipped because a night the user entered, or a better-recorded one, already exists.
    var kept = 0
}

enum NightMerger {
    /// Higher wins. `nil` = never replaced automatically (the user entered or corrected it).
    static func rank(_ n: Night) -> Int? {
        if n.isCorrected || n.source == .manual { return nil }
        switch n.source {
        case .sample: return 0
        case .healthKit: return n.hasAsleepData ? 3 : 1
        case .microphone: return 2
        case .manual: return nil
        }
    }

    /// One night per morning. Rules:
    /// 1. Nights you typed in or corrected are never replaced (corrections keep the original values separately).
    /// 2. Demo nights are replaced by any real night.
    /// 3. Apple Health with time-asleep data > microphone sound estimate > Apple Health time-in-bed only.
    /// 4. A newer reading from the same source updates the old one.
    static func merge(_ incoming: [Night], into nights: inout [Night]) -> MergeSummary {
        var summary = MergeSummary()
        for var n in incoming {
            guard let newRank = rank(n) else { continue }
            if let i = nights.firstIndex(where: { $0.wakeDay == n.wakeDay }) {
                let old = nights[i]
                guard let oldRank = rank(old) else { summary.kept += 1; continue }
                if old.source == n.source || newRank > oldRank {
                    if old == withID(n, old.id) { continue }   // Nothing changed.
                    n.id = old.id
                    nights[i] = n
                    summary.updated += 1
                } else {
                    summary.kept += 1
                }
            } else {
                nights.append(n)
                summary.added += 1
            }
        }
        return summary
    }

    private static func withID(_ n: Night, _ id: UUID) -> Night { var c = n; c.id = id; return c }
}

// MARK: - Microphone sound → sleep estimate

/// Provisional heuristic. Sound is a rough proxy for movement and wakefulness, so the result is labelled
/// "Sound estimate" everywhere and never includes sleep stages.
struct SoundEstimatorRules: Equatable {
    /// A minute with at least this many sound events counts as "active".
    var activeEvents = 3
    /// Sleep starts at the first stretch of this many minutes with few active minutes…
    var settleMinutes = 15
    /// …"few" meaning at most this many.
    var settleMaxActive = 2
    /// An awake period is a run of at least this many minutes that are active or between active minutes.
    var awakeMinMinutes = 3
    /// Below this much estimated sleep, nothing is saved.
    var minimumAsleepMinutes = 30

    static let standard = SoundEstimatorRules()
}

struct SoundSleepEstimate: Equatable {
    /// Minute indexes from the start of recording.
    var sleepStartMinute: Int
    var sleepEndMinute: Int
    var awakeMinutes: Int
    var awakenings: Int
    var asleepMinutes: Int { max(0, sleepEndMinute - sleepStartMinute - awakeMinutes) }
}

enum SoundSleepEstimator {
    static func estimate(_ minutes: [Int], rules: SoundEstimatorRules = .standard) -> SoundSleepEstimate? {
        let n = minutes.count, w = rules.settleMinutes
        guard n >= w else { return nil }
        let active = minutes.map { $0 >= rules.activeEvents }
        func quiet(_ from: Int) -> Bool { active[from..<(from + w)].filter { $0 }.count <= rules.settleMaxActive }

        guard let firstQuiet = (0...(n - w)).first(where: quiet) else { return nil }
        let lastQuietStart = (firstQuiet...(n - w)).last(where: quiet) ?? firstQuiet
        // The settle window tolerates a few active minutes; don't count those at the edges as sleep.
        var onset = firstQuiet, end = lastQuietStart + w
        while onset < end && active[onset] { onset += 1 }
        while end > onset && active[end - 1] { end -= 1 }

        // Awake periods: runs of active minutes, bridging single quiet minutes between them.
        var awake = 0, bouts = 0, i = onset
        while i < end {
            guard active[i] else { i += 1; continue }
            var j = i
            while j + 1 < end && (active[j + 1] || (j + 2 < end && active[j + 2])) { j += 1 }
            let length = j - i + 1
            if length >= rules.awakeMinMinutes { awake += length; bouts += 1 }
            i = j + 1
        }
        let estimate = SoundSleepEstimate(sleepStartMinute: onset, sleepEndMinute: end, awakeMinutes: awake, awakenings: bouts)
        return estimate.asleepMinutes >= rules.minimumAsleepMinutes ? estimate : nil
    }

    /// Builds the night for a finished recording, or `nil` if no sleep could be estimated.
    static func night(startedAt: Date, endedAt: Date, minutes: [Int], rules: SoundEstimatorRules = .standard) -> Night? {
        guard let e = estimate(minutes, rules: rules) else { return nil }
        var night = Night(bedtime: startedAt, wakeTime: endedAt, source: .microphone)
        night.asleepMinutes = e.asleepMinutes
        night.awakenings = e.awakenings
        night.soundActivity = minutes
        night.estimatedSleepStart = startedAt.addingTimeInterval(Double(e.sleepStartMinute) * 60)
        night.estimatedSleepEnd = min(endedAt, startedAt.addingTimeInterval(Double(e.sleepEndMinute) * 60))
        return night
    }
}
