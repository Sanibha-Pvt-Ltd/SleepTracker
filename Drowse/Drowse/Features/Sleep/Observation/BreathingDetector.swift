import Foundation

/// Breathing-band envelope of the microphone signal: a steep band-pass over the breath-noise band (250-1,900 Hz, where
/// airflow noise sits), then RMS over fixed 100 ms frames.
///
/// Version 2 (`BreathExtractor.version`): a 4th-order Butterworth high-pass at 250 Hz and low-pass at 1,900 Hz, in
/// double precision. Version 1 was a single 2nd-order band-pass (Q 0.5, centre 700 Hz) whose gentle skirts let low-
/// frequency fan rumble leak in (only -12 dB at 84 Hz). On the recorded nights, with real fan noise, version 2 flagged
/// 0-1 of 24 noise-only minutes as breathing against 3-4 for version 1, and recovered more injected breaths at -6 dB
/// in-band SNR (81-86% against 60-67%); see docs/breathing-extraction.md. The frames feed `BreathingDetector` and
/// `BreathEventDetector`; the absolute level never matters because both normalise each minute by its own median.
nonisolated struct BreathingEnvelope {
    static let frameSeconds = 0.1

    private struct Biquad {
        var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        init(highPass: Bool, hz: Double, fs: Double, q: Double) {
            let w = 2 * Double.pi * min(hz, fs * 0.45) / fs, alpha = sin(w) / (2 * q), a0 = 1 + alpha, c = cos(w)
            if highPass { b0 = (1 + c) / 2 / a0; b1 = -(1 + c) / a0; b2 = (1 + c) / 2 / a0 }
            else { b0 = (1 - c) / 2 / a0; b1 = (1 - c) / a0; b2 = (1 - c) / 2 / a0 }
            a1 = -2 * c / a0; a2 = (1 - alpha) / a0
        }
        @inline(__always) mutating func step(_ x: Double) -> Double {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return y
        }
        mutating func reset() { x1 = 0; x2 = 0; y1 = 0; y2 = 0 }
    }

    private let frameLength: Int
    private var stages: [Biquad]
    private var acc = 0.0
    private var n = 0

    /// Memory is constant: four filter sections and one partial frame, whatever the recording length.
    init(sampleRate: Double, lowHz: Double = 250, highHz: Double = 1900) {
        frameLength = max(1, Int((sampleRate * Self.frameSeconds).rounded()))
        stages = [Biquad(highPass: true, hz: lowHz, fs: sampleRate, q: 0.5412), Biquad(highPass: true, hz: lowHz, fs: sampleRate, q: 1.3066),
                  Biquad(highPass: false, hz: highHz, fs: sampleRate, q: 0.5412), Biquad(highPass: false, hz: highHz, fs: sampleRate, q: 1.3066)]
    }

    /// Filters the samples and returns the RMS of every 100 ms frame completed by them.
    mutating func add(_ samples: UnsafeBufferPointer<Float>) -> [Float] {
        var out: [Float] = []
        out.reserveCapacity(samples.count / frameLength + 1)
        for s in samples {
            var y = Double(s)
            for i in 0..<4 { y = stages[i].step(y) }
            acc += y * y
            n += 1
            if n == frameLength {
                out.append(Float((acc / Double(n)).squareRoot()))
                acc = 0; n = 0
            }
        }
        return out
    }

    mutating func add(_ samples: [Float]) -> [Float] { samples.withUnsafeBufferPointer { add($0) } }

    /// After a gap (interruption, unusable input) the filter state and the partial frame are discarded.
    mutating func reset() {
        for i in 0..<4 { stages[i].reset() }
        acc = 0; n = 0
    }
}

/// Identifies the breathing-feature extractor that produced a night's `breath*` measurements, so a reanalysis can say
/// whether it recomputed them with a newer one.
nonisolated enum BreathExtractor {
    static let version = "breath-extractor-v2 (4th-order 250–1900 Hz band-pass)"
}

/// Looks for a breathing rhythm in one minute of envelope frames.
///
/// Method: normalise by the minute's median (loudness-independent), clip short transients, remove slow drift (8 s
/// moving mean), smooth (0.5 s), then search the normalised autocorrelation for its strongest peak at a period of
/// 1.5-10 s (6-40 breaths per minute) and require a second peak at twice that period. A minute with no such rhythm is
/// "not detected"; nothing is guessed. Steady noise (fan, AC) has no rhythm, so it is not breathing however loud it is.
///
/// Known limit: any machine that modulates its noise at a breathing-like rate (some CPAP devices, oscillating fans)
/// will look like breathing. Whose breathing it is (sleeper, bed partner, pet) cannot be told from sound.
nonisolated enum BreathingDetector {
    struct Config: Equatable, Sendable {
        var frameRate: Double = 1 / BreathingEnvelope.frameSeconds
        var minBPM: Double = 6
        var maxBPM: Double = 40
        /// Strength of the autocorrelation peak needed (0...1). Random noise stays well below it (see tests).
        var minPeriodicity: Float = 0.5
        /// Autocorrelation needed at twice the period, so a single bump is not called a rhythm.
        var minSecondPeak: Float = 0.2
        /// The autocorrelation must fall at least this far below the peak somewhere before it.
        var minSwing: Float = 0.5
        /// Share of the minute's frames that must exist and be gap-free.
        var minCoverage: Double = 0.9
        /// Frames above `transientFactor` x median count as transients (movement, door, cough).
        var transientFactor: Float = 4
        var maxTransientShare: Float = 0.15
    }

    enum Status: String, Codable, Sendable {
        case detected
        case notPeriodic          // valid audio, no repeating breathing-rate rhythm
        case flatSignal           // no modulation at all
        case transientsDominate   // too many loud events in the minute to see a rhythm
        case insufficientAudio    // missing/partial/gappy minute
    }

    struct Estimate: Equatable, Sendable {
        var status: Status
        /// Breaths per minute; only when `status == .detected`.
        var rateBPM: Float?
        /// Height of the autocorrelation peak (0...1); 0 when not computed.
        var periodicity: Float
        /// Relative modulation depth of the envelope (standard deviation / median); 0 when not computed.
        var modulation: Float
    }

    static func analyze(frames: [Float], expectedFrames: Int, hadGap: Bool, config: Config = Config()) -> Estimate {
        func none(_ s: Status, _ p: Float = 0, _ m: Float = 0) -> Estimate { Estimate(status: s, rateBPM: nil, periodicity: p, modulation: m) }
        guard !hadGap, Double(frames.count) >= config.minCoverage * Double(expectedFrames),
              frames.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return none(.insufficientAudio) }
        let sorted = frames.sorted()
        let median = sorted[sorted.count / 2]
        guard median > 0 else { return none(.flatSignal) }

        // Loudness-independent: everything is relative to this minute's own median.
        var y = frames.map { $0 / median }
        let transients = y.filter { $0 > config.transientFactor }.count
        if Float(transients) / Float(y.count) > config.maxTransientShare { return none(.transientsDominate) }
        y = y.map { min($0, config.transientFactor) }

        y = subtract(y, movingMean(y, half: Int(4 * config.frameRate)))
        y = movingMean(y, half: 2)
        let mean = y.reduce(0, +) / Float(y.count)
        y = y.map { $0 - mean }
        let energy = y.reduce(0) { $0 + $1 * $1 }
        let modulation = (energy / Float(y.count)).squareRoot()
        guard modulation > 1e-4 else { return none(.flatSignal) }

        let minLag = max(2, Int((60 / config.maxBPM * config.frameRate).rounded(.down)))
        let maxLag = min(y.count / 3, Int((60 / config.minBPM * config.frameRate).rounded(.up)))
        guard maxLag > minLag + 2 else { return none(.insufficientAudio) }
        func r(_ lag: Int) -> Float {
            guard lag < y.count else { return 0 }
            var s: Float = 0, e1: Float = 0, e2: Float = 0
            for i in 0..<(y.count - lag) { s += y[i] * y[i + lag]; e1 += y[i] * y[i]; e2 += y[i + lag] * y[i + lag] }
            let d = (e1 * e2).squareRoot()
            return d > 0 ? s / d : 0
        }
        let ac = (0...(maxLag + 1)).map { $0 >= 1 ? r($0) : 1 }
        var best: (lag: Int, value: Float)?
        // strict interior local maxima only: a curve still rising at the longest period is slow drift, not a rhythm
        for lag in minLag..<maxLag where ac[lag] > ac[lag - 1] && ac[lag] >= ac[lag + 1] {
            if best == nil || ac[lag] > best!.value { best = (lag, ac[lag]) }
        }
        guard let peak = best, peak.value >= config.minPeriodicity else { return none(.notPeriodic, max(0, best?.value ?? 0), modulation) }
        // a rhythm swings: the autocorrelation must dip well below the peak before it (half a period out of phase)
        let trough = ac[1...peak.lag].min() ?? peak.value
        guard peak.value - trough >= config.minSwing else { return none(.notPeriodic, peak.value, modulation) }
        // a real rhythm repeats: check around twice the period
        let second = ((2 * peak.lag - 2)...(2 * peak.lag + 2)).map { r($0) }.max() ?? 0
        guard second >= config.minSecondPeak else { return none(.notPeriodic, peak.value, modulation) }
        // parabolic interpolation for a sub-frame period
        let (a, b, c) = (ac[peak.lag - 1], ac[peak.lag], ac[peak.lag + 1])
        let denom = a - 2 * b + c
        let shift = denom != 0 ? max(-0.5, min(0.5, 0.5 * (a - c) / denom)) : 0
        let period = (Float(peak.lag) + shift) / Float(config.frameRate)
        return Estimate(status: .detected, rateBPM: 60 / period, periodicity: peak.value, modulation: modulation)
    }

    private static func movingMean(_ x: [Float], half: Int) -> [Float] {
        guard half > 0 else { return x }
        var prefix = [Float](repeating: 0, count: x.count + 1)
        for i in 0..<x.count { prefix[i + 1] = prefix[i] + x[i] }
        return (0..<x.count).map { i in
            let lo = max(0, i - half), hi = min(x.count, i + half + 1)
            return (prefix[hi] - prefix[lo]) / Float(hi - lo)
        }
    }

    private static func subtract(_ a: [Float], _ b: [Float]) -> [Float] { zip(a, b).map { $0 - $1 } }
}
