import Foundation
#if DEBUG
import os
#endif

/// Assembles a night from microphone observations and, when a provider supplied them, sleep-stage predictions.
///
/// There is no stage inference in this file. A phone microphone records loudness and detected events; a valid quiet
/// recording is an observation, not evidence for Deep or REM. Stages exist only when an identified inference provider
/// predicted them (`SleepStagingRecord`); otherwise the night reports "stage unavailable". Nights saved before
/// providers existed keep their old rule-based estimate untouched and are labelled as such (`SleepStageSource`).
nonisolated enum SleepAnalyzer {
    /// Nights shorter than this are not saved.
    static let minimumMinutes = 20
    static let targetMinutes = 8 * 60
    /// A minute counts as a "snoring minute" when at least this fraction of its classifier windows said snoring (≈ 9 s).
    static let snoreMinuteThreshold: Float = 0.15

    static let legacyLabel = "Legacy rule-based estimate"

    // MARK: Sleep score (0-100)
    //
    // Only produced for nights that have stage data (a legacy estimate or provider predictions):
    //   duration   50 pts  asleep time vs the 8 h target:  50 × min(asleep / 480 min, 1)
    //   efficiency 25 pts  asleep / observed time: 0 pts at ≤ 60 %, 25 pts at ≥ 90 %, linear in between
    //   snoring    15 pts  snoring minutes / asleep minutes: 15 pts at 0 %, 0 pts at ≥ 30 %, linear in between
    //   latency    10 pts  minutes to fall asleep: 10 pts at ≤ 15 min, 0 pts at ≥ 60 min, linear in between
    static func score(asleepMinutes: Int, efficiency: Double, snoreFraction: Double, latencyMinutes: Int) -> (Int, SleepScoreParts) {
        let duration = 50 * min(Double(asleepMinutes) / Double(targetMinutes), 1)
        let eff = 25 * clamp((efficiency - 0.60) / 0.30)
        let snore = 15 * (1 - clamp(snoreFraction / 0.30))
        let latency = 10 * (1 - clamp(Double(latencyMinutes - 15) / 45))
        let total = Int((duration + eff + snore + latency).rounded())
        return (min(100, max(0, total)), SleepScoreParts(duration: duration, efficiency: eff, snoring: snore, latency: latency))
    }

    // MARK: Night assembly

    /// A finished night. Without `staging` an audio night is "stage unavailable": observations only.
    static func makeNight(id: UUID, start: Date, end: Date, bins: [SleepMinute], clips: [SleepClip], hasAudio: Bool,
                          staging: SleepStagingRecord? = nil) -> SleepNight {
        let total = max(1, Int((end.timeIntervalSince(start) / 60).rounded()))
        var padded = Array(bins.prefix(total)).map(sanitised)
        if hasAudio, padded.count < total {
            padded.append(contentsOf: Array(repeating: SleepMinute(covered: false), count: total - padded.count))
        }
        var night = SleepNight(id: id, start: start, end: end, bins: hasAudio ? padded : [], clips: clips,
                               summary: timeOnlySummary(total: total))
        guard hasAudio else { return night }
        night.staging = staging ?? .unavailable(.noProviderConfigured)
        night.summary = summary(for: night)
        return night
    }

    /// The night with provider output attached (or a new unavailable reason recorded) and its summary rebuilt.
    static func updating(_ night: SleepNight, with record: SleepStagingRecord) -> SleepNight {
        guard night.summary.hasAudio else { return night }
        var out = night
        out.staging = record
        out.summary = summary(for: out)
        return out
    }

    private static func timeOnlySummary(total: Int) -> SleepSummary {
        SleepSummary(hasAudio: false, inBedMinutes: total, asleepMinutes: max(0, total), awakeMinutes: 0, lightMinutes: 0,
                     deepMinutes: 0, latencyMinutes: 0, efficiency: 1, snoreMinutes: 0, snoreFraction: 0, movementEvents: 0,
                     coughs: 0, speechMinutes: 0, awakenings: 0, phases: [], score: nil, scoreParts: nil)
    }

    /// Observations come from the recorded minutes. Stage figures come only from provider predictions placed on the
    /// timeline; without predictions they are zero and `SleepNight.hasStageData` is false, so no UI shows them.
    private static func summary(for night: SleepNight) -> SleepSummary {
        let total = max(1, Int((night.end.timeIntervalSince(night.start) / 60).rounded()))
        let bins = night.bins
        let predictions = night.staging?.predictions ?? []
        let timeline = SleepStageTimeline.build(start: night.start, end: night.end,
                                                minuteCovered: bins.map(\.covered), predictions: predictions)
        var kinds = Array(timeline.minuteKinds().prefix(total))
        if kinds.count < total { kinds.append(contentsOf: Array(repeating: .noData, count: total - kinds.count)) }

        var segments: [SleepPhaseSegment] = []
        var s = 0
        while s < total {
            var e = s
            while e < total, kinds[e] == kinds[s] { e += 1 }
            segments.append(SleepPhaseSegment(phase: kinds[s].phase, startMinute: s, endMinute: e))
            s = e
        }
        func count(_ phase: SleepPhase) -> Int { segments.filter { $0.phase == phase }.reduce(0) { $0 + $1.minutes } }
        let awake = count(.awake), light = count(.light), deep = count(.deep), rem = count(.rem)
        let asleep = light + deep + rem
        let noData = count(.unknown)
        let predicted = night.staging?.hasPredictions == true

        let covered = bins.filter(\.covered).count
        let snoreMinutes = bins.filter(\.isSnoring).count
        let snoreBase = predicted ? asleep : covered
        let snoreFraction = snoreBase == 0 ? 0 : min(1, Double(snoreMinutes) / Double(snoreBase))

        // Latency and awakenings are only meaningful with stages.
        let onset = segments.first { $0.phase == .light || $0.phase == .deep || $0.phase == .rem }?.startMinute
        let lastSleepEnd = segments.last { $0.phase == .light || $0.phase == .deep || $0.phase == .rem }?.endMinute
        let awakenings = predicted ? segments.filter { seg in
            seg.phase == .awake && onset != nil && seg.startMinute > (onset ?? 0) && seg.endMinute < (lastSleepEnd ?? 0)
        }.count : 0
        let observed = total - noData
        let efficiency = (predicted && observed > 0) ? Double(asleep) / Double(observed) : 0
        let latency = predicted ? (onset ?? total) : 0

        var summary = SleepSummary(
            hasAudio: true, inBedMinutes: total, asleepMinutes: predicted ? asleep : 0, awakeMinutes: awake, lightMinutes: light,
            deepMinutes: deep, latencyMinutes: min(latency, total), efficiency: efficiency, snoreMinutes: snoreMinutes,
            snoreFraction: snoreFraction, movementEvents: bins.reduce(0) { $0 + $1.movement },
            coughs: bins.reduce(0) { $0 + $1.disturbances }, speechMinutes: bins.filter { $0.speech >= 0.3 }.count,
            awakenings: awakenings, phases: segments, score: nil, scoreParts: nil)
        if predicted, asleep > 0 {
            let (score, parts) = Self.score(asleepMinutes: asleep, efficiency: efficiency, snoreFraction: snoreFraction,
                                            latencyMinutes: summary.latencyMinutes)
            summary.score = score
            summary.scoreParts = parts
        }
        return summary
    }

    // MARK: Sanitising

    /// A copy of the minute that is safe to use. Non-finite audio numbers make the minute "not covered";
    /// fractions are clamped to 0...1.
    static func sanitised(_ m: SleepMinute) -> SleepMinute {
        var out = m
        let finite = m.level.isFinite && m.peak.isFinite && m.snore.isFinite && m.speech.isFinite
        if !finite { out.covered = false; out.level = 0; out.peak = 0; out.snore = 0; out.speech = 0 }
        out.level = min(1, max(0, out.level))
        out.snore = min(1, max(0, out.snore))
        out.speech = min(1, max(0, out.speech))
        out.movement = max(0, out.movement)
        out.disturbances = max(0, out.disturbances)
        if let motion = out.motion { out.motion = motion.isFinite ? min(1, max(0, motion)) : nil }
        if let s = out.audioSeconds { out.audioSeconds = s.isFinite ? min(60, max(0, s)) : nil }
        if let c = out.clippedFraction { out.clippedFraction = c.isFinite ? min(1, max(0, c)) : nil }
        if let r = out.breathingRate, !r.isFinite || r <= 0 { out.breathingRate = nil; out.breathingStatus = nil }
        if let p = out.breathingPeriodicity, !p.isFinite { out.breathingPeriodicity = nil }
        if let n = out.motionSamples { out.motionSamples = max(0, n) }
        for kp in [\SleepMinute.breathIntervalMean, \.breathIntervalCV, \.breathCoverage, \.breathContrast,
                   \.motionBreathRate, \.motionBreathIntervalMean, \.motionBreathCV, \.motionBreathCoverage,
                   \.motionBreathProminence, \.motionBreathSharpness, \.motionBreathRMS] {
            if let v = out[keyPath: kp], !v.isFinite || v < 0 { out[keyPath: kp] = nil }
        }
        if let n = out.breathCount { out.breathCount = max(0, n) }
        return out
    }

    private static func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
}

#if DEBUG
extension SleepAnalyzer {
    private static let log = Logger(subsystem: "app.drowse", category: "sleep-staging")

    /// Debug-only: which source produced the night's stages and how its time divides. No audio or personal data.
    static func logStaging(_ night: SleepNight) {
        let s = night.summary
        let source: String
        switch night.stageSource {
        case .legacyRules: source = "legacy"
        case .provider(let p): source = p.label
        case .unavailable(let r): source = "unavailable(\(r.rawValue))"
        case .notApplicable: source = "n/a"
        }
        let rejected = night.staging?.rejectedPredictions ?? 0
        log.debug("source=\(source, privacy: .public) inBed=\(s.inBedMinutes, privacy: .public) awake=\(s.awakeMinutes, privacy: .public) light=\(s.lightMinutes, privacy: .public) deep=\(s.deepMinutes, privacy: .public) rem=\(s.remMinutes, privacy: .public) unavailable=\(s.unavailableMinutes, privacy: .public) noData=\(s.unknownMinutes, privacy: .public) rejectedPredictions=\(rejected, privacy: .public)")
    }
}
#endif
