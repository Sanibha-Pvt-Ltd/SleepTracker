import XCTest
@testable import Drowse

/// `MotionBreathingDetector` on synthetic accelerometer streams whose noise matches what an iPhone at rest measured
/// (band-passed RMS about 0.0003 g). Passing tests show the detector's behaviour on these signals; real breathing on a
/// real mattress has not been measured yet.
final class MotionBreathingDetectorTests: XCTestCase {
    private struct RNG {
        var s: UInt64
        mutating func u() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / Double(1 << 53) }
        mutating func g() -> Double { let a = max(u(), 1e-12), b = u(); return (-2 * log(a)).squareRoot() * cos(2 * .pi * b) }
    }

    /// Raw noise sigma that gives a 0.1-0.6 Hz band-passed RMS of about 0.0003 g at 10 Hz (measured ratio ~0.32).
    private let rawSigma = 0.00095

    /// Three minutes of 10 Hz samples; the detector sees the third (the filters have settled by then).
    private func lastMinute(seed: UInt64, extra: (Double, inout RNG) -> (x: Double, y: Double, z: Double)) -> MotionBreathingDetector.Result {
        var r = RNG(s: seed)
        var f = [BreathBandFilter](repeating: BreathBandFilter(), count: 3)
        var out: [[Double]] = [[], [], []]
        for i in 0..<1800 {
            let t = Double(i) / 10
            let e = extra(t, &r)
            let v = [0.1 + e.x + rawSigma * r.g(), -0.95 + e.y + rawSigma * r.g(), -0.3 + e.z + rawSigma * r.g()]
            for a in 0..<3 { let y = f[a].step(v[a]); if i >= 1200 { out[a].append(y) } }
        }
        return MotionBreathingDetector.analyze(axes: out)
    }

    private func breathing(rate: Double, amp: Double, jitter: Double) -> (Double, inout RNG) -> (x: Double, y: Double, z: Double) {
        var phase = 0.0, last = 0.0, inst = rate / 60
        return { t, r in
            let dt = t - last; last = t
            inst += (rate / 60 * (1 + jitter * (r.u() * 2 - 1)) - inst) * min(1, dt / 4)
            phase += 2 * .pi * inst * dt
            return (0, amp * 0.3 * sin(phase), amp * sin(phase))
        }
    }

    func testRegularBreathingAboveTheNoiseFloorIsDetectedWithItsRate() {
        for seed in 1...8 {
            let r = lastMinute(seed: UInt64(seed), extra: breathing(rate: 15, amp: 0.0020, jitter: 0.05))
            XCTAssertEqual(r.status, .detected, "seed \(seed): \(r)")
            XCTAssertEqual(r.rateBPM ?? 0, 15, accuracy: 0.8)
            XCTAssertLessThan(r.intervalCV ?? 1, 0.15)
        }
    }

    func testIrregularBreathingIsStillDetectedAndShowsHigherVariation() {
        var cvRegular: [Double] = [], cvIrregular: [Double] = []
        for seed in 1...8 {
            let a = lastMinute(seed: UInt64(seed), extra: breathing(rate: 15, amp: 0.0030, jitter: 0.02))
            let b = lastMinute(seed: UInt64(seed), extra: breathing(rate: 15, amp: 0.0030, jitter: 0.5))
            if a.status == .detected, let cv = a.intervalCV { cvRegular.append(cv) }
            if b.status == .detected, let cv = b.intervalCV { cvIrregular.append(cv) }
        }
        XCTAssertGreaterThanOrEqual(cvRegular.count, 7)
        XCTAssertGreaterThanOrEqual(cvIrregular.count, 5)
        XCTAssertGreaterThan(cvIrregular.reduce(0, +) / Double(cvIrregular.count), cvRegular.reduce(0, +) / Double(cvRegular.count))
    }

    func testPureNoiseIsNeverReportedAsBreathing() {
        var detected = 0
        for seed in 100..<200 { if lastMinute(seed: UInt64(seed), extra: { _, _ in (0, 0, 0) }).status == .detected { detected += 1 } }
        XCTAssertLessThanOrEqual(detected, 1, "false detections in 100 noise-only minutes")
    }

    func testBreathingBelowTheMeasuredNoiseFloorIsNotClaimed() {
        var detected = 0
        for seed in 1...10 { if lastMinute(seed: UInt64(seed), extra: breathing(rate: 15, amp: 0.0001, jitter: 0.05)).status == .detected { detected += 1 } }
        XCTAssertLessThanOrEqual(detected, 1)
    }

    func testARollOverOrFootstepIsNotBreathing() {
        // a sharp 2 s movement at 20 s: wideband, not a rhythm
        let r = lastMinute(seed: 3, extra: { t, _ in
            (0.05 * exp(-pow((t - 140) / 0.7, 2)), 0.08 * exp(-pow((t - 140) / 0.7, 2)), 0.1 * exp(-pow((t - 140) / 0.7, 2)))
        })
        XCTAssertNotEqual(r.status, .detected)
    }

    func testTooFewSamplesIsReportedNotGuessed() {
        let r = MotionBreathingDetector.analyze(axes: [[Double](repeating: 0, count: 300), [Double](repeating: 0, count: 300), [Double](repeating: 0, count: 300)])
        XCTAssertEqual(r.status, .insufficientSamples)
        XCTAssertNil(r.rateBPM)
    }

    func testBreathingRatesOutsideTheHumanRangeAreRejected() {
        let slow = lastMinute(seed: 5, extra: breathing(rate: 3, amp: 0.003, jitter: 0.02))
        XCTAssertNotEqual(slow.status, .detected)
    }
}
