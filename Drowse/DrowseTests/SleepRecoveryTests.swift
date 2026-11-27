import XCTest
@testable import Drowse

/// A night that ended because the app was terminated: the recorded part is kept, the missing interval is explicit
/// (No data) and never counts as recorded time or as sleep.
final class SleepRecoveryTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func breathing() -> SleepMinute {
        var m = SleepMinute()
        m.level = 0.3; m.peak = 0.3; m.audioSeconds = 60; m.clippedFraction = 0; m.motion = 0; m.motionSamples = 600
        m.breathEventStatus = BreathEventDetector.Status.detected.rawValue
        m.breathCount = 15; m.breathIntervalMean = 4; m.breathIntervalCV = 0.12; m.breathCoverage = 1; m.breathContrast = 10
        m.breathingStatus = BreathingDetector.Status.detected.rawValue; m.breathingRate = 15; m.breathingPeriodicity = 0.55
        return m
    }

    private func checkpoint(minutes: Int) -> SleepCheckpoint {
        SleepCheckpoint(id: UUID(), start: t0, lastUpdate: t0.addingTimeInterval(Double(minutes) * 60 + 20), hasAudio: true,
                        bins: Array(repeating: breathing(), count: minutes), clips: [])
    }

    private func recover(_ cp: SleepCheckpoint, noticedAfterMinutes: Double, log: [[String: Any]] = []) -> SleepNight {
        let stop = SleepRecordingStop.make(checkpoint: cp, noticedAt: cp.lastUpdate.addingTimeInterval(noticedAfterMinutes * 60), lastStatus: log)
        var night = SleepAnalyzer.makeNight(id: cp.id, start: cp.start, end: stop.gapEnd, bins: cp.bins, clips: [], hasAudio: true)
        night.recordingStop = stop
        return night
    }

    func testMissingIntervalIsKeptAsNoDataAndNeverAsSleep() {
        let night = recover(checkpoint(minutes: 196), noticedAfterMinutes: 135)
        XCTAssertEqual(night.recordedMinutes, 196)
        XCTAssertEqual(night.sessionMinutes, 196 + 135)
        XCTAssertTrue(night.bins[196...].allSatisfy { !$0.covered })
        let stages = SleepStageRuleEngine.analyze(bins: night.bins, start: night.start)
        XCTAssertTrue(stages[197...].allSatisfy { $0.stage == .noData })
        let sleep = try? XCTUnwrap(night.estimatedSleepMinutes)
        XCTAssertLessThanOrEqual(sleep ?? .max, night.recordedMinutes)
        XCTAssertEqual(SleepStageRuleEngine.minutes(stages, .light), sleep)
    }

    func testGapIsCappedWhenTheAppIsReopenedDaysLater() {
        let cp = checkpoint(minutes: 60)
        let night = recover(cp, noticedAfterMinutes: 3 * 24 * 60)
        XCTAssertEqual(night.recordingStop?.gapEnd, cp.lastUpdate.addingTimeInterval(SleepRecordingStop.maxGap))
        XCTAssertEqual(night.recordedMinutes, 60)
    }

    func testLastStateComesFromTheSessionsLastHeartbeatNotFromTheRelaunch() {
        let log: [[String: Any]] = [
            ["event": "heartbeat", "t": "a", "memoryMB": 41.5, "thermal": "nominal", "appState": "background"],
            ["event": "heartbeat", "t": "b", "memoryMB": 43.0, "thermal": "fair", "appState": "background", "engineRunning": true],
            ["event": "interruption-began", "reason": 0],
            ["event": "relaunch-found-unfinished-session"],
        ]
        let stop = SleepRecordingStop.make(checkpoint: checkpoint(minutes: 30), noticedAt: t0.addingTimeInterval(7200), lastStatus: log)
        XCTAssertEqual(stop.lastEvent, "interruption-began")
        XCTAssertEqual(stop.lastState?["t"], "b")
        XCTAssertEqual(stop.lastState?["memoryMB"], "43.0")
        XCTAssertEqual(stop.lastState?["thermal"], "fair")
    }

    func testNormallyStoppedNightsHaveNoStopMarkerAndRecordedEqualsCoveredMinutes() {
        var bins = Array(repeating: breathing(), count: 50)
        bins[10] = SleepMinute(covered: false)
        let night = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: t0.addingTimeInterval(50 * 60), bins: bins, clips: [], hasAudio: true)
        XCTAssertNil(night.recordingStop)
        XCTAssertEqual(night.sessionMinutes, 50)
        XCTAssertEqual(night.recordedMinutes, 49)
    }

    func testOlderSavedNightsDecodeWithoutTheNewFields() throws {
        let night = SleepAnalyzer.makeNight(id: UUID(), start: t0, end: t0.addingTimeInterval(1800), bins: [breathing()], clips: [], hasAudio: true)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(night)) as? [String: Any])
        json.removeValue(forKey: "recordingStop")
        let decoded = try JSONDecoder().decode(SleepNight.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.recordingStop)
        var cp = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(checkpoint(minutes: 2))) as? [String: Any])
        cp.removeValue(forKey: "noticedAt")
        XCTAssertNil(try JSONDecoder().decode(SleepCheckpoint.self, from: JSONSerialization.data(withJSONObject: cp)).noticedAt)
    }
}
