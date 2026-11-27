import XCTest
@testable import Drowse

/// Tests for the live background-noise tracker and sound-event detector. They feed deterministic one-second
/// loudness windows in dBFS. They verify software behaviour against the stated thresholds, not real-night accuracy.
@MainActor
final class SleepNoiseTrackerTests: XCTestCase {
    private let quiet: Float = -60
    private let cooler: Float = -42          // 18 dB above the quiet room

    // MARK: Simulation helper

    private struct Sim {
        var tracker = SleepNoiseTracker()
        var events: [SleepNoiseTracker.Event] = []
        var changes: [SleepNoiseTracker.RoomChange] = []
        var t: TimeInterval = 0
        /// Off for exact-boundary tests, where jitter would blur the dB threshold being tested.
        var jitterOn = true
        var floors: [(t: TimeInterval, db: Float)] = []

        static func jitter(_ t: TimeInterval) -> Float {
            var x = UInt64(t) &* 6364136223846793005 &+ 1442695040888963407
            x ^= x >> 29
            return (Float(x % 1000) / 1000 - 0.5) * 1.6      // ±0.8 dB
        }

        mutating func feed(_ db: Float) {
            let out = tracker.add(db: db + (jitterOn ? Self.jitter(t) : 0), at: t)
            events += out.events
            if let c = out.roomChange { changes.append(c) }
            if let f = tracker.floorDB { floors.append((t, f)) }
            t += 1
        }

        mutating func run(seconds: Int, _ level: (Int) -> Float) {
            for s in 0..<seconds { feed(level(s)) }
        }

        mutating func run(seconds: Int, level: Float) { run(seconds: seconds) { _ in level } }

        mutating func skip(seconds: TimeInterval) { t += seconds }     // no observations: an interruption
    }

    // MARK: 1-4: cooler starts, runs, stops, runs all night

    func testCoolerStartsAfterHoursOfQuiet() {
        var s = Sim()
        s.run(seconds: 4 * 3600, level: quiet)
        let startedAt = s.t
        s.run(seconds: 3 * 3600, level: cooler)
        XCTAssertEqual(s.changes.count, 1)
        let change = try! XCTUnwrap(s.changes.first)
        XCTAssertEqual(change.confirmedAt - change.startedAt, 119, accuracy: 0.5,
                       "120 real one-second observations: first at startedAt, last at confirmedAt")
        XCTAssertEqual(change.startedAt, startedAt, accuracy: 0.5, "the start is the first elevated window, not back-dated")
        XCTAssertEqual(change.deltaDB, 18, accuracy: 3)
        XCTAssertTrue(s.events.isEmpty, "the cooler's own step must not appear as sound events")
        XCTAssertEqual(try! XCTUnwrap(s.tracker.floorDB), cooler, accuracy: 2.5)
    }

    func testCoolerRunsContinuouslyForHoursStaysBackground() {
        var s = Sim()
        s.run(seconds: 3600, level: quiet)
        s.run(seconds: 4 * 3600, level: cooler)
        let after = s.floors.filter { $0.t > 4000 }.map(\.db)
        XCTAssertLessThan((after.max() ?? 0) - (after.min() ?? 0), 3, "the floor must not oscillate between baselines")
        XCTAssertEqual(s.changes.count, 1)
        XCTAssertTrue(s.events.isEmpty)
    }

    func testCoolerTurnsOff() {
        var s = Sim()
        s.run(seconds: 3600, level: quiet)
        s.run(seconds: 3 * 3600, level: cooler)
        let offAt = s.t
        s.run(seconds: 3600, level: quiet)
        XCTAssertEqual(s.changes.count, 1, "switching off is not a room change")
        XCTAssertTrue(s.events.isEmpty, "going quieter must not create events")
        let recovered = s.floors.first { $0.t > offAt && $0.db < quiet + 3 }
        XCTAssertNotNil(recovered)
        XCTAssertLessThan((recovered?.t ?? .infinity) - offAt, 120, "the floor follows the room back down")
    }

    func testCoolerRunsThroughoutTheNight() {
        var s = Sim()
        s.run(seconds: 8 * 3600, level: cooler)
        XCTAssertTrue(s.changes.isEmpty)
        XCTAssertTrue(s.events.isEmpty)
        XCTAssertEqual(try! XCTUnwrap(s.tracker.floorDB), cooler, accuracy: 2.5)
    }

    // MARK: 5-7: fan changes, transients, repeats

    func testFanSpeedChangesDoNotCreateRoomChangesOrEvents() {
        var s = Sim()
        s.run(seconds: 1200, level: quiet)
        for step in 0..<20 { s.run(seconds: 90, level: cooler + (step % 2 == 0 ? 0 : 4)) }   // +/-4 dB speed changes
        XCTAssertEqual(s.changes.count, 1, "only the initial switch-on")
        XCTAssertTrue(s.events.isEmpty)
    }

    func testShortDoorSlamIsOneVeryLoudEventAndNotABaseline() {
        var s = Sim()
        s.run(seconds: 1800, level: quiet)
        let floorBefore = try! XCTUnwrap(s.tracker.floorDB)
        s.run(seconds: 3, level: quiet + 30)
        s.run(seconds: 600, level: quiet)
        XCTAssertEqual(s.events.count, 1)
        XCTAssertEqual(s.events.first?.severity, .veryLoud)
        XCTAssertTrue(s.changes.isEmpty)
        XCTAssertEqual(try! XCTUnwrap(s.tracker.floorDB), floorBefore, accuracy: 2)
    }

    func testRepeatedShortNoisesNeverBecomeTheBaseline() {
        var s = Sim()
        s.run(seconds: 1200, level: quiet)
        for _ in 0..<60 { s.run(seconds: 5, level: quiet + 20); s.run(seconds: 5, level: quiet) }   // 5 s on, 5 s off
        XCTAssertTrue(s.changes.isEmpty)
        XCTAssertEqual(try! XCTUnwrap(s.tracker.floorDB), quiet, accuracy: 3)
        XCTAssertGreaterThanOrEqual(s.events.count, 50, "distinct short noises stay distinct events")
    }

    // MARK: 8: human events during a cooler

    func testHumanLikeEventsDuringCoolerAreNotSuppressed() {
        var s = Sim()
        s.run(seconds: 600, level: quiet)
        s.run(seconds: 600, level: cooler)                       // confirmed and absorbed
        XCTAssertEqual(s.changes.count, 1)
        let before = s.events.count
        for _ in 0..<5 {
            s.run(seconds: 120, level: cooler)
            s.run(seconds: 4, level: cooler + 20)                // a cough / rustle / word on top of the cooler
        }
        s.run(seconds: 60, level: cooler)
        XCTAssertEqual(s.events.count - before, 5)
        XCTAssertTrue(s.events.dropFirst(before).allSatisfy { $0.severity >= .loud })
    }

    // MARK: 9-10: start of recording, interruptions

    func testFirstThreeMinutesAreProvisional() {
        var s = Sim()
        s.run(seconds: 10, level: quiet)
        XCTAssertNil(s.tracker.floorDB, "no floor before enough data exists")
        s.run(seconds: 20, level: quiet)
        XCTAssertNotNil(s.tracker.floorDB)
        XCTAssertTrue(s.tracker.isProvisional(at: s.t))
        s.run(seconds: 3, level: quiet + 20)                    // placing the phone down
        s.run(seconds: 10, level: quiet)
        XCTAssertEqual(s.events.first?.provisional, true)
        s.run(seconds: 200, level: quiet)
        XCTAssertFalse(s.tracker.isProvisional(at: s.t))
    }

    func testInterruptionsAreNeverTreatedAsSilence() {
        var s = Sim()
        s.run(seconds: 600, level: cooler)
        let before = try! XCTUnwrap(s.tracker.floorDB)
        s.skip(seconds: 120)                                    // microphone lost for two minutes
        s.run(seconds: 600, level: cooler)
        XCTAssertEqual(try! XCTUnwrap(s.tracker.floorDB), before, accuracy: 2.5)
        XCTAssertTrue(s.events.isEmpty)
        XCTAssertTrue(s.changes.isEmpty)
    }

    func testLongGapResetsTheFloorInsteadOfInventingData() {
        var s = Sim()
        s.run(seconds: 600, level: quiet)
        s.skip(seconds: 900)
        XCTAssertNil({ var tr = s.tracker; _ = tr.add(db: quiet, at: s.t); return tr.floorDB }(), "history older than 5 minutes is gone")
    }

    func testNonFiniteWindowsAreTreatedAsMissing() {
        var s = Sim()
        s.run(seconds: 600, level: quiet)
        let out = s.tracker.add(db: .nan, at: s.t)
        XCTAssertTrue(out.events.isEmpty)
        s.t += 1
        s.run(seconds: 300, level: quiet)
        XCTAssertEqual(try! XCTUnwrap(s.tracker.floorDB), quiet, accuracy: 2)
    }

    // MARK: 12: boundaries

    func testShortRecordingsProduceNothingAndDoNotCrash() {
        var s = Sim()
        s.run(seconds: 0, level: quiet)
        XCTAssertNil(s.tracker.floorDB)
        s.run(seconds: 5, level: quiet)
        XCTAssertNil(s.tracker.floorDB)
        XCTAssertTrue(s.events.isEmpty && s.changes.isEmpty)
    }

    // MARK: 13: hysteresis and thresholds

    func testEventStartsAfterTwoWindowsAndEndsAfterThreeBelowThreePlusDB() {
        var s = Sim()
        s.run(seconds: 600, level: quiet)
        let floor = try! XCTUnwrap(s.tracker.floorDB)
        func burst(_ levels: [Float]) -> Int {
            let before = s.events.count
            for l in levels { s.feed(floor + l - Sim.jitter(s.t)) }     // cancel jitter for exact thresholds
            s.run(seconds: 10, level: floor)
            return s.events.count - before
        }
        XCTAssertEqual(burst([7]), 0, "one window above +6 is not an event")
        XCTAssertEqual(burst([7, 7]), 1, "two consecutive windows are")
        XCTAssertEqual(burst([5, 5, 5]), 0, "below +6 is not an event")
        XCTAssertEqual(burst([7, 7, 4, 4, 7, 7]), 1, "windows between +3 and +6 keep an event open, so this is one event")
        XCTAssertEqual(burst([7, 7, 2, 2, 7, 7]), 1, "two quiet windows are not enough to end it")
        XCTAssertEqual(burst([7, 7, 2, 2, 2, 7, 7]), 2, "three quiet windows end it, so the next burst is a new event")
    }

    func testSeverityBoundaries() {
        XCTAssertEqual(SleepNoiseTracker.severity(14.9), .event)
        XCTAssertEqual(SleepNoiseTracker.severity(15), .loud)
        XCTAssertEqual(SleepNoiseTracker.severity(24.9), .loud)
        XCTAssertEqual(SleepNoiseTracker.severity(25), .veryLoud)
    }

    // MARK: 14: a rise shorter than two minutes

    func testElevatedStretchShorterThanTwoMinutesIsNotAnAcceptedBaseline() {
        var s = Sim()
        s.run(seconds: 1800, level: quiet)
        let floorBefore = try! XCTUnwrap(s.tracker.floorDB)
        s.run(seconds: 90, level: cooler)
        s.run(seconds: 900, level: quiet)
        XCTAssertTrue(s.changes.isEmpty)
        XCTAssertEqual(try! XCTUnwrap(s.tracker.floorDB), floorBefore, accuracy: 2)
        XCTAssertEqual(s.events.count, 1, "the 90 s stretch is reported once, as a grouped event")
        XCTAssertGreaterThanOrEqual(s.events.first?.severity ?? .event, .loud)
    }

    // MARK: Issue 1: the >10 dB trigger is measured against the typical level before the change

    /// Quiet for 30 minutes, then `rise` dB louder for `seconds`, without jitter so the threshold is exact.
    private func riseRun(_ rise: Float, seconds: Int) -> Sim {
        var s = Sim()
        s.jitterOn = false
        s.run(seconds: 1800, level: quiet)
        s.run(seconds: seconds, level: quiet + rise)
        return s
    }

    func testRiseBoundaryNineTenTenPointOneFourteenDB() {
        XCTAssertEqual(riseRun(9, seconds: 300).changes.count, 0, "9 dB must not trigger")
        XCTAssertEqual(riseRun(10, seconds: 300).changes.count, 0, "exactly 10 dB is not MORE than 10 dB")
        XCTAssertEqual(riseRun(10.1, seconds: 300).changes.count, 1, "10.1 dB triggers")
        XCTAssertEqual(riseRun(14, seconds: 300).changes.count, 1, "14 dB triggers")
    }

    func testNineDBRiseWithRealisticNoiseNeverTriggers() {
        // The earlier version confirmed this: it compared against the 10th-percentile floor, which sits below the
        // typical level. With ±0.8 dB of ordinary variation the rise over the typical level stays under 10 dB.
        var s = Sim()
        s.run(seconds: 1800, level: quiet)
        s.run(seconds: 1200, level: quiet + 9)
        XCTAssertTrue(s.changes.isEmpty)
    }

    func testConfirmedChangeReportsTheRiseOverTheTypicalLevel() {
        let change = try! XCTUnwrap(riseRun(14, seconds: 300).changes.first)
        XCTAssertEqual(change.deltaDB, 14, accuracy: 0.01)
    }

    func testRiseIsMeasuredAgainstTheTypicalLevelNotTheTenthPercentileFloor() {
        // A room whose loudness varies: the median is -57 dBFS but the 10th-percentile floor is -60. A rise of 9 dB over
        // the typical level is already 12 dB over the floor, which the earlier version wrongly accepted.
        let pattern: [Float] = [-60, -60, -57, -57, -57, -57, -57, -57, -54, -54]
        func changes(rise: Float) -> Int {
            var s = Sim()
            s.jitterOn = false
            s.run(seconds: 1800) { pattern[$0 % 10] }
            s.run(seconds: 300) { pattern[$0 % 10] + rise }
            return s.changes.count
        }
        XCTAssertEqual(changes(rise: 9), 0)
        XCTAssertEqual(changes(rise: 10), 0)
        XCTAssertEqual(changes(rise: 10.1), 1)
    }

    // MARK: Issue 2: confirmation needs 120 real one-second observations

    func testConfirmationNeedsAtLeastOneHundredTwentySeconds() {
        for seconds in [100, 115, 118, 119] {
            XCTAssertTrue(riseRun(14, seconds: seconds).changes.isEmpty, "\(seconds) s must not confirm")
        }
        let s = riseRun(14, seconds: 120)
        let change = try! XCTUnwrap(s.changes.first, "120 s confirms")
        XCTAssertEqual(change.startedAt, 1800, accuracy: 0.001, "start is the first elevated window")
        XCTAssertEqual(change.confirmedAt, 1919, accuracy: 0.001, "the 120th window, 119 s after the first")
    }

    func testShortDropoutDoesNotMakeAStretchLookLonger() {
        var s = Sim()
        s.jitterOn = false
        s.run(seconds: 1800, level: quiet)
        s.run(seconds: 60, level: cooler)
        s.skip(seconds: 3)                                      // microphone dropout, no observations
        s.run(seconds: 59, level: cooler)                       // 119 observations over 122 s
        XCTAssertTrue(s.changes.isEmpty, "elapsed time must not stand in for observations")
        s.run(seconds: 1, level: cooler)                        // the 120th observation
        XCTAssertEqual(s.changes.count, 1)
    }

    func testLongGapRestartsTheCount() {
        var s = Sim()
        s.jitterOn = false
        s.run(seconds: 1800, level: quiet)
        s.run(seconds: 100, level: cooler)
        s.skip(seconds: 10)
        s.run(seconds: 100, level: cooler)
        XCTAssertTrue(s.changes.isEmpty, "two 100-observation stretches around a gap are not a 120 s change")
    }

    // MARK: Issue 3: setup noise in the first three minutes is uncertain, not wake evidence

    func testSetupNoiseIsKeptButOnlyUncertainEvidence() {
        var s = Sim()
        s.run(seconds: 20, level: quiet)
        s.run(seconds: 3, level: quiet + 20)                    // phone placed down
        s.run(seconds: 60, level: quiet)
        let setup = try! XCTUnwrap(s.events.first, "the event itself is kept")
        XCTAssertTrue(setup.provisional)
        XCTAssertEqual(setup.start, 20, accuracy: 0.001, "its timestamp is preserved")
        XCTAssertEqual(setup.evidence(snoreNearby: false), .uncertain)
    }

    func testProvisionalBoundaryAtExactlyThreeMinutes() {
        func firstEvent(burstAt second: Int) -> SleepNoiseTracker.Event {
            var s = Sim()
            s.jitterOn = false
            s.run(seconds: second, level: quiet)
            s.run(seconds: 3, level: quiet + 20)
            s.run(seconds: 30, level: quiet)
            return try! XCTUnwrap(s.events.first)
        }
        let before = firstEvent(burstAt: 179)
        let after = firstEvent(burstAt: 180)
        XCTAssertTrue(before.provisional, "starting at 179 s is still inside the first 3 minutes")
        XCTAssertFalse(after.provisional, "starting at 180 s is not")
        XCTAssertEqual(before.evidence(snoreNearby: false), .uncertain)
        XCTAssertEqual(after.evidence(snoreNearby: false), .movement, "normal classification resumes at 3 minutes")
    }

    func testSustainedActivityIsUncertainOnlyUntilThreeMinutesThenMovement() {
        var s = Sim()
        s.jitterOn = false
        s.run(seconds: 20, level: quiet)                        // the floor exists from 15 s
        for _ in 0..<20 { s.run(seconds: 4, level: quiet + 20); s.run(seconds: 16, level: quiet) }   // 400 s of activity
        let evidence = s.events.map { $0.evidence(snoreNearby: false) }
        XCTAssertEqual(evidence.count, 20, "no event is discarded")
        XCTAssertTrue(zip(s.events, evidence).allSatisfy { $0.provisional == ($1 == .uncertain) })
        XCTAssertGreaterThanOrEqual(evidence.filter { $0 == .movement }.count, 10, "activity after 3 minutes counts")
        XCTAssertEqual(evidence.filter { $0 == .uncertain }.count, 8, "bursts starting at 20...160 s")
        XCTAssertEqual(evidence.filter { $0 == .movement }.count, 12, "bursts starting at 180 s and later")
    }

    func testSnoringAndSmallEventsAreNeverMovementEvidence() {
        var s = Sim()
        s.jitterOn = false
        s.run(seconds: 600, level: quiet)
        s.run(seconds: 3, level: quiet + 8)                     // a +8 dB event: graded, but below movement strength
        s.run(seconds: 30, level: quiet)
        let small = try! XCTUnwrap(s.events.first)
        XCTAssertEqual(small.evidence(snoreNearby: false), .none)
        XCTAssertEqual(SleepNoiseTracker.Event(start: 0, end: 3, peakOverFloorDB: 20, severity: .loud, provisional: false)
            .evidence(snoreNearby: true), .none)
    }
}
