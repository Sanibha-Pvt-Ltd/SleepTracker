import XCTest
import HealthKit
@testable import Drowse

/// Software behaviour of the phone-only stage rules on synthetic inputs. Passing tests show the rules execute as
/// written and refuse what they cannot know. They say nothing about whether the stages match real sleep stages; the
/// `testKnownFailure_` tests document confounders the rules cannot tell apart.
final class SleepStageRuleEngineTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    // MARK: Builders

    /// A minute with good audio, no activity, breaths reliably detected with the given interval variation.
    private func breaths(cv: Float, interval: Float = 4, periodicity: Float? = nil, coverage: Float = 1, contrast: Float = 10) -> SleepMinute {
        var m = SleepMinute()
        m.level = 0.3; m.peak = 0.3; m.audioSeconds = 60; m.clippedFraction = 0
        m.motion = 0; m.motionSamples = 600
        m.breathEventStatus = BreathEventDetector.Status.detected.rawValue
        m.breathCount = Int(60 / interval); m.breathIntervalMean = interval; m.breathIntervalCV = cv
        m.breathCoverage = coverage; m.breathContrast = contrast
        if let periodicity {
            m.breathingStatus = BreathingDetector.Status.detected.rawValue
            m.breathingRate = 60 / interval; m.breathingPeriodicity = periodicity
        } else {
            m.breathingStatus = BreathingDetector.Status.notPeriodic.rawValue
        }
        return m
    }

    private func deep() -> SleepMinute { breaths(cv: 0.04, periodicity: 0.8) }
    private func light() -> SleepMinute { breaths(cv: 0.12, periodicity: 0.55) }
    private func rem() -> SleepMinute { breaths(cv: 0.30, coverage: 0.9, contrast: 8) }

    /// Quiet, valid audio, breaths NOT found (the detector failed).
    private func noBreaths(_ status: BreathEventDetector.Status = .lowContrast) -> SleepMinute {
        var m = breaths(cv: 0)
        m.breathEventStatus = status.rawValue
        m.breathIntervalMean = nil; m.breathIntervalCV = nil; m.breathCoverage = 0.3; m.breathContrast = 2
        m.breathingStatus = BreathingDetector.Status.notPeriodic.rawValue; m.breathingRate = nil; m.breathingPeriodicity = nil
        return m
    }

    private func run(_ bins: [SleepMinute]) -> [StageOutput] { SleepStageRuleEngine.analyze(bins: bins, start: t0) }
    private func stages(_ o: [StageOutput], _ r: Range<Int>) -> Set<RuleSleepStage> { Set(o[r].map(\.stage)) }

    /// A plausible start of a night: light, a deep stretch, light again. Deep is 27% of it (below the 40% gate).
    private func plausibleNight() -> [SleepMinute] {
        Array(repeating: light(), count: 40) + Array(repeating: deep(), count: 30) + Array(repeating: light(), count: 40)
    }

    // MARK: Executable rules

    func testSustainedVeryRegularBreathingWithNoActivityIsTheDeepHypothesis() {
        let o = run(plausibleNight())
        XCTAssertEqual(stages(o, 40..<70), [.deep])
        XCTAssertEqual(o[55].ruleID, "S2.deep")
        XCTAssertEqual(o[55].measurements["breathIntervalCV"] ?? -1, 0.04, accuracy: 1e-6)
        XCTAssertEqual(o[55].engineVersion, SleepStageRuleConfig().version)
        XCTAssertTrue(o[55].missingInputs.isEmpty)
    }

    func testVariableBreathingAfterEstablishedSleepIsTheREMHypothesis() {
        let bins = Array(repeating: light(), count: 70) + Array(repeating: rem(), count: 10)
        let o = run(bins)
        XCTAssertEqual(stages(o, 70..<80), [.rem])
        XCTAssertEqual(o[75].ruleID, "S3.rem")
    }

    func testModeratelyRegularBreathingNeedsItsOwnEvidenceToBeLight() {
        let o = run(Array(repeating: light(), count: 30))
        XCTAssertEqual(stages(o, 0..<30), [.light])
        XCTAssertEqual(o[0].ruleID, "S4.light")
    }

    func testSustainedActivityIsAwakeButOneMinuteOfSpeechIsNot() {
        var bins = Array(repeating: noBreaths(), count: 20)
        bins[3].speech = 0.8                                         // TV or a partner talking once
        for i in 10..<13 { bins[i].movement = 3 }
        let o = run(bins)
        XCTAssertEqual(o[3].stage, .unavailable)
        XCTAssertEqual(o[3].ruleID, "S9.brief-activity")
        XCTAssertEqual(stages(o, 10..<13), [.awake])
    }

    // MARK: Ambiguity and refusal

    func testFailedBreathDetectionIsNeverREM() {
        // established sleep, then minutes where the detector could not find breaths (any reason)
        var bins = Array(repeating: light(), count: 40)
        for s in [BreathEventDetector.Status.lowContrast, .lowCoverage, .tooFewBreaths, .transientsDominate] {
            bins += Array(repeating: noBreaths(s), count: 6)
        }
        let o = run(bins)
        XCTAssertFalse(o[40...].contains { $0.stage == .rem })
        XCTAssertFalse(o[40...].contains { $0.stage == .light || $0.stage == .deep })
        XCTAssertTrue(o[42].reason.contains("not reliably detected"))

        // Same failures inside a sleep stretch (bridging widened so they sit between breath-evidence minutes).
        var c = SleepStageRuleConfig()
        c.maxBridgeMinutes = 8
        let inside = Array(repeating: light(), count: 40) + Array(repeating: noBreaths(.lowCoverage), count: 6)
            + Array(repeating: light(), count: 20)
        let oi = SleepStageRuleEngine.analyze(bins: inside, start: t0, config: c)
        XCTAssertEqual(stages(oi, 40..<46), [.unavailable])
    }

    func testVariableBreathingWithWeakDetectionQualityIsNotREM() {
        let weak = breaths(cv: 0.30, coverage: 0.7, contrast: 5)    // detected, but below the stricter REM quality bar
        let o = run(Array(repeating: light(), count: 40) + Array(repeating: weak, count: 10))
        XCTAssertEqual(stages(o, 40..<50), [.unavailable])
    }

    func testVariableBreathingAtTheStartOfTheNightIsNotREM() {
        let o = run(Array(repeating: rem(), count: 30))
        XCTAssertEqual(stages(o, 0..<30), [.unavailable])
        XCTAssertEqual(o[10].ruleID, "S8.rem-too-early")
    }

    func testAmbiguousVariationBetweenLightAndREMIsUnavailableNotLight() {
        let between = breaths(cv: 0.19)
        let o = run(Array(repeating: light(), count: 20) + Array(repeating: between, count: 15))
        XCTAssertEqual(stages(o, 20..<35), [.unavailable])
        XCTAssertTrue(o[25].reason.contains("between the Light and REM ranges"))
    }

    func testRegularBreathingThatFailsTheDeepConditionsIsNotDefaultedToLight() {
        var m = deep()
        m.breathingPeriodicity = 0.4                                  // rhythm strength below the Deep requirement
        let o = run(Array(repeating: m, count: 30))
        XCTAssertEqual(stages(o, 0..<30), [.unavailable])
    }

    func testQuietWakefulnessWithoutDetectedBreathsHasNoSleepStage() {
        let o = run(Array(repeating: noBreaths(.tooFewBreaths), count: 60))
        XCTAssertEqual(stages(o, 0..<60), [.unavailable])
    }

    func testStationaryPhoneAloneIsNotASleepStage() {
        var m = noBreaths(.lowContrast)
        m.motion = 0; m.motionSamples = 600
        XCTAssertEqual(stages(run(Array(repeating: m, count: 30)), 0..<30), [.unavailable])
    }

    func testActivityNearbyBlocksSleepStagesForTheBreathingAroundIt() {
        var bins = Array(repeating: deep(), count: 40)
        for i in 19..<21 { bins[i].movement = 3 }                    // turning over
        let o = run(bins)
        XCTAssertEqual(stages(o, 19..<21), [.awake])
        XCTAssertFalse(o[16..<24].contains { $0.stage == .deep || $0.stage == .light || $0.stage == .rem },
                       "minutes within 3 min of activity carry no sleep stage")
    }

    func testBackgroundSoundEventsPreventDeepWithoutCreatingLight() {
        var bins = Array(repeating: deep(), count: 30)
        for i in stride(from: 2, to: 30, by: 6) { bins[i].soundEvents = 1 }   // room noises below movement strength
        let o = run(bins)
        XCTAssertFalse(o.contains { $0.stage == .deep })
        XCTAssertFalse(o.contains { $0.stage == .light })
    }

    func testShortStretchesAreNotSleepAtAll() {
        let o = run(Array(repeating: noBreaths(), count: 10) + Array(repeating: deep(), count: 8) + Array(repeating: noBreaths(), count: 10))
        XCTAssertEqual(stages(o, 10..<18), [.unavailable])
    }

    // MARK: Missing inputs

    func testMissingAudioIsNoDataAndOlderNightsListTheMissingInput() throws {
        var bins = Array(repeating: deep(), count: 20)
        bins[5] = SleepMinute(covered: false)
        let o = run(bins)
        XCTAssertEqual(o[5].stage, .noData)
        XCTAssertEqual(o[5].ruleID, "S0")
        XCTAssertTrue(o[5].missingInputs.contains("audio"))

        let old = #"{"level":0.3,"peak":0.3,"movement":0,"snore":0,"disturbances":0,"speech":0,"covered":true}"#
        let m = try JSONDecoder().decode(SleepMinute.self, from: Data(old.utf8))
        let oo = run(Array(repeating: m, count: 20))
        XCTAssertEqual(stages(oo, 0..<20), [.unavailable])
        XCTAssertTrue(oo[3].missingInputs.contains("breathEvents"))
        XCTAssertTrue(oo[3].reason.contains("not measured"))
    }

    // MARK: Temporal transitions

    func testTransitionsFollowTheMeasurementsWithoutSmoothingOrFilling() {
        var bins = Array(repeating: light(), count: 20)               // 0..<20
        bins += Array(repeating: deep(), count: 15)                   // 20..<35
        bins += Array(repeating: light(), count: 30)                  // 35..<65
        bins += Array(repeating: rem(), count: 8)                     // 65..<73
        var wake = noBreaths(); wake.movement = 3
        bins += Array(repeating: wake, count: 3)                      // 73..<76
        bins += Array(repeating: noBreaths(), count: 5)               // 76..<81
        let o = run(bins)
        XCTAssertEqual(stages(o, 0..<20), [.light])
        XCTAssertEqual(stages(o, 20..<35), [.deep])
        XCTAssertEqual(stages(o, 35..<65), [.light])
        XCTAssertEqual(stages(o, 73..<76), [.awake])
        XCTAssertEqual(stages(o, 76..<81), [.unavailable], "after waking, no stage without evidence")
        // REM minutes within 3 min of the activity lose their evidence; the rest stay REM only if 5+ min remain
        XCTAssertFalse(o[70..<73].contains { $0.stage == .rem })
        XCTAssertEqual(stages(o, 65..<70), [.rem])
        XCTAssertEqual(o.map(\.start), (0..<81).map { t0.addingTimeInterval(Double($0) * 60) })
    }

    func testDebugReportLogsRuleMeasurementsAndVersion() {
        let bins = plausibleNight()
        let night = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: t0.addingTimeInterval(Double(bins.count) * 60), bins: bins, clips: [], hasAudio: true)
        let text = SleepObservationReport.text(for: night)
        XCTAssertTrue(text.contains("SLEEP STAGES (\(SleepStageRuleConfig().version))"))
        XCTAssertTrue(text.contains("[S2.deep]"))
        XCTAssertTrue(text.contains("breathIntervalCV=0.04"))
    }

    func testUnheardBreathingMinutesCountOnlyMinutesWhereBreathingWasNotHeard() {
        var bins = Array(repeating: noBreaths(), count: 12)
        bins += plausibleNight()
        let o = run(bins)
        XCTAssertEqual(SleepStageRuleEngine.unheardBreathingMinutes(o), 12)
        XCTAssertEqual(SleepStageRuleEngine.minutes(o, .deep), 30)
    }

    // MARK: Physiological plausibility gates (v2, docs/sleep-science.md)

    func testAWholeNightOfVeryRegularBreathingIsNeverStagedAsDeep() {
        for minutes in [40, 90, 270, 480] {
            let o = run(Array(repeating: deep(), count: minutes))
            XCTAssertEqual(SleepStageRuleEngine.minutes(o, .deep), 0, "\(minutes) min of identical regularity is not N3")
            XCTAssertTrue(o.allSatisfy { $0.ruleID.hasPrefix("S8") || $0.ruleID.hasPrefix("S9") })
        }
    }

    func testADeepRunLongerThanAnN3EpisodeIsRejectedWholeNotTruncated() {
        let o = run(Array(repeating: light(), count: 30) + Array(repeating: deep(), count: 75) + Array(repeating: light(), count: 120))
        XCTAssertEqual(stages(o, 30..<105), [.unavailable])
        XCTAssertEqual(o[60].ruleID, "S8.implausible-deep-run")
    }

    func testDeepMoreThanFourHoursAfterOnsetIsRejected() {
        var wake = noBreaths(); wake.movement = 3
        var bins = Array(repeating: light(), count: 100) + Array(repeating: wake, count: 3)
        bins += Array(repeating: light(), count: 100) + Array(repeating: wake, count: 3)
        bins += Array(repeating: light(), count: 50) + Array(repeating: deep(), count: 30) + Array(repeating: light(), count: 40)
        let o = run(bins)
        XCTAssertEqual(SleepStageRuleEngine.minutes(o, .deep), 0)
        XCTAssertEqual(o[260].ruleID, "S8.deep-too-late")
    }

    func testDeepShareAboveWhatHealthyAdultsShowIsRejected() {
        let o = run(Array(repeating: light(), count: 40) + Array(repeating: deep(), count: 40))
        XCTAssertEqual(SleepStageRuleEngine.minutes(o, .deep), 0)
        XCTAssertEqual(o[60].ruleID, "S8.implausible-deep-share")
        XCTAssertTrue(o[60].reason.contains("50%"))
    }

    func testREMRunsAndSharesAreLimitedAndEarlyREMIsRefused() {
        let long = run(Array(repeating: light(), count: 70) + Array(repeating: rem(), count: 70))
        XCTAssertEqual(long[100].ruleID, "S8.implausible-rem-run")
        let share = run(Array(repeating: light(), count: 65) + Array(repeating: rem(), count: 50))
        XCTAssertEqual(SleepStageRuleEngine.minutes(share, .rem), 0)
        XCTAssertEqual(share[90].ruleID, "S8.implausible-rem-share")
    }

    func testALightRunLongerThanASleepCycleIsRejected() {
        let o = run(Array(repeating: light(), count: 130))
        XCTAssertEqual(SleepStageRuleEngine.minutes(o, .light), 0)
        XCTAssertEqual(o[60].ruleID, "S8.implausible-light-run")
    }

    func testNoPercentagesAreForced() {
        let o = run(Array(repeating: noBreaths(), count: 480))
        for s in [RuleSleepStage.light, .deep, .rem] { XCTAssertEqual(SleepStageRuleEngine.minutes(o, s), 0) }
    }

    // MARK: HealthKit stays free of rule-based stages

    func testRuleStagesAreNeverExportedToHealth() {
        let bins = plausibleNight()
        let night = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: t0.addingTimeInterval(Double(bins.count) * 60), bins: bins, clips: [], hasAudio: true)
        XCTAssertTrue(run(bins).contains { $0.stage == .deep })
        XCTAssertEqual(SleepHealth.sampleSpecs(for: night).map(\.value), [.inBed])
    }

    // MARK: End to end through the real detectors, including documented failures

    private struct RNG {
        var s: UInt64
        mutating func u() -> Float { s = s &* 6364136223846793005 &+ 1442695040888963407; return Float(s >> 40) / Float(1 << 24) }
        mutating func g() -> Float { let a = max(u(), 1e-7), b = u(); return (-2 * log(a)).squareRoot() * cos(2 * .pi * b) }
    }

    /// Measure one synthetic minute with both detectors, the way the pipeline does, and return it as a SleepMinute.
    private func measured(_ x: [Float]) -> SleepMinute {
        var env = BreathingEnvelope(sampleRate: 16_000)
        let frames = env.add(x)
        let rhythm = BreathingDetector.analyze(frames: frames, expectedFrames: 600, hadGap: false)
        let ev = BreathEventDetector.analyze(frames: frames, expectedFrames: 600, hadGap: false)
        var m = SleepMinute()
        m.level = 0.3; m.peak = 0.3; m.audioSeconds = 60; m.clippedFraction = 0
        m.breathingStatus = rhythm.status.rawValue; m.breathingRate = rhythm.rateBPM
        m.breathingPeriodicity = rhythm.status == .detected ? rhythm.periodicity : nil
        m.breathEventStatus = ev.status.rawValue; m.breathCount = ev.peaks.count
        if ev.status == .detected { m.breathIntervalMean = ev.meanInterval.map(Float.init); m.breathIntervalCV = ev.intervalCV.map(Float.init) }
        m.breathCoverage = ev.coverage; m.breathContrast = ev.contrast
        return m
    }

    private func breathingAudio(meanPeriod: Float, jitter: Float, seed: UInt64) -> [Float] {
        var r = RNG(s: seed)
        let n = 16_000 * 60
        var out = (0..<n).map { _ in r.g() }
        var t: Float = 0.5
        while t < 59 {
            let period = meanPeriod * (1 + jitter * (r.u() * 2 - 1))
            let a = Int(t * 16_000), len = Int(1.2 * 16_000)
            for i in a..<min(n, a + len) { out[i] += 1.8 * sin(.pi * Float(i - a) / Float(len)) * r.g() }
            t += period
        }
        return out
    }

    func testIrregularBreathingIsDetectedByEventsEvenThoughTheRhythmDetectorRejectsIt() {
        let m = measured(breathingAudio(meanPeriod: 4, jitter: 0.45, seed: 11))
        XCTAssertEqual(m.breathEventStatus, BreathEventDetector.Status.detected.rawValue)
        XCTAssertNotEqual(m.breathingStatus, BreathingDetector.Status.detected.rawValue)
        XCTAssertGreaterThan(m.breathIntervalCV ?? 0, 0.2)
    }

    func testSteadyBackgroundNoiseProducesNoBreathsAndNoStage() {
        var r = RNG(s: 3)
        let m = measured((0..<(16_000 * 60)).map { _ in 50 * r.g() })
        XCTAssertNotEqual(m.breathEventStatus, BreathEventDetector.Status.detected.rawValue)
        XCTAssertEqual(stages(run(Array(repeating: m, count: 30)), 0..<30), [.unavailable])
    }

    func testMachineNoiseAtBreathingPaceIsNotStagedWhenItDominatesTheNight() {
        // A noise source cycling 15 times a minute (CPAP-like) reads as very regular breathing. When it fills the night
        // the plausibility gates refuse every minute, however long it runs.
        var r = RNG(s: 5)
        let machine = (0..<(16_000 * 60)).map { i in r.g() * (1 + 0.5 * sin(2 * .pi * 0.25 * Float(i) / 16_000)) }
        let m = measured(machine)
        for minutes in [30, 270] {
            let o = run(Array(repeating: m, count: minutes))
            XCTAssertEqual(SleepStageRuleEngine.minutes(o, .deep), 0, "\(minutes) min")
            XCTAssertEqual(SleepStageRuleEngine.minutes(o, .light) + SleepStageRuleEngine.minutes(o, .rem), 0)
        }
    }

    func testKnownFailure_ABreathingPacedMachineThatRunsOnlyForANormalDeepEpisodeStillReadsAsDeep() {
        // The same machine for 30 minutes inside an otherwise plausible night is indistinguishable from a deep-sleep
        // episode by these inputs. Documents the failure; not evidence of accuracy.
        var r = RNG(s: 5)
        let machine = (0..<(16_000 * 60)).map { i in r.g() * (1 + 0.5 * sin(2 * .pi * 0.25 * Float(i) / 16_000)) }
        let m = measured(machine)
        let o = run(Array(repeating: light(), count: 40) + Array(repeating: m, count: 30) + Array(repeating: light(), count: 40))
        XCTAssertEqual(stages(o, 40..<70), [.deep], "known failure: machine noise for a normal N3-length stretch reads as Deep")
    }

    func testKnownFailure_LyingAwakeStillWithCalmRegularBreathingGetsASleepStage() {
        // No movement, no speech, calm breathing: indistinguishable from sleep by these inputs.
        let o = run(Array(repeating: light(), count: 30))
        XCTAssertEqual(stages(o, 0..<30), [.light], "known failure: quiet wakefulness with audible regular breathing")
    }
}
