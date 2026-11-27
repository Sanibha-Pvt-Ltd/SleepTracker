import Foundation

/// What a saved night actually contains, checked when a reanalysis is requested. Missing inputs are reported, never
/// substituted.
nonisolated struct ReanalysisInputs: Codable, Equatable, Sendable {
    var storedMinutes: Int
    var analysedMinutes: Int
    /// Minutes (of the analysed range) that carry each measurement the rules use.
    var minutesWithAudioSeconds: Int
    var minutesWithBreathEvents: Int
    var minutesWithRhythm: Int
    var minutesWithMotion: Int
    var coveredMinutes: Int
    /// Raw audio that could be re-processed: evaluation recording segments (debug builds only) found for this night.
    var rawAudioSegments: Int
    /// Short snore clips (at most 9 s each); they cannot rebuild minute-level breathing measurements.
    var snoreClips: Int
    /// Plain-language limitations for this night.
    var limitations: [String]
    /// Set when the breathing measurements were recomputed from the saved audio: the extractor used, how many minutes
    /// were recomputed, and how many minutes counted as "breathing detected" in the stored measurements and afterwards.
    var breathExtractor: String?
    var recomputedMinutes: Int?
    var detectedBefore: Int?
    var detectedAfter: Int?
}

/// One reanalysis of one saved night. Stored separately from the night; the night itself is never modified.
nonisolated struct SleepReanalysis: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var nightID: UUID
    /// 1, 2, 3… per night. A new version is stored only when its outputs differ from the latest one.
    var version: Int
    var createdAt: Date
    var engineVersion: String
    var analysedStart: Date
    /// End of the analysed range: the night's real end, or for a night that stopped early the last recorded moment.
    /// Nothing after it is analysed.
    var analysedEnd: Date
    var inputs: ReanalysisInputs
    var outputs: [StageOutput]

    var analysedMinutes: Int { outputs.count }
    func minutes(_ stage: RuleSleepStage) -> Int { SleepStageRuleEngine.minutes(outputs, stage) }
    var totalOfStages: Int { RuleSleepStage.allCases.reduce(0) { $0 + minutes($1) } }

    /// Unavailable minutes grouped by rule and reason, largest first.
    var unavailableReasons: [(ruleID: String, reason: String, minutes: Int)] {
        var counts: [String: (String, String, Int)] = [:]
        for o in outputs where o.stage == .unavailable || o.stage == .noData {
            let key = o.ruleID + "|" + o.reason
            counts[key] = (o.ruleID, o.reason, (counts[key]?.2 ?? 0) + 1)
        }
        return counts.values.map { (ruleID: $0.0, reason: $0.1, minutes: $0.2) }
            .sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.reason < $1.reason }
    }

    // MARK: Building

    /// Runs the current stage rules on the night's stored per-minute measurements. Pure: no setting, cache or earlier
    /// result is consulted, so an explicit request always produces a fresh analysis.
    static func make(night original: SleepNight, version: Int = 1, now: Date = Date(), rawAudioSegments: Int = 0,
                     recomputed: AudioReprocessor.Output? = nil) -> SleepReanalysis {
        var night = original
        if let r = recomputed {
            night.bins = original.bins.enumerated().map { i, m in r.fields[i].map(m.replacingBreath(with:)) ?? m }
        }
        let end = night.recordingStop?.lastRecorded ?? night.end
        let wanted = max(0, Int((end.timeIntervalSince(night.start) / 60).rounded(.up)))
        let n = min(wanted, night.bins.count)
        let bins = Array(night.bins.prefix(n))
        let analysedEnd = min(end, night.start.addingTimeInterval(Double(n) * 60))
        var outputs = SleepStageRuleEngine.analyze(bins: bins, start: night.start)
        // the last minute may be partial: never extend a minute past the recording's real end
        for i in outputs.indices { outputs[i].end = min(outputs[i].end, analysedEnd) }

        func count(_ f: (SleepMinute) -> Bool) -> Int { bins.filter(f).count }
        var limits: [String] = []
        if !night.summary.hasAudio { limits.append("This night was tracked without sound analysis: no measurements exist.") }
        if rawAudioSegments == 0 {
            limits.append("No raw audio was kept for this night, so nothing can be re-processed through the feature extractor. Only the per-minute measurements stored at recording time are used.")
        }
        let withBreath = count { $0.breathEventStatus != nil }
        if withBreath < n { limits.append("\(n - withBreath) min have no breath-event measurement (recorded by an older version); their stage stays unavailable.") }
        if night.bins.count < wanted {
            let tail = Int(end.timeIntervalSince(night.start.addingTimeInterval(Double(night.bins.count) * 60)).rounded())
            limits.append("The final \(tail) s of the recording (after the last stored minute) have no stored measurements and are not analysed.")
        }
        if let stop = night.recordingStop {
            limits.append("Recording stopped at \(stop.lastRecorded.formatted(date: .omitted, time: .shortened)); later time is not analysed.")
        }
        func detected(_ b: [SleepMinute]) -> Int { b.prefix(n).filter { $0.breathEventStatus == BreathEventDetector.Status.detected.rawValue }.count }
        if let r = recomputed {
            limits.append("Breathing was recomputed from the saved audio (a 16 kHz compressed copy of the microphone signal) with \(BreathExtractor.version): \(r.recomputedMinutes) min recomputed, \(r.shortMinutes) min without enough audio, \(r.gapsFound) gaps. Levels, sound events and phone motion are the values stored at recording time.")
        }
        let inputs = ReanalysisInputs(
            storedMinutes: night.bins.count, analysedMinutes: n,
            minutesWithAudioSeconds: count { $0.audioSeconds != nil }, minutesWithBreathEvents: withBreath,
            minutesWithRhythm: count { $0.breathingStatus != nil }, minutesWithMotion: count { $0.motion != nil },
            coveredMinutes: count(\.covered), rawAudioSegments: rawAudioSegments, snoreClips: night.clips.count, limitations: limits,
            breathExtractor: recomputed == nil ? nil : BreathExtractor.version, recomputedMinutes: recomputed?.recomputedMinutes,
            detectedBefore: recomputed == nil ? nil : detected(original.bins), detectedAfter: recomputed == nil ? nil : detected(night.bins))
        return SleepReanalysis(id: UUID(), nightID: night.id, version: version, createdAt: now,
                               engineVersion: outputs.first?.engineVersion ?? SleepStageRuleConfig().version,
                               analysedStart: night.start, analysedEnd: analysedEnd, inputs: inputs, outputs: outputs)
    }

    /// Same engine version and identical per-minute results (time of the run and ids ignored).
    func sameResult(as other: SleepReanalysis) -> Bool {
        engineVersion == other.engineVersion && analysedEnd == other.analysedEnd && outputs == other.outputs
            && inputs.breathExtractor == other.inputs.breathExtractor && inputs.detectedAfter == other.inputs.detectedAfter
    }
}

/// Totals of the original saved analysis next to a reanalysis, so differences are visible.
nonisolated struct ReanalysisComparison: Equatable, Sendable {
    var originalSource: String
    /// Minutes the original saved analysis assigned to each stage (nil when it had no stage information).
    var originalMinutes: [RuleSleepStage: Int]?
    var reanalysedMinutes: [RuleSleepStage: Int]
    /// True when the stage totals add up to exactly the analysed timeline.
    var totalsMatchTimeline: Bool

    static func make(night: SleepNight, reanalysis r: SleepReanalysis) -> ReanalysisComparison {
        var original: [RuleSleepStage: Int]?
        let source: String
        switch night.stageSource {
        case .unavailable: source = "Saved analysis: stages unavailable"; original = nil
        case .notApplicable: source = "Saved analysis: no sound analysis"; original = nil
        case .legacyRules, .provider:
            source = night.stageSource == .legacyRules ? "Saved analysis: legacy rule-based estimate" : "Saved analysis: provider prediction"
            let s = night.summary
            original = [.awake: s.awakeMinutes, .light: s.lightMinutes, .deep: s.deepMinutes, .rem: s.remMinutes,
                        .unavailable: s.unavailableMinutes, .noData: s.unknownMinutes]
        }
        var re: [RuleSleepStage: Int] = [:]
        for s in RuleSleepStage.allCases { re[s] = r.minutes(s) }
        return ReanalysisComparison(originalSource: source, originalMinutes: original, reanalysedMinutes: re,
                                    totalsMatchTimeline: r.totalOfStages == r.analysedMinutes)
    }
}

/// Reanalyses live in their own files (`Reanalyses/<night-id>.json`, newest last), apart from `nights.json`.
@Observable
final class SleepReanalysisStore {
    static let shared = SleepReanalysisStore()
    @ObservationIgnored private let directory: URL

    init(directory: URL? = nil) {
        let dir = directory ?? SleepStore.directory.appendingPathComponent("Reanalyses", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.directory = dir
    }

    private func url(_ night: UUID) -> URL { directory.appendingPathComponent("\(night.uuidString).json") }

    func versions(for night: UUID) -> [SleepReanalysis] {
        guard let data = try? Data(contentsOf: url(night)),
              let all = try? JSONDecoder().decode([SleepReanalysis].self, from: data) else { return [] }
        return all.sorted { $0.version < $1.version }
    }

    func latest(for night: UUID) -> SleepReanalysis? { versions(for: night).last }

    struct Outcome { var result: SleepReanalysis; var isNewVersion: Bool }

    /// Runs the rules again on the saved night. Stores a new version only if the result differs from the latest, so
    /// repeating the request never duplicates minutes or versions. The night itself is not touched.
    @discardableResult
    func reanalyse(_ night: SleepNight, recomputed: AudioReprocessor.Output? = nil, now: Date = Date()) -> Outcome {
        let existing = versions(for: night.id)
        let fresh = SleepReanalysis.make(night: night, version: (existing.last?.version ?? 0) + 1, now: now,
                                         rawAudioSegments: Self.rawAudioSegments(for: night.id), recomputed: recomputed)
        if let last = existing.last, last.sameResult(as: fresh) { return Outcome(result: last, isNewVersion: false) }
        if let data = try? JSONEncoder().encode(existing + [fresh]) {
            try? data.write(to: url(night.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        return Outcome(result: fresh, isNewVersion: true)
    }

    func delete(night: UUID) { try? FileManager.default.removeItem(at: url(night)) }

    /// Evaluation-recording segments (debug builds write them to Documents/EvaluationRecordings/<night-id>).
    static func rawAudioSegments(for night: UUID) -> Int {
        let dir = URL.documentsDirectory.appendingPathComponent("EvaluationRecordings/\(night.uuidString)", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".m4a") }.count
    }
}
