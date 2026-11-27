import XCTest
@testable import Drowse

/// Behaviour of the phone-only observation prototype on synthetic inputs. These check that the rules do what they say
/// (and refuse what they cannot know); they say nothing about how accurately sleep is detected in real nights.
final class SleepObservationTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    // MARK: Minute builders

    private func quiet(motion: Float? = 0, samples: Int? = 600, level: Float = 0.3) -> SleepMinute {
        var m = SleepMinute()
        m.level = level; m.peak = level
        m.audioSeconds = 60; m.clippedFraction = 0
        m.breathingStatus = BreathingDetector.Status.notPeriodic.rawValue
        m.motion = motion; m.motionSamples = motion == nil ? nil : samples
        return m
    }

    private func breathing(_ rate: Float, periodicity: Float = 0.7) -> SleepMinute {
        var m = quiet()
        m.breathingStatus = BreathingDetector.Status.detected.rawValue
        m.breathingRate = rate; m.breathingPeriodicity = periodicity
        return m
    }

    private func analyze(_ bins: [SleepMinute], _ config: SleepRuleConfig = SleepRuleConfig()) -> RuleAnalysis {
        SleepRuleEngine.analyze(bins: bins, start: t0, config: config)
    }

    private func codes(_ a: RuleAnalysis, _ minute: Int) -> [String] { a.decisions[minute].reasons.map(\.code) }

    // MARK: Quiet is not sleep

    func testQuietWakefulnessWithoutABreathingRhythmIsNotSleep() {
        let a = analyze(Array(repeating: quiet(), count: 60))
        XCTAssertEqual(a.minutes(in: .asleep), 0)
        XCTAssertEqual(a.minutes(in: .unavailable), 60)
        XCTAssertTrue(codes(a, 30).contains("R4.no-breathing"))
    }

    func testLyingStillWithIrregularBreathingIsNotSleep() {
        let bins = (0..<30).map { breathing($0 % 2 == 0 ? 10 : 20) }        // rhythm present, rate swings ~33%
        let a = analyze(bins)
        XCTAssertEqual(a.minutes(in: .asleep), 0)
        XCTAssertTrue(codes(a, 5).contains("R3.irregular"))
    }

    func testAnEmptyQuietRoomProducesNoSleepAndSaysSo() {
        let a = analyze(Array(repeating: quiet(level: 0.15), count: 120))
        XCTAssertEqual(a.minutes(in: .asleep), 0)
        XCTAssertEqual(a.minutes(in: .awake), 0)
        XCTAssertTrue(a.notes.contains { $0.contains("No breathing rhythm was detected") })
    }

    func testStationaryPhoneIsNotEvidenceOfSleep() {
        let still = analyze(Array(repeating: quiet(motion: 0), count: 60))
        let noAccelerometer = analyze(Array(repeating: quiet(motion: nil), count: 60))
        XCTAssertEqual(still.decisions.map(\.state), noAccelerometer.decisions.map(\.state), "a still phone adds no information")
        XCTAssertEqual(still.minutes(in: .asleep), 0)
        XCTAssertTrue(codes(still, 10).contains("R4.stationary"))
        XCTAssertTrue(still.notes.contains { $0.contains("did not move all night") })
    }

    // MARK: Background noise and missing audio

    func testSteadyBackgroundNoiseAndSmallSoundEventsAreNeitherWakeNorSleep() {
        var bins = Array(repeating: quiet(level: 0.75), count: 60)            // loud fan: high level, no rhythm
        for i in stride(from: 3, to: 60, by: 7) { bins[i].soundEvents = 1 }   // a few room noises below movement strength
        let a = analyze(bins)
        XCTAssertEqual(a.minutes(in: .awake), 0)
        XCTAssertEqual(a.minutes(in: .asleep), 0)
        XCTAssertTrue(codes(a, 3).contains("R4.sound"))
    }

    func testMissingAudioIsNoDataReportedAsAnIntervalAndNeverBridged() {
        var bins = (0..<60).map { _ in breathing(14) }
        for i in 20..<40 { bins[i] = SleepMinute(covered: false) }
        let a = analyze(bins)
        XCTAssertTrue((20..<40).allSatisfy { a.decisions[$0].state == .noData })
        XCTAssertEqual(a.missingIntervals.count, 1)
        XCTAssertEqual(a.missingIntervals[0].start, t0.addingTimeInterval(20 * 60))
        XCTAssertEqual(a.missingIntervals[0].end, t0.addingTimeInterval(40 * 60))
        XCTAssertEqual(a.minutes(in: .asleep), 40, "the breathing stretches on either side stand on their own")
    }

    func testDigitalSilenceMinuteWithNoUsableSecondsIsNoData() {
        var m = quiet()
        m.audioSeconds = 0
        XCTAssertEqual(analyze([m]).decisions[0].state, .noData)
    }

    func testClippedAudioCannotSupportBreathingEvidence() {
        var bins = (0..<20).map { _ in breathing(14) }
        for i in bins.indices { bins[i].clippedFraction = 0.2 }
        let a = analyze(bins)
        XCTAssertEqual(a.minutes(in: .asleep), 0)
        XCTAssertTrue(codes(a, 0).contains("R4.clipped"))
    }

    // MARK: Positive evidence and conflicts

    func testSustainedRegularBreathingWithoutActivityIsLikelyAsleep() {
        let a = analyze((0..<30).map { breathing(14 + Float($0 % 3) * 0.3) })
        XCTAssertEqual(a.minutes(in: .asleep), 30)
        XCTAssertTrue(codes(a, 12).contains("R3.asleep"))
    }

    func testAShortBreathingStretchStaysUnavailable() {
        var bins = Array(repeating: quiet(), count: 30)
        for i in 10..<16 { bins[i] = breathing(14) }
        let a = analyze(bins)
        XCTAssertEqual(a.minutes(in: .asleep), 0)
        XCTAssertTrue(codes(a, 12).contains("R3.too-short"))
    }

    func testConflictingBreathingAndMovementLetsActivityWinAndSplitsTheStretch() {
        var bins = (0..<30).map { _ in breathing(14) }
        bins[15].movement = 3                                   // turning over in the middle
        let a = analyze(bins)
        XCTAssertNotEqual(a.decisions[15].state, .asleep)
        XCTAssertTrue(codes(a, 15).contains("R2.conflict"))
        XCTAssertEqual(a.minutes(in: .asleep), 29, "15 + 14 minutes on either side are each long enough")
    }

    func testSnoringWithSpeechIsAwakeAndFlaggedAsConflicting() {
        var m = breathing(14)
        m.snore = 0.6; m.speech = 0.5
        let a = analyze([m])
        XCTAssertEqual(a.decisions[0].state, .awake)
        XCTAssertTrue(codes(a, 0).contains("R2.conflict-snore"))
    }

    func testSingleMovementIsNotAwakeButSustainedMovementIs() {
        var bins = Array(repeating: quiet(), count: 20)
        bins[3].movement = 3
        bins[12].movement = 3; bins[13].motion = 0.4
        let a = analyze(bins)
        XCTAssertEqual(a.decisions[3].state, .unavailable)
        XCTAssertTrue(codes(a, 3).contains("R2.brief-activity"))
        XCTAssertEqual(a.decisions[12].state, .awake)
        XCTAssertEqual(a.decisions[13].state, .awake)
    }

    func testPartialMotionDataIsNotUsed() {
        var m = quiet(motion: 0.5, samples: 50)                  // only 50 of ~600 samples
        m.breathingStatus = nil
        let a = analyze([m, m, m])
        XCTAssertEqual(a.minutes(in: .awake), 0)
        XCTAssertTrue(codes(a, 1).contains("Q.motion-partial"))
    }

    // MARK: Older nights

    func testNightsRecordedBeforeBreathingMeasurementSayItWasNotMeasured() throws {
        let old = #"{"level":0.3,"peak":0.3,"movement":0,"snore":0,"disturbances":0,"speech":0,"covered":true}"#
        let m = try JSONDecoder().decode(SleepMinute.self, from: Data(old.utf8))
        let a = analyze(Array(repeating: m, count: 20))
        XCTAssertEqual(a.minutes(in: .asleep), 0)
        XCTAssertTrue(codes(a, 5).contains("R4.breathing-not-measured"))
    }

    func testReportListsSignalsDecisionsAndMissingIntervals() {
        var bins = (0..<20).map { _ in breathing(14) }
        bins[5] = SleepMinute(covered: false)
        let night = SleepNight(id: UUID(), start: t0, end: t0.addingTimeInterval(20 * 60), bins: bins, clips: [],
                               summary: SleepAnalyzer.makeNight(id: UUID(), start: t0, end: t0.addingTimeInterval(1200), bins: bins, clips: [], hasAudio: true).summary)
        let text = SleepObservationReport.text(for: night)
        XCTAssertTrue(text.contains("MISSING INTERVALS"))
        XCTAssertTrue(text.contains("(1 min)"))
        XCTAssertTrue(text.contains("R1.no-audio"))
        XCTAssertTrue(text.contains("14.0/min"))
    }

    // MARK: Breathing detector on synthetic audio

    private struct RNG {
        var s: UInt64
        mutating func uniform() -> Float { s = s &* 6364136223846793005 &+ 1442695040888963407; return Float(s >> 40) / Float(1 << 24) }
        mutating func gauss() -> Float { let a = max(uniform(), 1e-7), b = uniform(); return (-2 * log(a)).squareRoot() * cos(2 * .pi * b) }
    }

    /// One minute at 16 kHz: background noise plus breath-noise bursts (louder inhale, softer exhale) at `bpm`.
    private func audio(bpm: Float?, breathGain: Float, noise: Float = 1, seed: UInt64) -> [Float] {
        var r = RNG(s: seed)
        let sr: Float = 16_000, n = 16_000 * 60
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            var e: Float = 0
            if let bpm {
                let period = 60 / bpm, t = Float(i) / sr
                let ph = t.truncatingRemainder(dividingBy: period)
                if ph < 1.2 { e = sin(.pi * ph / 1.2) } else if ph >= 1.4 && ph < 3.2 { e = 0.6 * sin(.pi * (ph - 1.4) / 1.8) }
            }
            out[i] = noise * r.gauss() + breathGain * e * r.gauss()
        }
        return out
    }

    private func detect(_ x: [Float]) -> BreathingDetector.Estimate {
        var env = BreathingEnvelope(sampleRate: 16_000)
        return BreathingDetector.analyze(frames: env.add(x), expectedFrames: 600, hadGap: false)
    }

    func testDetectsABreathingRhythmAndItsRate() {
        let e = detect(audio(bpm: 15, breathGain: 1.5, seed: 1))
        XCTAssertEqual(e.status, .detected)
        XCTAssertEqual(e.rateBPM ?? 0, 15, accuracy: 1.5)
    }

    func testLoudSteadyNoiseIsNotBreathing() {
        let e = detect(audio(bpm: nil, breathGain: 0, noise: 300, seed: 2))
        XCTAssertNotEqual(e.status, .detected)
    }

    func testLoudnessDoesNotChangeTheBreathingResult() {
        let soft = audio(bpm: 12, breathGain: 1.5, seed: 3)
        let loud = soft.map { $0 * 100 }
        let a = detect(soft), b = detect(loud)
        XCTAssertEqual(a.status, b.status)
        XCTAssertEqual(a.rateBPM ?? -1, b.rateBPM ?? -2, accuracy: 0.01)
    }

    func testAGapOrMissingFramesMeanBreathingIsNotMeasured() {
        var env = BreathingEnvelope(sampleRate: 16_000)
        let frames = env.add(audio(bpm: 15, breathGain: 1.5, seed: 4))
        XCTAssertEqual(BreathingDetector.analyze(frames: frames, expectedFrames: 600, hadGap: true).status, .insufficientAudio)
        XCTAssertEqual(BreathingDetector.analyze(frames: Array(frames.prefix(300)), expectedFrames: 600, hadGap: false).status, .insufficientAudio)
    }

    func testFrequentLoudTransientsMaskTheRhythm() {
        var x = audio(bpm: 15, breathGain: 1.5, seed: 5)
        for k in stride(from: 0, to: x.count - 4_000, by: 30_000) { for i in k..<(k + 4_000) { x[i] *= 20 } }
        XCTAssertEqual(detect(x).status, .transientsDominate)
    }
}
