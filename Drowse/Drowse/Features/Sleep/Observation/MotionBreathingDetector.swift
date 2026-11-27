import Foundation

// MARK: - Breathing from the phone's accelerometer
//
// With the phone on the mattress near the sleeper, breathing moves the bed by a fraction of a milli-g at 0.1-0.6 Hz
// (6-36 breaths/min). Fan and air-conditioner noise is sound; it does not move the mattress, so this channel keeps working
// where the microphone cannot hear breathing. Research on mattress/accelerometer respiration (ballistocardiographic
// respiratory-rate algorithms: mean error ~1.3 breaths/min, ~93% detection in clinical data) supports the principle; a
// phone lying on a mattress is less established, so this detector must find a rhythm in the data itself and refuses to
// report one it cannot show. When the phone is not on the bed (table, floor) it finds nothing and the audio path remains.
//
// Pipeline: raw samples (about 10 Hz) -> per-axis band-pass 0.1-0.6 Hz (`BreathBandFilter`, continuous across minutes)
// -> per minute: principal axis -> spectral peak (rate, prominence, sharpness) + time-domain breaths (interval mean and
// variation, coverage). A minute is "detected" only if all of these agree. Thresholds are provisional; the noise floor
// was measured on a real iPhone at rest (docs/sleep-science.md).

/// Stateful 0.1-0.6 Hz band-pass for one axis: 2nd-order high-pass at 0.1 Hz, 4th-order low-pass at 0.6 Hz (Butterworth).
nonisolated struct BreathBandFilter {
    private struct Biquad {
        var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        init(highPass: Bool, hz: Double, fs: Double, q: Double) {
            let w = 2 * Double.pi * hz / fs, alpha = sin(w) / (2 * q), a0 = 1 + alpha, c = cos(w)
            if highPass { b0 = (1 + c) / 2 / a0; b1 = -(1 + c) / a0; b2 = (1 + c) / 2 / a0 }
            else { b0 = (1 - c) / 2 / a0; b1 = (1 - c) / a0; b2 = (1 - c) / 2 / a0 }
            a1 = -2 * c / a0; a2 = (1 - alpha) / a0
        }
        mutating func step(_ x: Double) -> Double {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return y
        }
    }

    private var hp: Biquad, lp1: Biquad, lp2: Biquad

    init(sampleRate fs: Double = 10, lowHz: Double = 0.10, highHz: Double = 0.60) {
        hp = Biquad(highPass: true, hz: lowHz, fs: fs, q: 0.7071)
        lp1 = Biquad(highPass: false, hz: highHz, fs: fs, q: 0.5412)
        lp2 = Biquad(highPass: false, hz: highHz, fs: fs, q: 1.3066)
    }

    mutating func step(_ x: Double) -> Double { lp2.step(lp1.step(hp.step(x))) }
}

nonisolated enum MotionBreathingDetector {
    enum Status: String, Codable, Sendable {
        case detected
        /// Fewer than `minSamples` readings in the minute (gap, start or stop).
        case insufficientSamples
        /// Band-passed motion is below the sensor's noise floor: the phone is not on the bed, or breathing is invisible.
        case tooWeak
        /// No clear spectral peak: movement, rolling, or just noise.
        case notRhythmic
        /// A spectral peak exists but fewer than `minBreaths` individual breaths agree with it.
        case tooFewBreaths
    }

    struct Config: Equatable, Sendable {
        var minSamples = 540
        var bandLowHz = 0.10, bandHighHz = 0.60
        /// Band-passed RMS (g) of the principal axis must exceed this. Measured on an iPhone at rest (15 quiet minutes):
        /// noise RMS 0.0002-0.0008 g, median 0.0003 g.
        var minRMSg = 0.0004
        /// Peak power / median power over the band. Real noise reached 9.9 (median 4.6); 18 is well above it.
        var minProminence = 18.0
        /// Share of band power within +/-0.03 Hz of the peak. Real noise reached 0.39 (median 0.25).
        var minSharpness = 0.50
        var minBreaths = 5
        /// Share of 10 s windows containing a breath.
        var minCoverage = 0.8
        /// Spectral rate and breath-interval rate must agree within this fraction.
        var rateAgreement = 0.25
        var minRateBPM = 6.0, maxRateBPM = 36.0
    }

    struct Result: Equatable, Sendable {
        var status: Status
        var rateBPM: Double?
        var meanInterval: Double?
        var intervalCV: Double?
        var coverage: Double
        var prominence: Double
        var sharpness: Double
        var rms: Double
        var breaths: Int
    }

    private static func empty(_ s: Status, rms: Double = 0, prominence: Double = 0, sharpness: Double = 0) -> Result {
        Result(status: s, rateBPM: nil, meanInterval: nil, intervalCV: nil, coverage: 0, prominence: prominence,
               sharpness: sharpness, rms: rms, breaths: 0)
    }

    /// `axes`: band-passed samples of x, y, z for one minute (equal lengths). `seconds`: the minute's duration.
    static func analyze(axes: [[Double]], seconds: Double = 60, config c: Config = Config()) -> Result {
        guard axes.count == 3, let n = axes.first?.count, n >= c.minSamples, axes.allSatisfy({ $0.count == n }) else {
            return empty(.insufficientSamples)
        }
        let fs = Double(n) / seconds
        let x = principal(axes)
        let rms = (x.reduce(0) { $0 + $1 * $1 } / Double(n)).squareRoot()
        guard rms.isFinite, rms >= c.minRMSg else { return empty(.tooWeak, rms: rms.isFinite ? rms : 0) }

        // Spectrum over the breathing band (Hann window, 0.005 Hz grid).
        let window = (0..<n).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1)) }
        let xw = zip(x, window).map { $0 * $1 }
        var freqs: [Double] = [], power: [Double] = []
        var f = c.bandLowHz
        while f <= c.bandHighHz + 1e-9 {
            var re = 0.0, im = 0.0
            for (i, v) in xw.enumerated() { let t = 2 * Double.pi * f * Double(i) / fs; re += v * cos(t); im += v * sin(t) }
            freqs.append(f); power.append(re * re + im * im); f += 0.005
        }
        let sorted = power.sorted()
        let median = max(sorted[sorted.count / 2], 1e-18)
        guard let pk = power.indices.max(by: { power[$0] < power[$1] }) else { return empty(.notRhythmic, rms: rms) }
        let prominence = power[pk] / median
        let total = power.reduce(0, +)
        let near = zip(freqs, power).filter { abs($0.0 - freqs[pk]) <= 0.03 }.reduce(0) { $0 + $1.1 }
        let sharpness = total > 0 ? near / total : 0
        let specRate = freqs[pk] * 60
        guard prominence >= c.minProminence, sharpness >= c.minSharpness, specRate >= c.minRateBPM, specRate <= c.maxRateBPM else {
            return empty(.notRhythmic, rms: rms, prominence: prominence, sharpness: sharpness)
        }

        // Individual breaths: local maxima, at least 60% of the expected period apart, above half the RMS.
        let minGap = max(3, Int((0.6 * fs * 60 / specRate).rounded()))
        var peaks: [Int] = []
        for i in 1..<(n - 1) where x[i] > 0.5 * rms && x[i] >= x[i - 1] && x[i] > x[i + 1] {
            let lo = max(0, i - minGap / 2), hi = min(n - 1, i + minGap / 2)
            guard x[i] >= x[lo...hi].max()! else { continue }
            if let last = peaks.last, i - last < minGap { if x[i] > x[last] { peaks[peaks.count - 1] = i }; continue }
            peaks.append(i)
        }
        guard peaks.count >= c.minBreaths else {
            return Result(status: .tooFewBreaths, rateBPM: nil, meanInterval: nil, intervalCV: nil, coverage: 0,
                          prominence: prominence, sharpness: sharpness, rms: rms, breaths: peaks.count)
        }
        let intervals = zip(peaks.dropFirst(), peaks).map { Double($0 - $1) / fs }
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        let sd = (intervals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(intervals.count)).squareRoot()
        let windows = Int(seconds / 10)
        var covered = 0
        for w in 0..<windows {
            let a = Int(Double(w) * 10 * fs), b = min(n, Int(Double(w + 1) * 10 * fs))
            if peaks.contains(where: { $0 >= a && $0 < b }) { covered += 1 }
        }
        let coverage = Double(covered) / Double(max(1, windows))
        let intervalRate = 60 / mean
        guard coverage >= c.minCoverage, abs(intervalRate - specRate) <= c.rateAgreement * specRate else {
            return Result(status: .tooFewBreaths, rateBPM: nil, meanInterval: nil, intervalCV: nil, coverage: coverage,
                          prominence: prominence, sharpness: sharpness, rms: rms, breaths: peaks.count)
        }
        return Result(status: .detected, rateBPM: specRate, meanInterval: mean, intervalCV: mean > 0 ? sd / mean : nil,
                      coverage: coverage, prominence: prominence, sharpness: sharpness, rms: rms, breaths: peaks.count)
    }

    /// Projects the three axes on their dominant direction of variation (power iteration on the 3x3 covariance).
    private static func principal(_ axes: [[Double]]) -> [Double] {
        let n = axes[0].count
        let mean = axes.map { $0.reduce(0, +) / Double(n) }
        var cov = [[Double]](repeating: [0, 0, 0], count: 3)
        for i in 0..<3 { for j in 0..<3 {
            var s = 0.0; for k in 0..<n { s += (axes[i][k] - mean[i]) * (axes[j][k] - mean[j]) }
            cov[i][j] = s / Double(n)
        } }
        var v = [1.0, 1.0, 1.0]
        for _ in 0..<30 {
            var w = [0.0, 0.0, 0.0]
            for i in 0..<3 { for j in 0..<3 { w[i] += cov[i][j] * v[j] } }
            let norm = max((w[0] * w[0] + w[1] * w[1] + w[2] * w[2]).squareRoot(), 1e-30)
            v = w.map { $0 / norm }
        }
        return (0..<n).map { k in (axes[0][k] - mean[0]) * v[0] + (axes[1][k] - mean[1]) * v[1] + (axes[2][k] - mean[2]) * v[2] }
    }
}
