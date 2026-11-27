import Foundation
import os

// MARK: - Sleep stage rule engine (phone-only rules; not clinically validated)
//
// Turns per-minute phone measurements into one of: Awake, Light, Deep, REM, Stage unavailable, No data.
//
// Nothing here has been compared with a sleep study. The Deep and REM rules test two *hypotheses* from the breathing
// literature, they are not established signatures of those stages:
//   * Deep hypothesis: long stretches of very regular breathing with no observed activity.
//   * REM hypothesis: reliably detected but variable breathing, still with no observed activity, after sleep has been
//     established for a while.
// Light needs its own positive evidence (detected, moderately regular breathing, sustained, no activity). Anything that
// fits no rule, or fits conflicting ones, is "Stage unavailable" — never Light by default.
//
// Inputs are only measurements the phone actually made (see `SleepMinute`): breath events and their interval
// variability (`BreathEventDetector`, which does not assume regularity), the rhythm strength (`BreathingDetector`),
// coverage of detected breaths, sound/movement events, speech, phone motion, audio quality, and recent context. A minute
// where breaths were not reliably detected has no interval variability at all, so failed detection can never become REM.
//
// Known failure cases (documented, not solved — see tests and docs/phone-observations.md):
//   * A machine that cycles its noise at a breathing pace (CPAP, oscillating fan) looks like very regular breathing and
//     can be labelled Deep. A machine with irregular bursts can look like REM.
//   * A bed partner's or pet's breathing is indistinguishable from the user's.
//   * Lying awake perfectly still with calm, regular breathing can be labelled Light or Deep.
//   * Snoring changes breathing sounds; heavy snoring can make breaths look regular.
//   * Long exhales can be counted as extra breaths, inflating variability (possible false REM).

nonisolated enum RuleSleepStage: String, Codable, CaseIterable, Sendable {
    case awake, light, deep, rem, unavailable, noData

    var label: String {
        switch self {
        case .awake: "Awake"
        case .light: "Light"
        case .deep: "Deep"
        case .rem: "REM"
        case .unavailable: "Stage unavailable"
        case .noData: "No data"
        }
    }

    /// Chart row; unavailable and no-data are drawn too, so gaps stay visible.
    var row: Double {
        switch self {
        case .awake: 5
        case .rem: 4
        case .light: 3
        case .deep: 2
        case .unavailable: 1
        case .noData: 0
        }
    }
}

/// Every threshold is provisional, chosen from synthetic tests and the hypotheses above, not fitted to any sleep data.
nonisolated struct SleepStageRuleConfig: Codable, Equatable, Sendable {
    var version = "stage-rules-v2"

    // Awake (S1): observed activity that is sustained. Speech alone in one minute is not enough (TV, partner).
    /// Another activity minute must lie within this many minutes.
    var awakeContextMinutes = 2

    // Breath evidence (gate for any sleep stage)
    /// Breaths per minute accepted as plausible resting breathing.
    var breathRateMin: Float = 8
    var breathRateMax: Float = 27
    /// No activity minute (speech, movement events, phone motion) within this many minutes.
    var quietContextMinutes = 3
    /// Breath-evidence stretches shorter than this are not treated as sleep at all.
    var minSleepStretchMinutes = 10
    /// Non-evidence minutes (quiet, no activity) that may sit inside a stretch without breaking it. They stay unavailable.
    var maxBridgeMinutes = 1

    // Deep hypothesis (S2): very regular breathing, sustained, nothing happening around it.
    var deepMaxIntervalCV: Float = 0.08
    /// The rhythm must also be found by the autocorrelation detector, at least this strong.
    var deepMinPeriodicity: Float = 0.6
    var deepMinRunMinutes = 10
    /// No sound events at all within this many minutes.
    var deepQuietSoundMinutes = 5

    // REM hypothesis (S3): variable breathing that is reliably detected, still no activity, sleep established before.
    var remMinIntervalCV: Float = 0.20
    /// Stricter detection quality than for other stages, so that noise cannot pose as variability.
    var remMinCoverage: Float = 0.8
    var remMinContrast: Float = 6
    var remMinRunMinutes = 5
    /// At least this many breath-evidence minutes in the preceding `remLookbackMinutes`.
    var remPriorSleepMinutes = 30
    var remLookbackMinutes = 90

    // Light (S4): detected, moderately regular breathing, sustained.
    var lightMinIntervalCV: Float = 0.08
    var lightMaxIntervalCV: Float = 0.18
    var lightMinRunMinutes = 5

    // Physiological plausibility gates (v2). They only ever REMOVE a stage that sleep physiology does not allow; they
    // never create one and never rescale totals. Sources and reasoning: docs/sleep-science.md.
    /// N3 ("deep") is concentrated in the first third of the night and fades; allow Deep only this long after onset.
    var deepMaxMinutesAfterOnset = 240
    /// A single N3 episode lasts roughly 20-40 min; a "very regular" run longer than this is not N3.
    var deepMaxRunMinutes = 60
    /// N3 is 15% +/- 15% (SD) of sleep in adults; a night whose Deep would exceed this share of sleep time is rejected.
    var deepMaxShareOfSleep: Float = 0.40
    /// REM latency is normally 70-120 min after sleep onset; REM earlier than this is not accepted from breathing alone.
    var remMinMinutesAfterOnset = 60
    /// REM episodes last about 10-60 min.
    var remMaxRunMinutes = 60
    /// REM is about 17-25% of sleep; reject a night whose REM would exceed this share.
    var remMaxShareOfSleep: Float = 0.40
    /// NREM cycles last 70-120 min and contain deeper sleep and REM; an unchanging "light" run longer than this is more
    /// likely a steady sound source than a sleeper.
    var lightMaxRunMinutes = 120
}

/// One timestamped output with everything that produced it.
nonisolated struct StageOutput: Codable, Equatable, Sendable {
    var minute: Int
    var start: Date
    var end: Date
    var stage: RuleSleepStage
    /// Identifier of the rule that decided (S0...S9 plus a suffix).
    var ruleID: String
    var reason: String
    /// Measurements behind the decision (name -> value), only those that exist for this minute.
    var measurements: [String: Double]
    /// Inputs the rules wanted but this minute does not have.
    var missingInputs: [String]
    var engineVersion: String
}

nonisolated enum SleepStageRuleEngine {
    static func analyze(bins input: [SleepMinute], start: Date, config c: SleepStageRuleConfig = SleepStageRuleConfig()) -> [StageOutput] {
        // Breath measurement per minute: where the phone's motion showed breathing, that (fan-independent) measurement
        // replaces the audio one; everywhere else the audio measurement is used unchanged.
        let sanitisedBins = input.map(SleepAnalyzer.sanitised)
        let fromMotion = sanitisedBins.map(Self.hasMotionBreathing)
        let bins = zip(sanitisedBins, fromMotion).map { $1 ? Self.withMotionBreathing($0) : $0 }
        let obs = SleepRuleEngine.analyze(bins: bins, start: start).observations   // shared quality/activity layer
        let n = bins.count
        var out: [StageOutput] = (0..<n).map { i in
            StageOutput(minute: i, start: obs[i].start, end: obs[i].end, stage: .unavailable, ruleID: "S9", reason: "",
                        measurements: measurements(bins[i], obs[i]), missingInputs: missing(bins[i], obs[i]),
                        engineVersion: c.version)
        }
        for i in 0..<n where fromMotion[i] { out[i].measurements["breathSourceMotion"] = 1 }
        func set(_ i: Int, _ stage: RuleSleepStage, _ rule: String, _ reason: String) {
            let tagged = fromMotion[i] && (stage == .deep || stage == .light || stage == .rem) ? reason + " [breathing measured from phone motion]" : reason
            out[i].stage = stage; out[i].ruleID = rule; out[i].reason = tagged
        }
        let isActivity = obs.map { $0.activity == .activity }

        // S0: no usable audio.
        for i in 0..<n where obs[i].audio == .missing {
            set(i, .noData, "S0", "No usable audio.")
        }

        // S1: Awake = activity that is sustained (another activity minute nearby).
        for i in 0..<n where isActivity[i] {
            let lo = max(0, i - c.awakeContextMinutes), hi = min(n - 1, i + c.awakeContextMinutes)
            if (lo...hi).contains(where: { $0 != i && isActivity[$0] }) {
                set(i, .awake, "S1.awake", "Sustained observed activity (speech, movement events or phone motion) in this and a nearby minute.")
            } else {
                set(i, .unavailable, "S9.brief-activity", "A single minute of activity: not enough for Awake, rules out a sleep stage.")
            }
        }

        // Breath evidence: reliably detected breaths at a plausible rate, good audio, no activity nearby.
        func breathEvidence(_ i: Int) -> Bool {
            let b = bins[i], o = obs[i]
            guard o.audio == .ok, !isActivity[i], b.breathEventStatus == BreathEventDetector.Status.detected.rawValue,
                  let mean = b.breathIntervalMean, mean > 0, b.breathIntervalCV != nil else { return false }
            let rate = 60 / mean
            guard rate >= c.breathRateMin, rate <= c.breathRateMax else { return false }
            let lo = max(0, i - c.quietContextMinutes), hi = min(n - 1, i + c.quietContextMinutes)
            return !(lo...hi).contains { isActivity[$0] }
        }
        let ev = (0..<n).map(breathEvidence)

        // Sleep stretches: evidence minutes, bridging at most `maxBridgeMinutes` quiet non-evidence minutes.
        var inStretch = [Bool](repeating: false, count: n)
        var i = 0
        while i < n {
            guard ev[i] else { i += 1; continue }
            var j = i, last = i, gap = 0
            while j + 1 < n {
                let k = j + 1
                if ev[k] { last = k; gap = 0; j = k; continue }
                if obs[k].audio == .ok && !isActivity[k] && gap < c.maxBridgeMinutes { gap += 1; j = k; continue }
                break
            }
            let evidenceCount = (i...last).filter { ev[$0] }.count
            if evidenceCount >= c.minSleepStretchMinutes { for k in i...last { inStretch[k] = true } }
            i = last + 1
        }
        /// Estimated sleep onset: the first minute of the first sleep stretch (>= `minSleepStretchMinutes` of breath evidence).
        let onset = inStretch.firstIndex(of: true)

        // Per-minute candidates inside stretches.
        enum Cand { case deep, light, rem, none }
        func soundNearby(_ k: Int, _ radius: Int) -> Bool {
            (max(0, k - radius)...min(n - 1, k + radius)).contains { obs[$0].activity == .soundOnly }
        }
        let cands: [Cand] = (0..<n).map { k in
            guard inStretch[k], ev[k], let cv = bins[k].breathIntervalCV else { return .none }
            if cv <= c.deepMaxIntervalCV, (bins[k].breathingPeriodicity ?? 0) >= c.deepMinPeriodicity,
               !soundNearby(k, c.deepQuietSoundMinutes) { return .deep }
            if cv >= c.remMinIntervalCV, (bins[k].breathCoverage ?? 0) >= c.remMinCoverage,
               (bins[k].breathContrast ?? 0) >= c.remMinContrast { return .rem }
            if cv > c.lightMinIntervalCV && cv <= c.lightMaxIntervalCV { return .light }
            return .none
        }
        // REM context: enough breath evidence earlier in the night.
        func priorSleep(_ k: Int) -> Int { (max(0, k - c.remLookbackMinutes)..<k).filter { ev[$0] }.count }

        // Runs: a stage is given only to complete runs of its candidates that are long enough.
        var k = 0
        while k < n {
            let cand = cands[k]
            var e = k
            while e + 1 < n, cands[e + 1] == cand { e += 1 }
            let len = e - k + 1
            switch cand {
            case .deep where len >= c.deepMinRunMinutes && len > c.deepMaxRunMinutes:
                for m in k...e { set(m, .unavailable, "S8.implausible-deep-run", "Very regular breathing for \(len) min. A deep-sleep (N3) episode lasts roughly 20–40 min (limit \(c.deepMaxRunMinutes)); a steady source such as a fan or machine is more likely. Not staged.") }
            case .deep where len >= c.deepMinRunMinutes && onset.map({ k - $0 > c.deepMaxMinutesAfterOnset }) ?? true:
                for m in k...e { set(m, .unavailable, "S8.deep-too-late", "Very regular breathing more than \(c.deepMaxMinutesAfterOnset / 60) h after sleep onset: deep sleep is concentrated in the first part of the night. Not staged as Deep.") }
            case .deep where len >= c.deepMinRunMinutes:
                for m in k...e { set(m, .deep, "S2.deep", "\(len) min of very regular breathing (interval variation ≤ \(pct(c.deepMaxIntervalCV)), rhythm strength ≥ \(c.deepMinPeriodicity)) with no activity or sound events nearby.") }
            case .rem where len >= c.remMinRunMinutes && len > c.remMaxRunMinutes:
                for m in k...e { set(m, .unavailable, "S8.implausible-rem-run", "Variable breathing for \(len) min exceeds a REM episode (about 10–60 min, limit \(c.remMaxRunMinutes)). Not staged.") }
            case .rem where len >= c.remMinRunMinutes && onset.map({ k - $0 < c.remMinMinutesAfterOnset }) ?? true:
                for m in k...e { set(m, .unavailable, "S8.rem-too-early", "Variable breathing less than \(c.remMinMinutesAfterOnset) min after sleep onset: REM normally starts 70–120 min after falling asleep. Not staged as REM.") }
            case .rem where len >= c.remMinRunMinutes && priorSleep(k) >= c.remPriorSleepMinutes:
                for m in k...e { set(m, .rem, "S3.rem", "\(len) min of reliably detected but variable breathing (interval variation ≥ \(pct(c.remMinIntervalCV))) with no activity, after \(priorSleep(k)) min of breath evidence in the previous \(c.remLookbackMinutes) min.") }
            case .light where len >= c.lightMinRunMinutes && len > c.lightMaxRunMinutes:
                for m in k...e { set(m, .unavailable, "S8.implausible-light-run", "Unchanging moderately regular breathing for \(len) min exceeds a sleep cycle (70–120 min, limit \(c.lightMaxRunMinutes)). A steady sound source is more likely. Not staged.") }
            case .light where len >= c.lightMinRunMinutes:
                for m in k...e { set(m, .light, "S4.light", "\(len) min of detected, moderately regular breathing (interval variation \(pct(c.lightMinIntervalCV))–\(pct(c.lightMaxIntervalCV))) with no activity.") }
            case .deep:
                for m in k...e { set(m, .unavailable, "S9.deep-too-short", "Very regular breathing for only \(len) min (Deep needs \(c.deepMinRunMinutes)).") }
            case .rem:
                let prior = priorSleep(k)
                for m in k...e {
                    set(m, .unavailable, "S9.rem-not-supported", len < c.remMinRunMinutes
                        ? "Variable breathing for only \(len) min (REM needs \(c.remMinRunMinutes))."
                        : "Variable breathing, but only \(prior) min of earlier breath evidence (REM needs \(c.remPriorSleepMinutes)).")
                }
            case .light:
                for m in k...e { set(m, .unavailable, "S9.light-too-short", "Moderately regular breathing for only \(len) min (Light needs \(c.lightMinRunMinutes)).") }
            case .none:
                break
            }
            k = e + 1
        }

        // Share gates: a night whose Deep or REM would exceed what any healthy adult shows is not breathing-driven.
        let sleepMinutes = inStretch.filter { $0 }.count
        for (stage, share, rule, label) in [(RuleSleepStage.deep, c.deepMaxShareOfSleep, "S8.implausible-deep-share", "Deep"),
                                            (.rem, c.remMaxShareOfSleep, "S8.implausible-rem-share", "REM")] {
            let count = out.filter { $0.stage == stage }.count
            if sleepMinutes > 0, Float(count) > share * Float(sleepMinutes) {
                for m in 0..<n where out[m].stage == stage {
                    set(m, .unavailable, rule, "\(label) would cover \(count) of \(sleepMinutes) sleep minutes (\(Int((Float(count) / Float(sleepMinutes) * 100).rounded()))%), above the \(Int(share * 100))% any healthy adult shows. The signal is probably not your breathing alone. Not staged.")
                }
            }
        }

        // S9: explain everything still unavailable.
        for m in 0..<n where out[m].ruleID == "S9" {
            let b = bins[m], o = obs[m]
            let why: String
            if o.audio != .ok {
                why = "Audio \(o.audio.rawValue): breathing cannot be assessed."
            } else if b.breathEventStatus == nil {
                why = "Breath events were not measured (night recorded before this version)."
            } else if b.breathEventStatus != BreathEventDetector.Status.detected.rawValue {
                why = "Breaths not reliably detected (\(b.breathEventStatus!)).\(b.motionBreathStatus.map { " Phone motion: \($0)." } ?? "") Quiet or still alone is not a sleep stage."
            } else if let mean = b.breathIntervalMean, mean > 0, !(c.breathRateMin...c.breathRateMax).contains(60 / mean) {
                why = String(format: "Breathing rate %.1f/min outside %.0f–%.0f.", 60 / mean, c.breathRateMin, c.breathRateMax)
            } else if !ev[m] {
                why = "Activity within \(c.quietContextMinutes) min: conflicting with a sleep stage."
            } else if !inStretch[m] {
                why = "Breath evidence not sustained for \(c.minSleepStretchMinutes) min."
            } else if let cv = b.breathIntervalCV, cv > c.lightMaxIntervalCV && cv < c.remMinIntervalCV {
                why = "Breath variation \(pct(cv)) lies between the Light and REM ranges: ambiguous."
            } else if let cv = b.breathIntervalCV, cv <= c.deepMaxIntervalCV {
                why = "Very regular breathing but rhythm strength or quiet surroundings not enough for Deep; not assigned to Light."
            } else if let cv = b.breathIntervalCV, cv >= c.remMinIntervalCV {
                why = "Variable breathing but detection quality (coverage/contrast) not enough for REM."
            } else {
                why = "Inside a breath stretch, but no stage rule matched this minute."
            }
            set(m, .unavailable, "S9.no-evidence", why)
        }
        return out
    }

    private static func pct(_ v: Float) -> String { "\(Int((v * 100).rounded()))%" }

    /// True when the minute's accelerometer analysis found a breathing rhythm with its interval measurements.
    static func hasMotionBreathing(_ b: SleepMinute) -> Bool {
        b.motionBreathStatus == MotionBreathingDetector.Status.detected.rawValue
            && (b.motionBreathIntervalMean ?? 0) > 0 && b.motionBreathCV != nil && b.motionBreathRate != nil
    }

    /// The minute with its breath fields taken from the motion measurement (same meaning as the audio ones).
    static func withMotionBreathing(_ b: SleepMinute) -> SleepMinute {
        var o = b
        let mean = b.motionBreathIntervalMean ?? 0
        o.breathEventStatus = BreathEventDetector.Status.detected.rawValue
        o.breathCount = mean > 0 ? Int((60 / mean).rounded()) : nil
        o.breathIntervalMean = b.motionBreathIntervalMean
        o.breathIntervalCV = b.motionBreathCV
        o.breathCoverage = b.motionBreathCoverage
        o.breathContrast = b.motionBreathProminence
        o.breathingStatus = BreathingDetector.Status.detected.rawValue
        o.breathingRate = b.motionBreathRate
        o.breathingPeriodicity = b.motionBreathSharpness
        return o
    }

    private static func measurements(_ b: SleepMinute, _ o: MinuteObservation) -> [String: Double] {
        var m: [String: Double] = [:]
        if let s = b.audioSeconds { m["audioSeconds"] = Double(s) }
        if let l = o.levelDBFS { m["levelDBFS"] = Double(l) }
        if let n = b.breathCount { m["breathCount"] = Double(n) }
        if let v = b.breathIntervalMean { m["breathIntervalMeanS"] = Double(v); m["breathRatePerMin"] = 60 / Double(v) }
        if let v = b.breathIntervalCV { m["breathIntervalCV"] = Double(v) }
        if let v = b.breathCoverage { m["breathCoverage"] = Double(v) }
        if let v = b.breathContrast { m["breathContrast"] = Double(v) }
        if let v = b.breathingPeriodicity { m["rhythmStrength"] = Double(v) }
        if let v = b.motion { m["motionFraction"] = Double(v) }
        m["movementEvents"] = Double(b.movement)
        m["soundEvents"] = Double(b.soundEvents ?? 0)
        m["speechFraction"] = Double(b.speech)
        return m
    }

    private static func missing(_ b: SleepMinute, _ o: MinuteObservation) -> [String] {
        var m: [String] = []
        if o.audio == .missing { m.append("audio") }
        if b.breathEventStatus == nil { m.append("breathEvents") }
        if b.breathingStatus == nil { m.append("rhythmStrength") }
        if o.motion != .ok { m.append("motion") }
        return m
    }

    static func minutes(_ outputs: [StageOutput], _ stage: RuleSleepStage) -> Int {
        outputs.filter { $0.stage == stage }.count
    }

    /// Minutes whose stage is unavailable because breathing could not be heard as breathing: breaths not reliably
    /// detected, or detected sounds outside a plausible breathing rate. Counted from the rules' own reasons.
    static func unheardBreathingMinutes(_ outputs: [StageOutput]) -> Int {
        outputs.filter { $0.stage == .unavailable && ($0.reason.hasPrefix("Breaths not reliably detected") || $0.reason.hasPrefix("Breathing rate")) }.count
    }

    private static let log = Logger(subsystem: "app.drowse", category: "stage-rules")

    /// One debug-level log line per output with its rule, measurements, missing inputs and engine version. Numbers only.
    static func logOutputs(_ outputs: [StageOutput]) {
        for o in outputs {
            let meas = o.measurements.sorted { $0.key < $1.key }.map { "\($0.key)=\(String(format: "%.3f", $0.value))" }.joined(separator: " ")
            log.debug("min=\(o.minute, privacy: .public) stage=\(o.stage.rawValue, privacy: .public) rule=\(o.ruleID, privacy: .public) missing=\(o.missingInputs.joined(separator: ","), privacy: .public) \(meas, privacy: .public) engine=\(o.engineVersion, privacy: .public)")
        }
    }
}
