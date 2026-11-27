import Foundation
import AudioToolbox
import AVFoundation

// Everything in this file runs on the real-time audio thread: no allocation, no locks, no Swift runtime
// calls that could block. Cross-thread parameters are single aligned Floats in raw memory that the
// main thread writes and the audio thread reads (tearing-free on arm64/x86-64).

// MARK: - Shared gain

/// Gains shared by every voice. `master` follows the user's master volume, `fade` is driven by pause and
/// the sleep timer's fade-out.
nonisolated final class SynthGains: @unchecked Sendable {
    let master: UnsafeMutablePointer<Float>
    let fade: UnsafeMutablePointer<Float>

    init(master: Float = 0.8, fade: Float = 1) {
        self.master = .allocate(capacity: 1)
        self.fade = .allocate(capacity: 1)
        self.master.initialize(to: master)
        self.fade.initialize(to: fade)
    }

    deinit {
        master.deallocate()
        fade.deallocate()
    }
}

// MARK: - Primitives

/// xorshift32 noise source.
nonisolated struct SynthNoise {
    private var state: UInt32

    init(seed: UInt32? = nil) {
        state = seed ?? UInt32.random(in: 1...UInt32.max)
        if state == 0 { state = 0x9E3779B9 }
    }

    @inline(__always)
    private mutating func advance() {
        state ^= state << 13
        state ^= state >> 17
        state ^= state << 5
    }

    /// Uniform white noise in [-1, 1).
    @inline(__always)
    mutating func white() -> Float {
        advance()
        return Float(Int32(bitPattern: state)) * 4.656613e-10
    }

    /// Uniform value in [0, 1).
    @inline(__always)
    mutating func unit() -> Float {
        advance()
        return Float(state >> 8) * (1.0 / 16_777_216.0)
    }
}

/// Three-pole pink-noise approximation.
nonisolated struct SynthPink {
    private var b0: Float = 0
    private var b1: Float = 0
    private var b2: Float = 0

    @inline(__always)
    mutating func process(_ w: Float) -> Float {
        b0 = 0.99765 * b0 + w * 0.0990460
        b1 = 0.96300 * b1 + w * 0.2965164
        b2 = 0.57000 * b2 + w * 1.0526913
        return (b0 + b1 + b2 + w * 0.1848) * 0.25
    }
}

/// Leaky-integrated white noise (brown / red).
nonisolated struct SynthBrown {
    private var y: Float = 0

    @inline(__always)
    mutating func process(_ w: Float) -> Float {
        y = (y + 0.02 * w) / 1.02
        return y * 3.5
    }
}

/// One-pole low-pass filter.
nonisolated struct SynthOnePole {
    private var y: Float = 0
    private var a: Float = 1

    init(cutoff: Float, sampleRate: Float) {
        a = 1 - expf(-2 * Float.pi * cutoff / sampleRate)
    }

    @inline(__always)
    mutating func process(_ x: Float) -> Float {
        y += a * (x - y)
        return y
    }
}

/// Zavalishin topology-preserving state-variable filter; stable under audio-rate modulation.
nonisolated struct SynthSVF {
    private var ic1: Float = 0
    private var ic2: Float = 0
    private var a1: Float = 0
    private var a2: Float = 0
    private var a3: Float = 0
    private var k: Float = 1

    init() {}

    init(cutoff: Float, q: Float, sampleRate: Float) {
        set(cutoff: cutoff, q: q, sampleRate: sampleRate)
    }

    mutating func set(cutoff: Float, q: Float, sampleRate: Float) {
        let fc = min(max(cutoff, 10), sampleRate * 0.45)
        let g = tanf(Float.pi * fc / sampleRate)
        k = 1 / q
        a1 = 1 / (1 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
    }

    /// Returns low-pass, unity-peak band-pass and high-pass outputs.
    @inline(__always)
    mutating func process(_ v0: Float) -> (lp: Float, bp: Float, hp: Float) {
        let v3 = v0 - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1
        ic2 = 2 * v2 - ic2
        return (v2, k * v1, v0 - k * v1 - v2)
    }
}

/// Smooth random control signal in [-1, 1] that drifts to a new random target every `period` seconds.
nonisolated struct SynthWander {
    private var noise = SynthNoise()
    private var a: Float
    private var b: Float
    private var phase: Float
    private let inc: Float

    init(period: Float, sampleRate: Float) {
        var n = SynthNoise()
        a = n.white()
        b = n.white()
        phase = n.unit()
        inc = 1 / (period * sampleRate)
        noise = n
    }

    @inline(__always)
    mutating func next() -> Float {
        phase += inc
        if phase >= 1 {
            phase -= 1
            a = b
            b = noise.white()
        }
        let t = phase * phase * (3 - 2 * phase)
        return a + (b - a) * t
    }
}

/// Short randomly-triggered filtered-noise bursts: raindrops, fire crackles, pops.
nonisolated struct SynthDrops {
    private var noise = SynthNoise()
    private var svf = SynthSVF()
    private var env: Float = 0
    private let decay: Float
    private let prob: Float
    private let minF: Float
    private let maxF: Float
    private let q: Float
    private let amp: Float
    private let sr: Float

    init(rate: Float, decayMs: Float, minF: Float, maxF: Float, q: Float, amp: Float, sampleRate: Float) {
        decay = expf(-1 / (decayMs * 0.001 * sampleRate))
        prob = rate / sampleRate
        self.minF = minF
        self.maxF = maxF
        self.q = q
        self.amp = amp
        sr = sampleRate
    }

    @inline(__always)
    mutating func next() -> Float {
        if noise.unit() < prob {
            let u = noise.unit()
            env = amp * (0.2 + 0.8 * u * u)
            svf.set(cutoff: minF + (maxF - minF) * noise.unit(), q: q, sampleRate: sr)
        }
        if env < 1e-5 { env = 0; return 0 }
        env *= decay
        return svf.process(noise.white()).bp * env
    }
}

// MARK: - Voice base

/// A mono-source stereo generator. Subclasses override `sample()`; the base class applies smoothed gain
/// and writes the non-interleaved output buffers.
nonisolated class SynthVoice {
    let sampleRate: Float
    private let layerGain: UnsafeMutablePointer<Float>
    private let gains: SynthGains
    private var current: Float = 0
    private let smoothing: Float
    /// Static loudness trim so every sound sits at a comparable level at volume 1.
    var trim: Float = 1
    /// Two cascaded one-pole low-passes per channel (12 dB/oct) that take the hiss off every voice.
    private var lpL1: SynthOnePole
    private var lpL2: SynthOnePole
    private var lpR1: SynthOnePole
    private var lpR2: SynthOnePole

    /// Sets the softening cutoff in Hz. Call before the voice is attached to the engine.
    func setWarmth(cutoff: Float) {
        lpL1 = SynthOnePole(cutoff: cutoff, sampleRate: sampleRate)
        lpL2 = lpL1
        lpR1 = lpL1
        lpR2 = lpL1
    }

    init(sampleRate: Float, gains: SynthGains) {
        self.sampleRate = sampleRate
        self.gains = gains
        let soft = SynthOnePole(cutoff: 2400, sampleRate: sampleRate)
        lpL1 = soft; lpL2 = soft; lpR1 = soft; lpR2 = soft
        layerGain = .allocate(capacity: 1)
        layerGain.initialize(to: 0)
        smoothing = 1 - expf(-1 / (0.05 * sampleRate))
    }

    deinit { layerGain.deallocate() }

    /// Per-layer volume 0...1, safe to set from any thread.
    var level: Float {
        get { layerGain.pointee }
        set { layerGain.pointee = min(max(newValue, 0), 1) }
    }

    func sample() -> (Float, Float) { (0, 0) }

    final func render(_ abl: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        let list = UnsafeMutableAudioBufferListPointer(abl)
        guard list.count >= 2,
              let left = list[0].mData?.assumingMemoryBound(to: Float.self),
              let right = list[1].mData?.assumingMemoryBound(to: Float.self) else {
            for buffer in list {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            return
        }
        let target = layerGain.pointee * gains.master.pointee * gains.fade.pointee * trim
        for i in 0..<frames {
            current += (target - current) * smoothing
            if target == 0 && current < 1e-7 { current = 0 }
            var (l, r) = sample()
            l = lpL2.process(lpL1.process(l))
            r = lpR2.process(lpR1.process(r))
            left[i] = l * current
            right[i] = r * current
        }
    }
}
