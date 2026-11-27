import Foundation

/// Finds individual breath-noise bursts in one minute of `BreathingEnvelope` frames, WITHOUT assuming they are regular.
///
/// `BreathingDetector` (autocorrelation) only answers "is there a steady rhythm?" and therefore rejects irregular
/// breathing by design. Irregular breathing is exactly what the REM rule needs, so detection and
/// regularity are separated: this detector reports *whether breaths were found and how reliably*; the variability of the
/// intervals between them is a separate measurement. A minute where breaths are not found reliably carries no breath
/// intervals at all (it can never be read as "irregular").
///
/// Method: normalise the envelope by the minute's median, clip transients, smooth over 0.3 s, take the 8 s moving mean as
/// the local baseline, and accept peaks that rise at least `minProminence` above the baseline, are at least
/// `minSeparation` apart (closer peaks, e.g. inhale + exhale of one breath, are merged into the larger one) and dip back
/// towards the baseline between each other. Detection quality = how many 10 s windows contain a breath (coverage) and how
/// far the peaks stand out from the frame-to-frame noise (contrast).
///
/// Limits (not solved): any burst-like noise at a breathing pace is counted (a ticking or cycling machine, a pet, a bed
/// partner); inhale and exhale are separate bursts and are merged only when closer than 2.2 s, so a long exhale can still
/// be counted as a second breath (rate too high, intervals look irregular) and rates above ~27/min cannot be measured;
/// quiet nasal breathing below the room's noise is not found at all.
nonisolated enum BreathEventDetector {
    struct Config: Equatable, Sendable {
        var frameRate: Double = 1 / BreathingEnvelope.frameSeconds
        /// Peak height above the local baseline, relative to the minute's median level (0.15 = 15%, about +1.2 dB).
        var minProminence: Float = 0.15
        /// Peaks closer than this (seconds) are one breath (inhale + exhale). Caps the measurable rate at ~27/min.
        var minSeparation: Double = 2.2
        /// Between two accepted peaks the envelope must come back below this share of the smaller peak's prominence.
        var dipFraction: Float = 0.5
        /// Median peak prominence must be at least this many times the frame-to-frame noise.
        var minContrast: Float = 4
        /// Detection needs at least this many breaths in the minute and breaths in this share of its 10 s windows.
        var minBreaths = 5
        var minCoverage: Float = 0.7
        var minCoverageFrames: Double = 0.9
        var transientFactor: Float = 4
        var maxTransientShare: Float = 0.15
    }

    enum Status: String, Codable, Sendable {
        case detected
        case tooFewBreaths          // fewer than `minBreaths` peaks
        case lowCoverage            // breaths only in part of the minute
        case lowContrast            // peaks barely above the frame-to-frame noise
        case transientsDominate
        case insufficientAudio
    }

    struct Result: Equatable, Sendable {
        var status: Status
        /// Peak times in seconds from the start of the minute (also when not detected, for inspection).
        var peaks: [Double]
        /// Intervals between consecutive peaks (s). Only filled when `status == .detected`.
        var intervals: [Double]
        var coverage: Float
        var contrast: Float

        var meanInterval: Double? { intervals.isEmpty ? nil : intervals.reduce(0, +) / Double(intervals.count) }
        /// Coefficient of variation of the intervals: the regularity measurement, separate from detection.
        var intervalCV: Double? {
            guard intervals.count >= 3, let m = meanInterval, m > 0 else { return nil }
            let v = intervals.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(intervals.count)
            return v.squareRoot() / m
        }
        var ratePerMinute: Double? { meanInterval.map { 60 / $0 } }
    }

    static func analyze(frames: [Float], expectedFrames: Int, hadGap: Bool, config c: Config = Config()) -> Result {
        func none(_ s: Status, peaks: [Double] = [], coverage: Float = 0, contrast: Float = 0) -> Result {
            Result(status: s, peaks: peaks, intervals: [], coverage: coverage, contrast: contrast)
        }
        guard !hadGap, Double(frames.count) >= c.minCoverageFrames * Double(expectedFrames),
              frames.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return none(.insufficientAudio) }
        let sorted = frames.sorted()
        let median = sorted[sorted.count / 2]
        guard median > 0 else { return none(.insufficientAudio) }
        var y = frames.map { $0 / median }
        if Float(y.filter { $0 > c.transientFactor }.count) / Float(y.count) > c.maxTransientShare { return none(.transientsDominate) }
        y = y.map { min($0, c.transientFactor) }

        let s = movingMean(y, half: 1)                                   // 0.3 s
        let base = movingMean(s, half: Int(4 * c.frameRate))            // 8 s
        let p = zip(s, base).map { $0 / max($1, 1e-6) - 1 }              // relative prominence

        // frame-to-frame noise of the smoothed envelope (robust)
        let diffs = zip(p.dropFirst(), p).map { abs($0 - $1) }.sorted()
        let noise = max(1e-4, 1.4826 * (diffs.isEmpty ? 0 : diffs[diffs.count / 2]))

        // candidate local maxima above the prominence floor
        var cands: [Int] = []
        for i in 1..<(p.count - 1) where p[i] >= c.minProminence && p[i] >= p[i - 1] && p[i] > p[i + 1] { cands.append(i) }
        // merge peaks closer than minSeparation (keep the larger), and require a dip between neighbours
        let sep = Int(c.minSeparation * c.frameRate)
        var peaks: [Int] = []
        for i in cands {
            if let last = peaks.last {
                let dip = p[last...i].min() ?? 0
                let needed = min(p[last], p[i]) * c.dipFraction
                if i - last < sep || dip > needed {
                    if p[i] > p[last] { peaks[peaks.count - 1] = i }
                    continue
                }
            }
            peaks.append(i)
        }
        let times = peaks.map { Double($0) / c.frameRate }
        let prominences = peaks.map { p[$0] }.sorted()
        let contrast = prominences.isEmpty ? 0 : prominences[prominences.count / 2] / noise
        let windows = max(1, Int((Double(p.count) / c.frameRate / 10).rounded(.down)))
        let covered = (0..<windows).filter { w in times.contains { $0 >= Double(w) * 10 && $0 < Double(w + 1) * 10 } }.count
        let coverage = Float(covered) / Float(windows)

        if peaks.count < c.minBreaths { return none(.tooFewBreaths, peaks: times, coverage: coverage, contrast: contrast) }
        if contrast < c.minContrast { return none(.lowContrast, peaks: times, coverage: coverage, contrast: contrast) }
        if coverage < c.minCoverage { return none(.lowCoverage, peaks: times, coverage: coverage, contrast: contrast) }
        let intervals = zip(times.dropFirst(), times).map { $0 - $1 }
        return Result(status: .detected, peaks: times, intervals: intervals, coverage: coverage, contrast: contrast)
    }

    private static func movingMean(_ x: [Float], half: Int) -> [Float] {
        guard half > 0, !x.isEmpty else { return x }
        var prefix = [Float](repeating: 0, count: x.count + 1)
        for i in 0..<x.count { prefix[i + 1] = prefix[i] + x[i] }
        return (0..<x.count).map { i in
            let lo = max(0, i - half), hi = min(x.count, i + half + 1)
            return (prefix[hi] - prefix[lo]) / Float(hi - lo)
        }
    }
}
