import XCTest
@testable import Drowse

/// How the stage rules use breathing measured from the phone's motion (fan-independent) next to the audio measurement.
final class MotionBreathingStageTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// Quiet minute, audio could NOT hear breathing; the accelerometer found breathing with the given variation.
    private func motionOnly(cv: Float, sharpness: Float = 0.8, rate: Float = 15) -> SleepMinute {
        var m = SleepMinute()
        m.level = 0.3; m.peak = 0.3; m.audioSeconds = 60; m.clippedFraction = 0; m.motion = 0; m.motionSamples = 600
        m.breathEventStatus = BreathEventDetector.Status.tooFewBreaths.rawValue
        m.breathCoverage = 0.2; m.breathContrast = 2
        m.breathingStatus = BreathingDetector.Status.notPeriodic.rawValue
        m.motionBreathStatus = MotionBreathingDetector.Status.detected.rawValue
        m.motionBreathRate = rate; m.motionBreathIntervalMean = 60 / rate; m.motionBreathCV = cv
        m.motionBreathCoverage = 1; m.motionBreathProminence = 20; m.motionBreathSharpness = sharpness; m.motionBreathRMS = 0.002
        return m
    }

    private func audioOnlyLight() -> SleepMinute {
        var m = SleepMinute()
        m.level = 0.3; m.peak = 0.3; m.audioSeconds = 60; m.clippedFraction = 0; m.motion = 0; m.motionSamples = 600
        m.breathEventStatus = BreathEventDetector.Status.detected.rawValue
        m.breathCount = 15; m.breathIntervalMean = 4; m.breathIntervalCV = 0.12; m.breathCoverage = 1; m.breathContrast = 10
        m.breathingStatus = BreathingDetector.Status.detected.rawValue; m.breathingRate = 15; m.breathingPeriodicity = 0.55
        return m
    }

    private func run(_ bins: [SleepMinute]) -> [StageOutput] { SleepStageRuleEngine.analyze(bins: bins, start: t0) }

    func testBreathingSeenOnlyInMotionStillGivesStagesAndIsTaggedAsMotion() {
        // The room's fan hides breathing from the microphone (audio says "too few breaths"), the accelerometer sees it.
        let light = motionOnly(cv: 0.12, sharpness: 0.5), deep = motionOnly(cv: 0.04, sharpness: 0.8)
        let o = run(Array(repeating: light, count: 40) + Array(repeating: deep, count: 30) + Array(repeating: light, count: 40))
        XCTAssertEqual(Set(o[0..<40].map(\.stage)), [.light])
        XCTAssertEqual(Set(o[40..<70].map(\.stage)), [.deep])
        XCTAssertTrue(o[50].reason.contains("phone motion"))
        XCTAssertEqual(o[50].measurements["breathSourceMotion"], 1)
        XCTAssertEqual(SleepStageRuleEngine.unheardBreathingMinutes(o), 0)
    }

    func testMotionMeasurementWinsOverAudioWhenBothExist() {
        // audio says calm light breathing; motion says very regular: the fan-independent channel decides
        var m = audioOnlyLight()
        m.motionBreathStatus = MotionBreathingDetector.Status.detected.rawValue
        m.motionBreathRate = 15; m.motionBreathIntervalMean = 4; m.motionBreathCV = 0.30
        m.motionBreathCoverage = 1; m.motionBreathProminence = 20; m.motionBreathSharpness = 0.6
        let bins = Array(repeating: audioOnlyLight(), count: 70) + Array(repeating: m, count: 10)
        let o = run(bins)
        XCTAssertEqual(Set(o[70..<80].map(\.stage)), [.rem], "motion CV 0.30 -> variable breathing, not audio's light")
    }

    func testAudioIsTheFallbackWhenMotionFoundNothing() {
        var m = audioOnlyLight()
        m.motionBreathStatus = MotionBreathingDetector.Status.notRhythmic.rawValue   // phone not on the bed
        let o = run(Array(repeating: m, count: 30))
        XCTAssertEqual(Set(o.map(\.stage)), [.light])
        XCTAssertNil(o[10].measurements["breathSourceMotion"])
    }

    func testFailedMotionAndFailedAudioStayUnavailableAndSayBoth() {
        var m = motionOnly(cv: 0.1)
        m.motionBreathStatus = MotionBreathingDetector.Status.tooWeak.rawValue
        m.motionBreathRate = nil; m.motionBreathIntervalMean = nil; m.motionBreathCV = nil
        let o = run(Array(repeating: m, count: 30))
        XCTAssertEqual(Set(o.map(\.stage)), [.unavailable])
        XCTAssertTrue(o[5].reason.contains("Phone motion: tooWeak"))
        XCTAssertEqual(SleepStageRuleEngine.unheardBreathingMinutes(o), 30)
    }

    func testMotionBreathingIsSubjectToTheSamePlausibilityGates() {
        // a whole night of identical very regular motion breathing is no more plausible as N3 than audio breathing is
        let o = run(Array(repeating: motionOnly(cv: 0.04, sharpness: 0.8), count: 300))
        XCTAssertEqual(SleepStageRuleEngine.minutes(o, .deep), 0)
        XCTAssertTrue(o.allSatisfy { $0.ruleID.hasPrefix("S8") })
    }

    func testNewFieldsSurviveSanitisingAndOlderNightsDecode() throws {
        var bad = motionOnly(cv: 0.1)
        bad.motionBreathCV = .nan; bad.motionBreathRate = -3
        let s = SleepAnalyzer.sanitised(bad)
        XCTAssertNil(s.motionBreathCV); XCTAssertNil(s.motionBreathRate)
        let old = #"{"level":0.3,"peak":0.3,"movement":0,"snore":0,"disturbances":0,"speech":0,"covered":true}"#
        let m = try JSONDecoder().decode(SleepMinute.self, from: Data(old.utf8))
        XCTAssertNil(m.motionBreathStatus)
        XCTAssertFalse(SleepStageRuleEngine.hasMotionBreathing(m))
        let round = try JSONDecoder().decode(SleepMinute.self, from: JSONEncoder().encode(motionOnly(cv: 0.1)))
        XCTAssertEqual(round.motionBreathStatus, "detected")
    }
}
