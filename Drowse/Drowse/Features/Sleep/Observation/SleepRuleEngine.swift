import Foundation

// MARK: - Observational rule engine (prototype, unvalidated)
//
// Two layers, kept apart:
//   1. Observations - what the phone measured each minute and how good the measurement was (audio coverage/clipping,
//      loudness, sound and movement events, speech, snoring, accelerometer motion, breathing rhythm).
//   2. Inferences  - a sleep/wake state derived from the observations by the rules below, each with its reasons.
//
// Principles:
//   * Quiet and still is NOT sleep. An empty room, a phone on the table and a person lying awake all look quiet and
//     still. "Asleep (likely)" needs positive evidence: a sustained, regular breathing rhythm (or sustained snoring)
//     with no movement or speech.
//   * Ambiguous evidence stays "Stage unavailable". Missing or unusable audio is "No data".
//   * No cycle templates, no target percentages, no smoothing that invents states.
//   * Light / Deep / REM are not produced here; see `SleepStageRuleEngine` (not clinically validated).
//
// Known limits (documented, not solved): the phone cannot tell whose breathing or snoring it hears (bed partner, pet);
// a machine that modulates its noise at a breathing rate looks like breathing; someone lying awake with calm, regular
// breathing is indistinguishable from light sleep by these rules.

nonisolated struct SleepRuleConfig: Codable, Equatable, Sendable {
    var version = "observational-rules-v1 (prototype, unvalidated)"

    // Audio quality
    /// Less usable audio than this in a minute makes it "partial" (activity still counts, breathing does not).
    var minAudioSecondsForFullMinute: Float = 45
    /// More clipped buffers than this share makes the minute "clipped" (activity counts, breathing does not).
    var maxClippedFraction: Float = 0.01

    // Motion quality
    /// Fewer accelerometer samples than this (of ~600) makes motion "partial" and unusable for decisions.
    var minMotionSamples = 300

    // Activity (observed)
    var speechMinFraction: Float = 0.3
    var movementEventsForActivity = 2
    var motionFractionForActivity: Float = 0.1
    /// Activity counts as sustained when another activity minute lies within this many minutes.
    var sustainedActivityWindow = 2

    // Sleep evidence
    var breathingRateMin: Float = 8
    var breathingRateMax: Float = 24
    var minBreathingPeriodicity: Float = 0.55
    /// Sustained snoring counts as sleep evidence (it may be someone else snoring; recorded as a reason).
    var snoringCountsAsEvidence = true
    var minAsleepRunMinutes = 10
    /// Coefficient of variation of the breathing rate across a run above which the run is too irregular.
    var maxRateVariation: Float = 0.15
    /// Quiet minutes without a detected rhythm allowed inside a run (rhythm momentarily lost), at most this many in a row.
    var maxDropoutMinutes = 2
}

nonisolated enum AudioQuality: String, Codable, Sendable { case missing, partial, clipped, ok }
nonisolated enum MotionQuality: String, Codable, Sendable { case unavailable, partial, ok }

nonisolated enum ObservedActivity: String, Codable, Sendable {
    case noData       // no usable audio
    case activity     // speech, movement events or phone motion
    case soundOnly    // sound events or coughs that do not reach movement strength
    case quiet        // valid audio, no events
}

nonisolated enum BreathingObservation: Equatable, Sendable {
    case notMeasured                         // older night, or no audio
    case detected(rate: Float, periodicity: Float)
    case notDetected(BreathingDetector.Status)
}

nonisolated struct MinuteObservation: Equatable, Sendable {
    var minute: Int
    var start: Date
    var end: Date
    var audio: AudioQuality
    var audioSeconds: Float?
    var levelDBFS: Float?
    var motion: MotionQuality
    var motionFraction: Float?
    var movementEvents: Int
    var soundEvents: Int
    var coughs: Int
    var speech: Float
    var snoring: Bool
    var breathing: BreathingObservation
    var activity: ObservedActivity
}

nonisolated enum InferredState: String, Codable, CaseIterable, Sendable {
    case noData, awake, asleep, unavailable

    var label: String {
        switch self {
        case .noData: "No data"
        case .awake: "Awake (observed activity)"
        case .asleep: "Asleep (likely)"
        case .unavailable: "Stage unavailable"
        }
    }
}

nonisolated struct RuleReason: Equatable, Sendable {
    var code: String
    var text: String
}

nonisolated struct MinuteDecision: Equatable, Sendable {
    var minute: Int
    var state: InferredState
    var reasons: [RuleReason]
}

nonisolated struct RuleAnalysis: Sendable {
    var config: SleepRuleConfig
    var observations: [MinuteObservation]
    var decisions: [MinuteDecision]
    /// Stretches with no usable audio.
    var missingIntervals: [(start: Date, end: Date)]
    /// Night-level notes about what could and could not be observed.
    var notes: [String]

    func minutes(in state: InferredState) -> Int { decisions.filter { $0.state == state }.count }
}

nonisolated enum SleepRuleEngine {
    static func analyze(bins input: [SleepMinute], start: Date, config c: SleepRuleConfig = SleepRuleConfig()) -> RuleAnalysis {
        let bins = input.map(SleepAnalyzer.sanitised)
        let obs = bins.enumerated().map { observe($0.element, minute: $0.offset, start: start, config: c) }
        let n = obs.count
        var decisions = (0..<n).map { MinuteDecision(minute: $0, state: .unavailable, reasons: []) }
        func add(_ i: Int, _ code: String, _ text: String) { decisions[i].reasons.append(RuleReason(code: code, text: text)) }

        // Rule 1: no usable audio -> No data.
        for i in 0..<n where obs[i].audio == .missing {
            decisions[i].state = .noData
            add(i, "R1.no-audio", "No usable audio in this minute (not recorded, interrupted or digital silence).")
        }

        // Rule 2: speech, or activity that is sustained -> Awake. A single activity minute is not enough.
        let isActivity = obs.map { $0.activity == .activity }
        for i in 0..<n where isActivity[i] {
            let o = obs[i]
            var what: [String] = []
            if o.speech >= c.speechMinFraction { what.append("speech \(Int(o.speech * 100))% of the minute") }
            if o.movementEvents >= c.movementEventsForActivity { what.append("\(o.movementEvents) movement-strength sound events") }
            if o.motion == .ok, let m = o.motionFraction, m >= c.motionFractionForActivity { what.append("phone motion in \(Int(m * 100))% of samples") }
            let lo = max(0, i - c.sustainedActivityWindow), hi = min(n - 1, i + c.sustainedActivityWindow)
            let sustained = (lo...hi).contains { $0 != i && isActivity[$0] }
            if o.speech >= c.speechMinFraction || sustained {
                decisions[i].state = .awake
                add(i, "R2.awake", "Observed activity: " + what.joined(separator: ", ") + (sustained ? "; activity also within \(c.sustainedActivityWindow) min" : "") + ".")
            } else {
                add(i, "R2.brief-activity", "Brief activity (" + what.joined(separator: ", ") + ") not sustained: not enough to call awake.")
            }
            if case .detected = o.breathing {
                add(i, "R2.conflict", "Conflicting signals: a breathing rhythm was measured, but so was activity; activity takes precedence.")
            }
            if o.snoring && o.speech >= c.speechMinFraction {
                add(i, "R2.conflict-snore", "Conflicting signals: snoring and speech in the same minute (possibly two people).")
            }
        }

        // Rule 3: sleep evidence = sustained, regular breathing rhythm (or snoring) with no activity.
        func evidence(_ o: MinuteObservation) -> (ok: Bool, rate: Float?, periodicity: Float?) {
            guard o.audio == .ok, o.activity == .quiet || o.activity == .soundOnly else { return (false, nil, nil) }
            if case let .detected(rate, p) = o.breathing, rate >= c.breathingRateMin, rate <= c.breathingRateMax,
               p >= c.minBreathingPeriodicity {
                return (true, rate, p)
            }
            if c.snoringCountsAsEvidence && o.snoring { return (true, nil, nil) }
            return (false, nil, nil)
        }
        let ev = obs.map(evidence)
        let canBridge = obs.map { $0.audio != .missing && ($0.activity == .quiet || $0.activity == .soundOnly) }
        var i = 0
        while i < n {
            guard ev[i].ok else { i += 1; continue }
            // grow a run of evidence minutes, bridging at most `maxDropoutMinutes` quiet minutes without evidence
            var j = i, lastEvidence = i, gap = 0
            while j + 1 < n {
                let k = j + 1
                if ev[k].ok { lastEvidence = k; gap = 0; j = k; continue }
                if canBridge[k] && gap < c.maxDropoutMinutes { gap += 1; j = k; continue }
                break
            }
            let run = i...lastEvidence
            let evidenceMinutes = run.filter { ev[$0].ok }
            let rates = evidenceMinutes.compactMap { ev[$0].rate }
            let variation = coefficientOfVariation(rates)
            if evidenceMinutes.count < c.minAsleepRunMinutes {
                for k in evidenceMinutes {
                    add(k, "R3.too-short", "Sleep evidence (breathing rhythm/snoring) for only \(evidenceMinutes.count) min; \(c.minAsleepRunMinutes) min needed.")
                }
            } else if rates.count >= 3, let v = variation, v > c.maxRateVariation {
                for k in evidenceMinutes {
                    add(k, "R3.irregular", "Breathing rate varied \(Int(v * 100))% across this stretch (limit \(Int(c.maxRateVariation * 100))%): too irregular to infer sleep.")
                }
            } else {
                for k in run {
                    decisions[k].state = .asleep
                    if ev[k].ok, let r = ev[k].rate {
                        add(k, "R3.asleep", String(format: "Regular breathing rhythm %.0f/min with no movement or speech, sustained %d min%@.", r,
                                                   evidenceMinutes.count, variation.map { String(format: " (rate variation %.0f%%)", $0 * 100) } ?? ""))
                    } else if ev[k].ok {
                        add(k, "R3.asleep-snoring", "Sustained snoring with no movement or speech (could be another person snoring).")
                    } else {
                        add(k, "R3.bridged", "Inside a sustained breathing stretch; rhythm not found in this minute (≤ \(c.maxDropoutMinutes) min bridged).")
                    }
                }
            }
            i = lastEvidence + 1
        }

        // Rule 4: everything still undecided gets the reason it stays "Stage unavailable".
        for k in 0..<n where decisions[k].state == .unavailable && !isActivity[k] && obs[k].audio != .missing {
            let o = obs[k]
            if o.audio == .partial { add(k, "R4.partial", "Only \(Int(o.audioSeconds ?? 0)) s of usable audio in this minute.") }
            if o.audio == .clipped { add(k, "R4.clipped", "Audio clipped (too loud for the microphone): breathing cannot be measured.") }
            if o.activity == .soundOnly { add(k, "R4.sound", "Sound events below movement strength (\(o.soundEvents) events, \(o.coughs) coughs): not counted as activity.") }
            if decisions[k].reasons.isEmpty || !decisions[k].reasons.contains(where: { $0.code.hasPrefix("R3") }) {
                switch o.breathing {
                case .notMeasured:
                    add(k, "R4.breathing-not-measured", "Breathing was not measured (night recorded before breathing measurement).")
                case .notDetected(let s):
                    add(k, "R4.no-breathing", "Quiet and still, but no breathing rhythm detected (\(s.rawValue)): this looks the same as lying awake, an empty room or breathing too faint for the microphone.")
                case .detected(let rate, let p):
                    if !ev[k].ok { add(k, "R4.breathing-out-of-range", String(format: "Rhythm %.0f/min (strength %.2f) outside the rules' limits.", rate, p)) }
                }
            }
            if o.motion == .ok, (o.motionFraction ?? 0) == 0 {
                add(k, "R4.stationary", "Phone completely still: no information about sleep (a phone on a table is still too).")
            }
        }
        for k in 0..<n where obs[k].motion == .partial {
            add(k, "Q.motion-partial", "Accelerometer data incomplete in this minute; motion not used.")
        }

        return RuleAnalysis(config: c, observations: obs, decisions: decisions, missingIntervals: missingIntervals(obs), notes: notes(obs, config: c))
    }

    // MARK: Observations

    static func observe(_ m: SleepMinute, minute: Int, start: Date, config c: SleepRuleConfig) -> MinuteObservation {
        let begin = start.addingTimeInterval(Double(minute) * 60)
        let audio: AudioQuality
        if !m.covered {
            audio = .missing
        } else if let s = m.audioSeconds, s < c.minAudioSecondsForFullMinute {
            audio = s <= 0 ? .missing : .partial
        } else if let f = m.clippedFraction, f > c.maxClippedFraction {
            audio = .clipped
        } else {
            audio = .ok
        }
        let motion: MotionQuality
        if m.motion == nil { motion = .unavailable }
        else if let s = m.motionSamples, s < c.minMotionSamples { motion = .partial }
        else { motion = .ok }

        let breathing: BreathingObservation
        if audio == .missing { breathing = .notMeasured }
        else if let raw = m.breathingStatus, let s = BreathingDetector.Status(rawValue: raw) {
            if s == .detected, let r = m.breathingRate, let p = m.breathingPeriodicity { breathing = .detected(rate: r, periodicity: p) }
            else { breathing = .notDetected(s == .detected ? .insufficientAudio : s) }
        } else { breathing = .notMeasured }

        let activity: ObservedActivity
        if audio == .missing { activity = .noData }
        else if m.speech >= c.speechMinFraction || m.movement >= c.movementEventsForActivity
                    || (motion == .ok && (m.motion ?? 0) >= c.motionFractionForActivity) { activity = .activity }
        else if (m.soundEvents ?? 0) > 0 || m.movement > 0 || m.disturbances > 0 { activity = .soundOnly }
        else { activity = .quiet }

        return MinuteObservation(
            minute: minute, start: begin, end: begin.addingTimeInterval(60), audio: audio, audioSeconds: m.audioSeconds,
            levelDBFS: audio == .missing ? nil : m.level * 60 - 80, motion: motion, motionFraction: m.motion,
            movementEvents: m.movement, soundEvents: m.soundEvents ?? 0, coughs: m.disturbances, speech: m.speech,
            snoring: m.isSnoring, breathing: breathing, activity: activity)
    }

    static func coefficientOfVariation(_ x: [Float]) -> Float? {
        guard x.count >= 2 else { return nil }
        let mean = x.reduce(0, +) / Float(x.count)
        guard mean > 0 else { return nil }
        let variance = x.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(x.count)
        return variance.squareRoot() / mean
    }

    private static func missingIntervals(_ obs: [MinuteObservation]) -> [(start: Date, end: Date)] {
        var out: [(Date, Date)] = []
        var i = 0
        while i < obs.count {
            guard obs[i].audio == .missing else { i += 1; continue }
            var j = i
            while j + 1 < obs.count, obs[j + 1].audio == .missing { j += 1 }
            out.append((obs[i].start, obs[j].end))
            i = j + 1
        }
        return out
    }

    private static func notes(_ obs: [MinuteObservation], config c: SleepRuleConfig) -> [String] {
        var notes: [String] = []
        let valid = obs.filter { $0.audio != .missing }
        let measured = valid.filter { if case .notMeasured = $0.breathing { return false }; return true }
        let detected = valid.filter { if case .detected = $0.breathing { return true }; return false }
        if valid.isEmpty {
            notes.append("No usable audio at all.")
        } else if measured.isEmpty {
            notes.append("Breathing was not measured for this night (recorded before breathing measurement existed).")
        } else if detected.isEmpty {
            notes.append("No breathing rhythm was detected at any time. The phone cannot tell whether anyone was in bed, and cannot separate sleep from quiet wakefulness.")
        } else {
            notes.append("Breathing rhythm detected in \(detected.count) of \(measured.count) measured minutes (\(Int(Double(detected.count) / Double(measured.count) * 100))%).")
        }
        let motionOK = obs.filter { $0.motion == .ok }
        if motionOK.isEmpty {
            notes.append("No accelerometer data.")
        } else if motionOK.allSatisfy({ ($0.motionFraction ?? 0) == 0 }) {
            notes.append("The phone did not move all night (probably not on the mattress). Motion provides no information.")
        }
        notes.append("Rules: \(c.version). Inferred states are not validated against a sleep study.")
        return notes
    }
}
