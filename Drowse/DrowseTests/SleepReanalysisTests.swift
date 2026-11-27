import XCTest
import HealthKit
@testable import Drowse

final class SleepReanalysisTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func steady(cv: Float = 0.04, periodicity: Float? = 0.8) -> SleepMinute {
        var m = SleepMinute()
        m.level = 0.3; m.peak = 0.3; m.audioSeconds = 60; m.clippedFraction = 0; m.motion = 0; m.motionSamples = 600
        m.breathEventStatus = BreathEventDetector.Status.detected.rawValue
        m.breathCount = 15; m.breathIntervalMean = 4; m.breathIntervalCV = cv; m.breathCoverage = 1; m.breathContrast = 10
        m.breathingStatus = periodicity == nil ? BreathingDetector.Status.notPeriodic.rawValue : BreathingDetector.Status.detected.rawValue
        m.breathingRate = periodicity == nil ? nil : 15; m.breathingPeriodicity = periodicity
        return m
    }

    /// A saved night as the app stores it today: stages "unavailable" because no provider exists.
    private func savedNight(_ bins: [SleepMinute]) -> SleepNight {
        SleepAnalyzer.makeNight(id: UUID(), start: t0, end: t0.addingTimeInterval(Double(bins.count) * 60), bins: bins, clips: [], hasAudio: true)
    }

    private func tempStore() -> SleepReanalysisStore {
        SleepReanalysisStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("reanalysis-\(UUID().uuidString)"))
    }

    /// Light, a deep stretch, light: 110 minutes with Deep at 27%, inside the plausibility gates.
    private func plausibleBins() -> [SleepMinute] {
        Array(repeating: steady(cv: 0.12, periodicity: 0.55), count: 40) + Array(repeating: steady(), count: 30)
            + Array(repeating: steady(cv: 0.12, periodicity: 0.55), count: 40)
    }

    func testReanalysisRunsDespiteCachedUnavailableAndOldOffSetting() {
        UserDefaults.standard.set(false, forKey: "debug.experimentalStages")
        let night = savedNight(plausibleBins())
        guard case .unavailable = night.stageSource else { return XCTFail("fixture should carry the cached 'Stage unavailable' state") }
        let r = tempStore().reanalyse(night).result
        XCTAssertEqual(r.minutes(.deep), 30)
        XCTAssertEqual(r.engineVersion, SleepStageRuleConfig().version)
    }

    func testOriginalNightIsNeverChangedAndRepeatedRunsDoNotDuplicate() throws {
        let night = savedNight(plausibleBins())
        let before = try JSONEncoder().encode(night)
        let store = tempStore()
        let first = store.reanalyse(night)
        let second = store.reanalyse(night)
        let third = store.reanalyse(night)
        XCTAssertTrue(first.isNewVersion)
        XCTAssertFalse(second.isNewVersion); XCTAssertFalse(third.isNewVersion)
        XCTAssertEqual(store.versions(for: night.id).count, 1)
        XCTAssertEqual(store.latest(for: night.id)?.analysedMinutes, 110)
        XCTAssertEqual(store.latest(for: night.id)?.totalOfStages, 110)
        XCTAssertEqual(night, try JSONDecoder().decode(SleepNight.self, from: before))
    }

    func testChangedMeasurementsStoreANewVersionAndKeepTheOldOne() {
        var night = savedNight(plausibleBins())
        let store = tempStore()
        store.reanalyse(night)
        night.bins = Array(repeating: steady(cv: 0.12, periodicity: 0.55), count: 110)
        let out = store.reanalyse(night)
        XCTAssertTrue(out.isNewVersion)
        XCTAssertEqual(out.result.version, 2)
        let all = store.versions(for: night.id)
        XCTAssertEqual(all.map(\.version), [1, 2])
        XCTAssertEqual(all[0].minutes(.deep), 30)
        XCTAssertEqual(all[1].minutes(.light), 110)
    }

    func testNothingAfterTheRecordingStoppedIsAnalysed() {
        let recorded = steady()
        let cp = SleepCheckpoint(id: UUID(), start: t0, lastUpdate: t0.addingTimeInterval(30 * 60 + 20), hasAudio: true,
                                 bins: Array(repeating: recorded, count: 30), clips: [])
        let stop = SleepRecordingStop.make(checkpoint: cp, noticedAt: t0.addingTimeInterval(5 * 3600), lastStatus: [])
        var night = SleepAnalyzer.makeNight(id: cp.id, start: t0, end: stop.gapEnd, bins: cp.bins, clips: [], hasAudio: true)
        night.recordingStop = stop
        XCTAssertGreaterThan(night.bins.count, 250, "the saved night is padded with missing minutes up to the reopen time")
        let r = SleepReanalysis.make(night: night)
        XCTAssertEqual(r.analysedMinutes, 31)   // 30 min 20 s -> the 31st minute is partial
        XCTAssertEqual(r.analysedEnd, cp.lastUpdate)
        XCTAssertLessThanOrEqual(r.outputs.last!.end, cp.lastUpdate)
        XCTAssertEqual(r.totalOfStages, r.analysedMinutes)
        XCTAssertEqual(r.minutes(.noData), 1)       // the partial minute has no recorded audio: No data, never a stage
    }

    func testMissingInputsAreReportedAndNeverFilled() {
        var old = steady(); old.breathEventStatus = nil; old.breathIntervalCV = nil; old.breathIntervalMean = nil
        let night = savedNight(Array(repeating: old, count: 30))
        let r = SleepReanalysis.make(night: night)
        XCTAssertEqual(r.inputs.minutesWithBreathEvents, 0)
        XCTAssertEqual(r.minutes(.unavailable), 30)
        XCTAssertTrue(r.inputs.limitations.contains { $0.contains("breath-event") })
        XCTAssertTrue(r.inputs.limitations.contains { $0.contains("No raw audio") })
        XCTAssertTrue(r.unavailableReasons.allSatisfy { $0.reason.contains("Breath events were not measured") })
    }

    func testComparisonTotalsMatchTheAnalysedTimeline() {
        var bins = Array(repeating: steady(), count: 25)
        bins[10] = SleepMinute(covered: false)
        let night = savedNight(bins)
        let r = SleepReanalysis.make(night: night)
        let c = ReanalysisComparison.make(night: night, reanalysis: r)
        XCTAssertTrue(c.totalsMatchTimeline)
        XCTAssertNil(c.originalMinutes, "the original saved analysis had no stages")
        XCTAssertEqual(c.reanalysedMinutes.values.reduce(0, +), 25)
        XCTAssertEqual(r.minutes(.noData), 1)
    }

    func testReanalysisStaysOutOfHealthExport() {
        let night = savedNight(Array(repeating: steady(), count: 40))
        let before = SleepHealth.sampleSpecs(for: night).map(\.value)
        _ = SleepReanalysis.make(night: night)
        XCTAssertEqual(SleepHealth.sampleSpecs(for: night).map(\.value), before)
        XCTAssertEqual(before, [.inBed])
    }
}
