import XCTest
import HealthKit
@testable import Drowse

/// Software-behaviour checks for the staging architecture, on synthetic data: observations versus predictions, the
/// three states (no data / stage unavailable / predicted), timestamp-based aggregation, overlap handling, provider
/// mixing and persistence. They say nothing about how accurate any provider's stages are.
@MainActor
final class SleepStagingTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let identity = StagingProviderIdentity(id: "test.provider", displayName: "Test", modelVersion: "1")

    private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    private func pred(_ stage: SleepStage, _ from: Double, _ to: Double, issued: Double = 0,
                      coverage: Double? = nil, probabilities: StageProbabilities? = nil,
                      provider: StagingProviderIdentity? = nil) -> SleepStagePrediction {
        let id = provider ?? identity
        return SleepStagePrediction(start: at(from), end: at(to), stage: stage, providerID: id.id, modelVersion: id.modelVersion,
                                    probabilities: probabilities, inputQuality: StageInputQuality(audioCoverage: coverage, providerStatus: nil),
                                    issuedAt: at(issued))
    }

    private func quietBins(_ n: Int) -> [SleepMinute] {
        (0..<n).map { _ in var m = SleepMinute(); m.level = 0.3; m.peak = 0.3; return m }
    }

    private func timeline(minutes: Int, _ predictions: [SleepStagePrediction], covered: [Bool]? = nil) -> SleepStageTimeline {
        SleepStageTimeline.build(start: t0, end: at(Double(minutes) * 60), minuteCovered: covered ?? Array(repeating: true, count: minutes),
                                 predictions: predictions)
    }

    private func providerNight(minutes: Int, _ predictions: [SleepStagePrediction]) -> SleepNight {
        var record = SleepStagingRecord.unavailable(.pending, provider: identity)
        record.attach(predictions, from: identity)
        return SleepAnalyzer.makeNight(id: UUID(), start: t0, end: at(Double(minutes) * 60), bins: quietBins(minutes), clips: [],
                                       hasAudio: true, staging: record)
    }

    // MARK: Observations are not predictions

    func testAValidQuietRecordingIsNeverAStage() {
        let night = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: at(8 * 3600), bins: quietBins(480), clips: [], hasAudio: true)
        let s = night.summary
        XCTAssertEqual(night.stageSource, .unavailable(.noProviderConfigured))
        XCTAssertFalse(night.hasStageData)
        XCTAssertEqual([s.awakeMinutes, s.lightMinutes, s.deepMinutes, s.remMinutes, s.asleepMinutes], [0, 0, 0, 0, 0],
                       "ten, or four hundred and eighty, quiet minutes are not evidence for Deep or any other stage")
        XCTAssertEqual(s.unavailableMinutes, 480)
        XCTAssertEqual(s.unknownMinutes, 0)
        XCTAssertNil(s.score)
        XCTAssertEqual(s.inBedMinutes, 480)
    }

    func testObservationsAreKeptWithoutStages() {
        var bins = quietBins(60)
        bins[5].movement = 3
        bins[6].disturbances = 2
        bins[7].snore = 0.8
        bins[8].speech = 0.5
        let s = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: at(3600), bins: bins, clips: [], hasAudio: true).summary
        XCTAssertEqual(s.movementEvents, 3)
        XCTAssertEqual(s.coughs, 2)
        XCTAssertEqual(s.snoreMinutes, 1)
        XCTAssertEqual(s.speechMinutes, 1)
        XCTAssertEqual(s.snoreFraction, 1.0 / 60, accuracy: 1e-9, "without stages snoring is a share of the recording")
    }

    func testNoDataAndStageUnavailableAreDifferentStates() {
        var bins = quietBins(60)
        for i in 20..<40 { bins[i] = SleepMinute(covered: false) }
        bins[50].level = .nan
        let s = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: at(3600), bins: bins, clips: [], hasAudio: true).summary
        XCTAssertEqual(s.unknownMinutes, 21, "missing audio and a NaN minute are no data")
        XCTAssertEqual(s.unavailableMinutes, 39, "recorded audio without a prediction is stage unavailable")
        XCTAssertEqual(s.awakeMinutes + s.lightMinutes + s.deepMinutes + s.remMinutes, 0)
    }

    func testNightWithoutMicrophoneHasNothingToStage() {
        let night = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: at(3600), bins: [], clips: [], hasAudio: false)
        XCTAssertEqual(night.stageSource, .notApplicable)
        XCTAssertEqual(night.summary.inBedMinutes, 60)
    }

    // MARK: Provider output mapping

    func testProviderStagesMapToPhasesAndTotals() {
        let predictions = [pred(.awake, 0, 600), pred(.light, 600, 1800), pred(.deep, 1800, 2400), pred(.rem, 2400, 3000),
                           pred(.light, 3000, 3300), pred(.awake, 3300, 3600)]
        let night = providerNight(minutes: 60, predictions)
        let s = night.summary
        XCTAssertEqual(night.stageSource, .provider(identity))
        XCTAssertTrue(night.hasStageData)
        XCTAssertEqual([s.awakeMinutes, s.lightMinutes, s.deepMinutes, s.remMinutes], [15, 25, 10, 10])
        XCTAssertEqual(s.asleepMinutes, 45)
        XCTAssertEqual(s.latencyMinutes, 10)
        XCTAssertEqual(s.awakenings, 0, "the final wake-up is not an awakening")
        XCTAssertEqual(s.efficiency, 0.75, accuracy: 1e-9)
        XCTAssertEqual(s.awakeMinutes + s.lightMinutes + s.deepMinutes + s.remMinutes + s.unknownMinutes + s.unavailableMinutes, 60)
        XCTAssertNotNil(s.score)
    }

    func testAwakeningBetweenSleepIsCounted() {
        let night = providerNight(minutes: 30, [pred(.light, 0, 600), pred(.awake, 600, 780), pred(.deep, 780, 1800)])
        XCTAssertEqual(night.summary.awakenings, 1)
    }

    func testPartlyPredictedNightKeepsUnpredictedTimeUnavailable() {
        let night = providerNight(minutes: 60, [pred(.light, 0, 1800)])
        XCTAssertEqual(night.summary.lightMinutes, 30)
        XCTAssertEqual(night.summary.unavailableMinutes, 30)
        XCTAssertEqual(night.summary.deepMinutes, 0, "nothing substitutes for a stage the provider did not predict")
    }

    func testProbabilitiesAreOnlyKeptWhenSupplied() {
        let probs = StageProbabilities(awake: 0.1, light: 0.2, deep: 0.6, rem: 0.1)
        var record = SleepStagingRecord.unavailable(.pending)
        record.attach([pred(.deep, 0, 30, probabilities: probs), pred(.light, 30, 60)], from: identity)
        XCTAssertEqual(record.predictions[0].probabilities, probs)
        XCTAssertNil(record.predictions[1].probabilities)
    }

    // MARK: Timestamps and epoch lengths

    func testThirtySecondEpochsAreCountedByDuration() {
        var ps: [SleepStagePrediction] = []
        for i in 0..<20 { ps.append(pred(i % 2 == 0 ? .light : .deep, Double(i) * 30, Double(i + 1) * 30)) }
        let t = timeline(minutes: 10, ps)
        XCTAssertEqual(t.seconds(of: .stage(.light)), 300)
        XCTAssertEqual(t.seconds(of: .stage(.deep)), 300)
        XCTAssertEqual(t.segments.reduce(0) { $0 + $1.seconds }, t.totalSeconds)
    }

    func testMixedEpochLengthsAddUpToTheInterval() {
        let ps = [pred(.light, 0, 60), pred(.deep, 60, 90), pred(.deep, 90, 120), pred(.rem, 120, 300), pred(.awake, 300, 330)]
        let t = timeline(minutes: 6, ps)
        XCTAssertEqual(t.seconds(of: .stage(.light)), 60)
        XCTAssertEqual(t.seconds(of: .stage(.deep)), 60)
        XCTAssertEqual(t.seconds(of: .stage(.rem)), 180)
        XCTAssertEqual(t.seconds(of: .stage(.awake)), 30)
        XCTAssertEqual(t.seconds(of: .unavailable), 30)
        XCTAssertEqual(t.totalSeconds, 360)
    }

    func testTimestampsAreRoundedToWholeSecondsAndClippedToTheNight() {
        let t = timeline(minutes: 2, [pred(.deep, 29.6, 59.4), pred(.light, -60, 10), pred(.rem, 110, 500)])
        XCTAssertEqual(t.seconds(of: .stage(.deep)), 29)       // seconds 30...58
        XCTAssertEqual(t.seconds(of: .stage(.light)), 10)      // clipped at the start
        XCTAssertEqual(t.seconds(of: .stage(.rem)), 10)        // clipped at the end
        XCTAssertEqual(t.totalSeconds, 120)
    }

    func testAMinuteSplitBetweenStagesTakesTheLargerShareThenTheLater() {
        let t = timeline(minutes: 3, [pred(.light, 0, 40), pred(.deep, 40, 60), pred(.light, 60, 90), pred(.rem, 90, 120)])
        XCTAssertEqual(t.minuteKinds().prefix(2).map { $0 }, [.stage(.light), .stage(.rem)])
        XCTAssertEqual(t.minuteKinds()[2], .unavailable)
    }

    // MARK: Overlaps and duplicates

    func testRedeliveredPredictionsAreNotCountedTwice() {
        let once = [pred(.deep, 0, 600)]
        XCTAssertEqual(timeline(minutes: 10, once + once + once), timeline(minutes: 10, once))
        XCTAssertEqual(timeline(minutes: 10, once + once).seconds(of: .stage(.deep)), 600)
        var record = SleepStagingRecord.unavailable(.pending)
        record.attach(once, from: identity)
        record.attach(once, from: identity)
        XCTAssertEqual(record.predictions.count, 1)
    }

    func testALaterPredictionReplacesTheOverlappedPartOfAnEarlierOne() {
        // The provider revises real-time output after the session.
        let t = timeline(minutes: 10, [pred(.deep, 0, 600, issued: 100), pred(.light, 120, 300, issued: 200)])
        XCTAssertEqual(t.seconds(of: .stage(.deep)), 420)
        XCTAssertEqual(t.seconds(of: .stage(.light)), 180)
        XCTAssertEqual(t.segments.reduce(0) { $0 + $1.seconds }, 600)
    }

    func testOverlapResolutionDoesNotDependOnInputOrder() {
        let a = pred(.deep, 0, 600, issued: 100)
        let b = pred(.light, 120, 300, issued: 200)
        XCTAssertEqual(timeline(minutes: 10, [a, b]), timeline(minutes: 10, [b, a]))
    }

    func testEqualIssueTimeLetsTheLaterStartWin() {
        let t = timeline(minutes: 2, [pred(.rem, 0, 90, issued: 5), pred(.light, 60, 120, issued: 5)])
        XCTAssertEqual(t.seconds(of: .stage(.rem)), 60)
        XCTAssertEqual(t.seconds(of: .stage(.light)), 60)
    }

    func testRandomisedOverlapsAlwaysReconcileWithTheInterval() {
        var state: UInt64 = 42
        func next() -> Double { state = state &* 6364136223846793005 &+ 1442695040888963407; return Double(state >> 33) / Double(1 << 31) }
        let stages = SleepStage.allCases
        var ps: [SleepStagePrediction] = []
        for _ in 0..<200 {
            let a = next() * 3900 - 150
            ps.append(pred(stages[Int(next() * 4) % 4], a, a + 20 + next() * 200, issued: next() * 1000))
        }
        let t = timeline(minutes: 60, ps)
        XCTAssertEqual(t.totalSeconds, 3600)
        XCTAssertEqual(t.segments.reduce(0) { $0 + $1.seconds }, 3600)
        XCTAssertEqual(t.segments.first?.startSecond, 0)
        XCTAssertEqual(t.segments.last?.endSecond, 3600)
        for (x, y) in zip(t.segments, t.segments.dropFirst()) { XCTAssertEqual(x.endSecond, y.startSecond) }
    }

    // MARK: Missing and unusable input

    func testPredictionWithNoAudioBehindItIsNotPlaced() {
        let t = timeline(minutes: 2, [pred(.deep, 0, 120, coverage: 0)])
        XCTAssertEqual(t.seconds(of: .stage(.deep)), 0)
        XCTAssertEqual(t.seconds(of: .unavailable), 120)
        let partly = timeline(minutes: 2, [pred(.deep, 0, 120, coverage: 0.4)])
        XCTAssertEqual(partly.seconds(of: .stage(.deep)), 120)
    }

    func testMalformedPredictionsAreIgnoredAndCounted() {
        let backwards = pred(.deep, 60, 60)
        let badProbabilities = pred(.light, 0, 60, probabilities: StageProbabilities(awake: 0.1, light: 0.1, deep: 0.1, rem: 0.1))
        let nan = pred(.rem, 0, 60, probabilities: StageProbabilities(awake: .nan, light: 0, deep: 0, rem: 1))
        let t = timeline(minutes: 2, [backwards, badProbabilities, nan, pred(.awake, 0, 30)])
        XCTAssertEqual(t.ignoredPredictions, 3)
        XCTAssertEqual(t.seconds(of: .stage(.awake)), 30)
        XCTAssertEqual(t.seconds(of: .stage(.deep)) + t.seconds(of: .stage(.light)) + t.seconds(of: .stage(.rem)), 0)
    }

    func testDigitalSilenceIsNotUsableInput() {
        XCTAssertFalse(SleepAudioPipeline.isUsableInput(rms: 0))
        XCTAssertFalse(SleepAudioPipeline.isUsableInput(rms: 1e-7))
        XCTAssertFalse(SleepAudioPipeline.isUsableInput(rms: .nan))
        XCTAssertFalse(SleepAudioPipeline.isUsableInput(rms: .infinity))
        XCTAssertTrue(SleepAudioPipeline.isUsableInput(rms: 3e-5), "a very quiet real room (about -90 dBFS) is usable")
    }

    // MARK: Providers are never mixed

    func testPredictionsFromAnotherProviderOrModelVersionAreRejected() {
        var record = SleepStagingRecord.unavailable(.pending)
        XCTAssertEqual(record.attach([pred(.light, 0, 60)], from: identity), 1)
        let other = StagingProviderIdentity(id: "other.provider", displayName: "Other", modelVersion: "9")
        XCTAssertEqual(record.attach([pred(.deep, 60, 120, provider: other)], from: other), 0, "a second provider cannot join this night")
        let newer = StagingProviderIdentity(id: identity.id, displayName: "Test", modelVersion: "2")
        XCTAssertEqual(record.attach([pred(.deep, 60, 120, provider: newer)], from: newer), 0)
        XCTAssertEqual(record.provider, identity)
        XCTAssertEqual(record.predictions.count, 1)
        XCTAssertEqual(record.rejectedPredictions, 2)
        var mislabelled = SleepStagingRecord.unavailable(.pending)
        XCTAssertEqual(mislabelled.attach([pred(.deep, 0, 60, provider: other)], from: identity), 0, "prediction tags must match the delivering provider")
        XCTAssertEqual(mislabelled.unavailableReason, .providerFailed)
    }

    func testAnEmptyProviderResultLeavesStagesUnavailable() {
        var record = SleepStagingRecord.unavailable(.pending, provider: identity)
        record.attach([], from: identity)
        let night = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: at(3600), bins: quietBins(60), clips: [], hasAudio: true, staging: record)
        XCTAssertEqual(night.stageSource, .unavailable(.insufficientAudio))
        XCTAssertEqual(night.summary.deepMinutes, 0)
    }

    // MARK: Persistence and legacy records

    func testNightWithPredictionsSurvivesEncoding() throws {
        let night = providerNight(minutes: 30, [pred(.light, 0, 900, probabilities: StageProbabilities(awake: 0, light: 0.7, deep: 0.2, rem: 0.1)),
                                                pred(.deep, 900, 1800)])
        let decoded = try JSONDecoder().decode(SleepNight.self, from: JSONEncoder().encode(night))
        XCTAssertEqual(decoded, night)
        XCTAssertEqual(decoded.stageSource, .provider(identity))
    }

    func testNightFromBeforeProvidersIsLabelledLegacyAndKeptAsRecorded() throws {
        var legacy = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: at(3600), bins: quietBins(60), clips: [], hasAudio: true)
        legacy.staging = nil
        legacy.summary.phases = [SleepPhaseSegment(phase: .awake, startMinute: 0, endMinute: 10), SleepPhaseSegment(phase: .deep, startMinute: 10, endMinute: 60)]
        legacy.summary.deepMinutes = 50
        legacy.summary.asleepMinutes = 50
        let data = try JSONEncoder().encode(legacy)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"staging\""), "old records have no staging key")
        let decoded = try JSONDecoder().decode(SleepNight.self, from: data)
        XCTAssertEqual(decoded.stageSource, .legacyRules)
        XCTAssertTrue(decoded.hasStageData)
        XCTAssertEqual(decoded.summary, legacy.summary, "a legacy record is not re-analysed")
        XCTAssertEqual(SleepAnalyzer.legacyLabel, "Legacy rule-based estimate")
    }

    func testAttachingResultsLaterRebuildsTheSavedNight() {
        let saved = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: at(3600), bins: quietBins(60), clips: [], hasAudio: true,
                                            staging: .unavailable(.pending, provider: identity))
        XCTAssertEqual(saved.stageSource, .unavailable(.pending))
        var record = SleepStagingRecord.unavailable(.pending, provider: identity)
        record.attach([pred(.light, 0, 3600)], from: identity)
        let updated = SleepAnalyzer.updating(saved, with: record)
        XCTAssertEqual(updated.stageSource, .provider(identity))
        XCTAssertEqual(updated.summary.lightMinutes, 60)
        XCTAssertEqual(updated.bins, saved.bins, "observations are untouched")
    }

    func testASessionSpanningMidnightKeepsItsDurationsAndClock() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 10, day: 20, hour: 23, minute: 30))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 10, day: 21, hour: 7, minute: 30))!
        var ps: [SleepStagePrediction] = []
        for i in 0..<960 {
            ps.append(SleepStagePrediction(start: start.addingTimeInterval(Double(i) * 30), end: start.addingTimeInterval(Double(i + 1) * 30),
                                           stage: i < 40 ? .awake : .light, providerID: identity.id, modelVersion: identity.modelVersion,
                                           probabilities: nil, inputQuality: .notReported, issuedAt: end))
        }
        var record = SleepStagingRecord.unavailable(.pending, provider: identity)
        record.attach(ps, from: identity)
        let night = SleepAnalyzer.makeNight(id: UUID(), start: start, end: end, bins: quietBins(480), clips: [], hasAudio: true, staging: record)
        XCTAssertEqual(night.summary.inBedMinutes, 480)
        XCTAssertEqual(night.summary.awakeMinutes, 20)
        XCTAssertEqual(night.summary.lightMinutes, 460)
        let midnight = night.date(atMinute: 30)
        XCTAssertEqual(calendar.component(.hour, from: midnight), 0)
        XCTAssertEqual(calendar.component(.day, from: midnight), 21)
    }

    // MARK: Apple Health

    func testHealthGetsStagesOnlyFromProviderPredictions() {
        let unavailable = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: at(3600), bins: quietBins(60), clips: [], hasAudio: true)
        XCTAssertEqual(SleepHealth.sampleSpecs(for: unavailable).map(\.value), [.inBed])

        var legacy = unavailable
        legacy.staging = nil
        legacy.summary.phases = [SleepPhaseSegment(phase: .deep, startMinute: 0, endMinute: 60)]
        XCTAssertEqual(SleepHealth.sampleSpecs(for: legacy).map(\.value), [.inBed], "legacy rule-based Deep is not exported")

        let predicted = providerNight(minutes: 60, [pred(.awake, 0, 300), pred(.deep, 300, 1800), pred(.rem, 1800, 2400),
                                                    pred(.awake, 2400, 2700), pred(.light, 2700, 3600)])
        let values = SleepHealth.sampleSpecs(for: predicted).map(\.value)
        XCTAssertEqual(values, [.inBed, .asleepDeep, .asleepREM, .awake, .asleepCore])

        let timeOnly = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: at(3600), bins: [], clips: [], hasAudio: false)
        XCTAssertEqual(SleepHealth.sampleSpecs(for: timeOnly).map(\.value), [.inBed, .asleepUnspecified])
    }

    // MARK: Evaluation metrics

    func testEvaluationMetricsOnAKnownConfusion() {
        // Reference: 10 min light, 10 min deep, 10 min rem. Provider: light right, deep half light, rem unavailable.
        let reference = timeline(minutes: 30, [pred(.light, 0, 600), pred(.deep, 600, 1200), pred(.rem, 1200, 1800)])
        let predicted = timeline(minutes: 30, [pred(.light, 0, 900), pred(.deep, 900, 1200)])
        let e = StagingEvaluation(reference: reference, predicted: predicted)
        XCTAssertEqual(e.comparedSeconds, 1200)
        XCTAssertEqual(e.providerUnavailableSeconds, 600)
        XCTAssertEqual(e.usableCoverage ?? 0, 2.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(e.recall(.light) ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(e.recall(.deep) ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertNil(e.recall(.awake))
        XCTAssertEqual(e.precision(.light) ?? 0, 600.0 / 900, accuracy: 1e-9)
        XCTAssertEqual(e.precision(.deep) ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(e.durationErrorSeconds(.light), 300)
        XCTAssertEqual(e.durationErrorSeconds(.deep), -300)
        XCTAssertEqual(e.durationErrorSeconds(.rem), -600)
        XCTAssertNotNil(e.kappa)
    }
}
