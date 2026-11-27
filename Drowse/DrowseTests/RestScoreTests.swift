import XCTest
@testable import Drowse

final class RestScoreTests: XCTestCase {
    private func quiet() -> SleepMinute { var m = SleepMinute(); m.level = 0.3; m.motion = 0; return m }

    func testFullQuietNightAtTheGoalScoresHighWithoutAnyStage() throws {
        let s = try XCTUnwrap(RestScore.make(bins: Array(repeating: quiet(), count: 420), goalHours: 7))
        XCTAssertEqual(s.total, 100)
        XCTAssertEqual(s.duration, 50, accuracy: 1e-9)
    }

    func testOnlyRecordedMinutesCountAndShortNightsHaveNoScore() throws {
        var bins = Array(repeating: quiet(), count: 200)
        bins += Array(repeating: SleepMinute(covered: false), count: 200)    // gap after the app stopped: not recorded
        let s = try XCTUnwrap(RestScore.make(bins: bins, goalHours: 7))
        XCTAssertEqual(s.recordedMinutes, 200)
        XCTAssertEqual(s.duration, 200.0 / 420 * 50, accuracy: 1e-9, "missing time is never credited")
        XCTAssertNil(RestScore.make(bins: Array(repeating: quiet(), count: 59), goalHours: 7))
    }

    func testMovementSpeechAndSnoringLowerTheScoreAndCalmIsNotAsleep() throws {
        var bins = Array(repeating: quiet(), count: 420)
        for i in 0..<84 { bins[i].movement = 3 }                      // 20% active
        for i in 100..<184 { bins[i].snore = 0.9 }                    // 20% snoring
        let s = try XCTUnwrap(RestScore.make(bins: bins, goalHours: 7))
        XCTAssertEqual(s.activeMinutes, 84); XCTAssertEqual(s.snoreMinutes, 84)
        XCTAssertEqual(s.calm, 24, accuracy: 1e-9)
        XCTAssertEqual(s.snoring, 12, accuracy: 1e-9)
        XCTAssertLessThan(s.total, 100)
    }

    func testStageBasedScoreIsUsedOnlyWhereRealStagesExist() {
        let bins = Array(repeating: quiet(), count: 120)
        let night = SleepAnalyzer.makeNight(id: UUID(), start: Date(), end: Date().addingTimeInterval(7200), bins: bins, clips: [], hasAudio: true)
        XCTAssertFalse(night.hasStageData)
        XCTAssertEqual(night.displayScore, night.restScore?.total)
        XCTAssertNotNil(night.displayScore)
    }
}
