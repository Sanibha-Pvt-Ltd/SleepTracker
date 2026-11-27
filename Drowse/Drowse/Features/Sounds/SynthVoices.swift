import Foundation
import AVFoundation

// Procedural voices. All state is preallocated in init; `sample()` is real-time safe.

// MARK: - Helpers

nonisolated private let twoPi = 2 * Float.pi

/// Phase-accumulating sine oscillator.
nonisolated private struct SynthOsc {
    private var phase: Float
    private var inc: Float

    init(freq: Float, sampleRate: Float, phase: Float = 0) {
        self.phase = phase
        inc = twoPi * freq / sampleRate
    }

    mutating func setFreq(_ f: Float, sampleRate: Float) { inc = twoPi * f / sampleRate }

    @inline(__always)
    mutating func next() -> Float {
        phase += inc
        if phase >= twoPi { phase -= twoPi }
        return sinf(phase)
    }
}

// MARK: - Noise colours

nonisolated final class SynthWhiteVoice: SynthVoice {
    private var nl = SynthNoise()
    private var nr = SynthNoise()

    override func sample() -> (Float, Float) { (nl.white() * 0.28, nr.white() * 0.28) }
}

nonisolated final class SynthPinkVoice: SynthVoice {
    private var nl = SynthNoise()
    private var nr = SynthNoise()
    private var pl = SynthPink()
    private var pr = SynthPink()

    override func sample() -> (Float, Float) {
        (pl.process(nl.white()) * 0.55, pr.process(nr.white()) * 0.55)
    }
}

nonisolated final class SynthBrownVoice: SynthVoice {
    private var nl = SynthNoise()
    private var nr = SynthNoise()
    private var bl = SynthBrown()
    private var br = SynthBrown()

    override func sample() -> (Float, Float) {
        (bl.process(nl.white()) * 0.9, br.process(nr.white()) * 0.9)
    }
}

// MARK: - Rain

nonisolated private struct SynthRainChannel {
    private var noise = SynthNoise()
    private var pink = SynthPink()
    private var bed: SynthSVF
    private var roof: SynthOnePole
    private var dropsA: SynthDrops
    private var dropsB: SynthDrops
    private let bedGain: Float
    private let roofGain: Float

    init(heavy: Bool, sampleRate sr: Float) {
        bed = SynthSVF(cutoff: heavy ? 2200 : 3400, q: 0.4, sampleRate: sr)
        roof = SynthOnePole(cutoff: 380, sampleRate: sr)
        bedGain = heavy ? 1.1 : 0.7
        roofGain = heavy ? 0.9 : 0
        dropsA = SynthDrops(rate: heavy ? 120 : 38, decayMs: 5, minF: 1800, maxF: 7000, q: 2.2,
                            amp: heavy ? 1.2 : 1.4, sampleRate: sr)
        dropsB = SynthDrops(rate: heavy ? 70 : 20, decayMs: 9, minF: 900, maxF: 3200, q: 1.6,
                            amp: heavy ? 1.2 : 1.2, sampleRate: sr)
    }

    @inline(__always)
    mutating func next() -> Float {
        let w = noise.white()
        var s = bed.process(w).bp * bedGain
        if roofGain > 0 { s += roof.process(pink.process(w)) * roofGain }
        s += dropsA.next() + dropsB.next()
        return s
    }
}

nonisolated final class SynthRainVoice: SynthVoice {
    private var left: SynthRainChannel
    private var right: SynthRainChannel

    init(heavy: Bool, sampleRate: Float, gains: SynthGains) {
        left = SynthRainChannel(heavy: heavy, sampleRate: sampleRate)
        right = SynthRainChannel(heavy: heavy, sampleRate: sampleRate)
        super.init(sampleRate: sampleRate, gains: gains)
    }

    override func sample() -> (Float, Float) { (left.next(), right.next()) }
}

// MARK: - Wind

nonisolated private struct SynthWindChannel {
    private var noise = SynthNoise()
    private var main: SynthSVF
    private var whistle: SynthSVF
    private var wFreq: SynthWander
    private var wGust: SynthWander
    private var wWhistle: SynthWander
    private let sr: Float
    private var ctl = 0
    private var gustLevel: Float = 0.5

    init(offset: Float, sampleRate: Float) {
        main = SynthSVF(cutoff: 500, q: 1.6, sampleRate: sampleRate)
        whistle = SynthSVF(cutoff: 1200, q: 14, sampleRate: sampleRate)
        wFreq = SynthWander(period: 5.5 + offset, sampleRate: sampleRate)
        wGust = SynthWander(period: 4.2 + offset, sampleRate: sampleRate)
        wWhistle = SynthWander(period: 3.1 + offset, sampleRate: sampleRate)
        sr = sampleRate
    }

    @inline(__always)
    mutating func next() -> Float {
        let a = wFreq.next()
        let g = wGust.next()
        let h = wWhistle.next()
        gustLevel = 0.5 + 0.5 * g
        ctl &+= 1
        if ctl & 15 == 0 {
            main.set(cutoff: 260 + 700 * (0.5 + 0.5 * a) * (0.5 + 0.5 * gustLevel), q: 1.6, sampleRate: sr)
            whistle.set(cutoff: 900 + 700 * (0.5 + 0.5 * h), q: 14, sampleRate: sr)
        }
        let n = noise.white()
        let level = 0.1 + 0.9 * gustLevel * gustLevel
        var s = main.process(n).bp * level * 1.6
        let wa = max(0, h)
        s += whistle.process(n).bp * wa * wa * gustLevel * 0.35
        return s
    }
}

nonisolated final class SynthWindVoice: SynthVoice {
    private var left: SynthWindChannel
    private var right: SynthWindChannel

    override init(sampleRate: Float, gains: SynthGains) {
        left = SynthWindChannel(offset: 0, sampleRate: sampleRate)
        right = SynthWindChannel(offset: 1.3, sampleRate: sampleRate)
        super.init(sampleRate: sampleRate, gains: gains)
    }

    override func sample() -> (Float, Float) { (left.next(), right.next()) }
}

// MARK: - Crickets

nonisolated private struct SynthCricket {
    private var noise = SynthNoise()
    private var carrier: Float = 0
    private var carrierInc: Float
    private var pulsePhase: Float = 0
    private let pulseInc: Float
    private var t: Float
    private var period: Float
    private let periodBase: Float
    private let dur: Float
    private let dt: Float
    private let amp: Float

    init(freq: Float, pulseRate: Float, dur: Float, period: Float, amp: Float, sampleRate: Float) {
        var n = SynthNoise()
        carrierInc = twoPi * freq / sampleRate
        pulseInc = pulseRate / sampleRate
        self.dur = dur
        periodBase = period
        self.period = period
        t = n.unit() * period
        dt = 1 / sampleRate
        self.amp = amp
        noise = n
    }

    @inline(__always)
    mutating func next() -> Float {
        t += dt
        if t >= period {
            t -= period
            period = periodBase * (0.8 + 0.4 * noise.unit())
            pulsePhase = 0
        }
        if t >= dur { return 0 }
        pulsePhase += pulseInc
        if pulsePhase >= 1 { pulsePhase -= 1 }
        let gate: Float = pulsePhase < 0.7 ? sinf(Float.pi * pulsePhase / 0.7) : 0
        let edge = min(1, min(t, dur - t) / 0.012)
        carrier += carrierInc
        if carrier >= twoPi { carrier -= twoPi }
        return (sinf(carrier) + 0.25 * sinf(2 * carrier)) * gate * edge * amp
    }
}

nonisolated final class SynthCricketsVoice: SynthVoice {
    private var c0: SynthCricket
    private var c1: SynthCricket
    private var c2: SynthCricket
    private var c3: SynthCricket
    private var c4: SynthCricket
    private var noiseL = SynthNoise()
    private var noiseR = SynthNoise()
    private var pinkL = SynthPink()
    private var pinkR = SynthPink()
    private var airL: SynthOnePole
    private var airR: SynthOnePole

    override init(sampleRate sr: Float, gains: SynthGains) {
        c0 = SynthCricket(freq: 4300, pulseRate: 36, dur: 0.15, period: 0.85, amp: 0.20, sampleRate: sr)
        c1 = SynthCricket(freq: 4700, pulseRate: 42, dur: 0.11, period: 0.70, amp: 0.17, sampleRate: sr)
        c2 = SynthCricket(freq: 5100, pulseRate: 30, dur: 2.2, period: 5.0, amp: 0.12, sampleRate: sr)
        c3 = SynthCricket(freq: 3900, pulseRate: 28, dur: 0.26, period: 1.3, amp: 0.20, sampleRate: sr)
        c4 = SynthCricket(freq: 4500, pulseRate: 50, dur: 0.09, period: 0.6, amp: 0.13, sampleRate: sr)
        airL = SynthOnePole(cutoff: 900, sampleRate: sr)
        airR = SynthOnePole(cutoff: 900, sampleRate: sr)
        super.init(sampleRate: sr, gains: gains)
    }

    override func sample() -> (Float, Float) {
        let a = c0.next(), b = c1.next(), c = c2.next(), d = c3.next(), e = c4.next()
        let l = a * 0.9 + b * 0.3 + c * 0.6 + d * 0.2 + e * 0.7
        let r = a * 0.3 + b * 0.9 + c * 0.5 + d * 0.8 + e * 0.2
        let bedL = airL.process(pinkL.process(noiseL.white())) * 0.35
        let bedR = airR.process(pinkR.process(noiseR.white())) * 0.35
        return (l + bedL, r + bedR)
    }
}

// MARK: - Thunder

nonisolated final class SynthThunderVoice: SynthVoice {
    private var nL = SynthNoise()
    private var nR = SynthNoise()
    private var bL = SynthBrown()
    private var bR = SynthBrown()
    private var lpL = SynthSVF()
    private var lpR = SynthSVF()
    private var hiL = SynthSVF()
    private var hiR = SynthSVF()
    private var roll: SynthWander
    private var ev = SynthNoise()
    private var stage = 0
    private var env: Float = 0
    private var peak: Float = 1
    private var attackInc: Float = 0.0001
    private var decayCoef: Float = 0.99999
    private var countdown: Float = 4
    private var ctl = 0

    override init(sampleRate: Float, gains: SynthGains) {
        roll = SynthWander(period: 0.32, sampleRate: sampleRate)
        super.init(sampleRate: sampleRate, gains: gains)
        lpL.set(cutoff: 80, q: 0.7, sampleRate: sampleRate)
        lpR.set(cutoff: 80, q: 0.7, sampleRate: sampleRate)
        hiL.set(cutoff: 420, q: 1.0, sampleRate: sampleRate)
        hiR.set(cutoff: 520, q: 1.0, sampleRate: sampleRate)
    }

    override func sample() -> (Float, Float) {
        let dt = 1 / sampleRate
        switch stage {
        case 0:
            countdown -= dt
            if countdown <= 0 {
                stage = 1
                peak = 0.55 + 0.45 * ev.unit()
                attackInc = 1 / ((0.5 + 1.2 * ev.unit()) * sampleRate)
                decayCoef = expf(-dt / (3 + 4 * ev.unit()))
            }
        case 1:
            env += attackInc
            if env >= 1 { env = 1; stage = 2 }
        default:
            env *= decayCoef
            if env < 0.002 {
                env = 0
                stage = 0
                countdown = 12 + 25 * ev.unit()
            }
        }
        let r = 0.5 + 0.5 * roll.next()
        let rolling = 0.6 + 0.4 * r
        ctl &+= 1
        if ctl & 15 == 0 {
            let fc = 75 + 230 * env
            lpL.set(cutoff: fc, q: 0.7, sampleRate: sampleRate)
            lpR.set(cutoff: fc * 1.07, q: 0.7, sampleRate: sampleRate)
        }
        let level = 0.35 + peak * env * rolling * 2.2
        let wl = nL.white(), wr = nR.white()
        var l = lpL.process(bL.process(wl)).lp * level
        var rr = lpR.process(bR.process(wr)).lp * level
        let hi = env * env * rolling * 0.25
        l += hiL.process(wl).bp * hi
        rr += hiR.process(wr).bp * hi
        return (l * 1.7, rr * 1.7)
    }
}

// MARK: - Fan

nonisolated final class SynthFanVoice: SynthVoice {
    private var nL = SynthNoise()
    private var nR = SynthNoise()
    private var pL = SynthPink()
    private var pR = SynthPink()
    private var lpL: SynthSVF
    private var lpR: SynthSVF
    private var whooshL: SynthSVF
    private var whooshR: SynthSVF
    private var wander: SynthWander
    private var blade1: SynthOsc
    private var blade2: SynthOsc
    private var blade3: SynthOsc
    private var ctl = 0

    override init(sampleRate sr: Float, gains: SynthGains) {
        lpL = SynthSVF(cutoff: 1500, q: 0.6, sampleRate: sr)
        lpR = SynthSVF(cutoff: 1600, q: 0.6, sampleRate: sr)
        whooshL = SynthSVF(cutoff: 380, q: 0.9, sampleRate: sr)
        whooshR = SynthSVF(cutoff: 420, q: 0.9, sampleRate: sr)
        wander = SynthWander(period: 6, sampleRate: sr)
        blade1 = SynthOsc(freq: 118, sampleRate: sr)
        blade2 = SynthOsc(freq: 236, sampleRate: sr, phase: 1)
        blade3 = SynthOsc(freq: 354, sampleRate: sr, phase: 2)
        super.init(sampleRate: sr, gains: gains)
    }

    override func sample() -> (Float, Float) {
        let w = wander.next()
        ctl &+= 1
        if ctl & 31 == 0 {
            let speed = 1 + 0.012 * w
            blade1.setFreq(118 * speed, sampleRate: sampleRate)
            blade2.setFreq(236 * speed, sampleRate: sampleRate)
            blade3.setFreq(354 * speed, sampleRate: sampleRate)
        }
        let wl = nL.white(), wr = nR.white()
        let air = 0.9 + 0.1 * w
        let tone = (blade1.next() * 0.5 + blade2.next() * 0.22 + blade3.next() * 0.1) * 0.09
        let l = lpL.process(pL.process(wl)).lp * 1.2 * air + whooshL.process(wl).bp * 0.45 + tone
        let r = lpR.process(pR.process(wr)).lp * 1.2 * air + whooshR.process(wr).bp * 0.45 + tone
        return (l, r)
    }
}

// MARK: - Hum

nonisolated final class SynthHumVoice: SynthVoice {
    private var l1: SynthOsc
    private var l2: SynthOsc
    private var l3: SynthOsc
    private var l4: SynthOsc
    private var r1: SynthOsc
    private var r2: SynthOsc
    private var r3: SynthOsc
    private var r4: SynthOsc
    private var swell: SynthWander
    private var nL = SynthNoise()
    private var nR = SynthNoise()
    private var bL = SynthBrown()
    private var bR = SynthBrown()
    private var lpL: SynthOnePole
    private var lpR: SynthOnePole

    override init(sampleRate sr: Float, gains: SynthGains) {
        l1 = SynthOsc(freq: 55, sampleRate: sr)
        l2 = SynthOsc(freq: 110, sampleRate: sr, phase: 0.5)
        l3 = SynthOsc(freq: 165, sampleRate: sr, phase: 1.1)
        l4 = SynthOsc(freq: 220, sampleRate: sr, phase: 2.0)
        r1 = SynthOsc(freq: 55.15, sampleRate: sr, phase: 0.8)
        r2 = SynthOsc(freq: 110.2, sampleRate: sr, phase: 0.1)
        r3 = SynthOsc(freq: 165.3, sampleRate: sr, phase: 0.3)
        r4 = SynthOsc(freq: 220.4, sampleRate: sr, phase: 1.4)
        swell = SynthWander(period: 9, sampleRate: sr)
        lpL = SynthOnePole(cutoff: 260, sampleRate: sr)
        lpR = SynthOnePole(cutoff: 260, sampleRate: sr)
        super.init(sampleRate: sr, gains: gains)
    }

    override func sample() -> (Float, Float) {
        let a = 0.9 + 0.1 * swell.next()
        let l = (l1.next() * 0.55 + l2.next() * 0.38 + l3.next() * 0.2 + l4.next() * 0.1) * a
        let r = (r1.next() * 0.55 + r2.next() * 0.38 + r3.next() * 0.2 + r4.next() * 0.1) * a
        let bedL = lpL.process(bL.process(nL.white())) * 1.2
        let bedR = lpR.process(bR.process(nR.white())) * 1.2
        return (l * 0.5 + bedL, r * 0.5 + bedR)
    }
}

// MARK: - Train

nonisolated final class SynthTrainVoice: SynthVoice {
    private var nL = SynthNoise()
    private var nR = SynthNoise()
    private var bL = SynthBrown()
    private var bR = SynthBrown()
    private var rumbleL: SynthSVF
    private var rumbleR: SynthSVF
    private var clackL: SynthSVF
    private var clackR: SynthSVF
    private var hissL: SynthSVF
    private var hissR: SynthSVF
    private var rock: SynthWander
    private var thump: SynthOsc
    private var rng = SynthNoise()
    private var t: Float = 0
    private var period: Float = 0.84
    private var secondFired = false
    private var clackEnv: Float = 0
    private var thumpEnv: Float = 0
    private let clackDecay: Float
    private let thumpDecay: Float

    override init(sampleRate sr: Float, gains: SynthGains) {
        rumbleL = SynthSVF(cutoff: 150, q: 0.7, sampleRate: sr)
        rumbleR = SynthSVF(cutoff: 160, q: 0.7, sampleRate: sr)
        clackL = SynthSVF(cutoff: 720, q: 1.6, sampleRate: sr)
        clackR = SynthSVF(cutoff: 800, q: 1.6, sampleRate: sr)
        hissL = SynthSVF(cutoff: 4500, q: 0.7, sampleRate: sr)
        hissR = SynthSVF(cutoff: 4800, q: 0.7, sampleRate: sr)
        rock = SynthWander(period: 3.4, sampleRate: sr)
        thump = SynthOsc(freq: 62, sampleRate: sr)
        clackDecay = expf(-1 / (0.05 * sr))
        thumpDecay = expf(-1 / (0.11 * sr))
        super.init(sampleRate: sr, gains: gains)
    }

    override func sample() -> (Float, Float) {
        t += 1 / sampleRate
        if t >= period {
            t -= period
            period = 0.84 * (1 + 0.05 * (rng.unit() - 0.5))
            secondFired = false
            clackEnv = 1
            thumpEnv = 1
        }
        if !secondFired && t >= 0.15 {
            secondFired = true
            clackEnv = 0.75
            thumpEnv = 0.7
        }
        clackEnv *= clackDecay
        thumpEnv *= thumpDecay
        if clackEnv < 1e-5 { clackEnv = 0 }
        if thumpEnv < 1e-5 { thumpEnv = 0 }

        let wl = nL.white(), wr = nR.white()
        let rk = 0.75 + 0.25 * rock.next()
        let rl = rumbleL.process(bL.process(wl)).lp * rk
        let rr = rumbleR.process(bR.process(wr)).lp * rk
        let th = thump.next() * thumpEnv * 0.5
        let cl = clackL.process(wl).bp * clackEnv * 0.9
        let cr = clackR.process(wr).bp * clackEnv * 0.9
        let hl = hissL.process(wl).hp * 0.03 * rk
        let hr = hissR.process(wr).hp * 0.03 * rk
        return ((rl * 2.4 + th + cl + hl), (rr * 2.4 + th + cr + hr))
    }
}

// MARK: - Fireplace

nonisolated private struct SynthFireChannel {
    private var noise = SynthNoise()
    private var brown = SynthBrown()
    private var bed: SynthSVF
    private var hiss: SynthSVF
    private var wBed: SynthWander
    private var wHiss: SynthWander
    private var small: SynthDrops
    private var mid: SynthDrops
    private var pops: SynthDrops

    init(skew: Float, sampleRate sr: Float) {
        bed = SynthSVF(cutoff: 330, q: 0.7, sampleRate: sr)
        hiss = SynthSVF(cutoff: 3500, q: 0.7, sampleRate: sr)
        wBed = SynthWander(period: 0.8 * skew, sampleRate: sr)
        wHiss = SynthWander(period: 0.3 * skew, sampleRate: sr)
        small = SynthDrops(rate: 20, decayMs: 4, minF: 1800, maxF: 6000, q: 1.5, amp: 1.4, sampleRate: sr)
        mid = SynthDrops(rate: 6, decayMs: 9, minF: 800, maxF: 2500, q: 1.2, amp: 1.6, sampleRate: sr)
        pops = SynthDrops(rate: 0.8, decayMs: 22, minF: 300, maxF: 900, q: 1.0, amp: 2.4, sampleRate: sr)
    }

    @inline(__always)
    mutating func next() -> Float {
        let w = noise.white()
        let bedLevel = 0.3 + 0.2 * wBed.next()
        var s = bed.process(brown.process(w)).lp * bedLevel * 2.6
        s += hiss.process(w).hp * 0.05 * (0.5 + 0.5 * wHiss.next())
        s += small.next() + mid.next() + pops.next()
        return s
    }
}

nonisolated final class SynthFireplaceVoice: SynthVoice {
    private var left: SynthFireChannel
    private var right: SynthFireChannel

    override init(sampleRate: Float, gains: SynthGains) {
        left = SynthFireChannel(skew: 1, sampleRate: sampleRate)
        right = SynthFireChannel(skew: 1.21, sampleRate: sampleRate)
        super.init(sampleRate: sampleRate, gains: gains)
    }

    override func sample() -> (Float, Float) { (left.next(), right.next()) }
}

// MARK: - Binaural-ish drone

nonisolated final class SynthDroneVoice: SynthVoice {
    private var l1: SynthOsc
    private var l2: SynthOsc
    private var l3: SynthOsc
    private var r1: SynthOsc
    private var r2: SynthOsc
    private var r3: SynthOsc
    private var swell: SynthWander
    private var swell2: SynthWander
    private var nL = SynthNoise()
    private var nR = SynthNoise()
    private var pL = SynthPink()
    private var pR = SynthPink()
    private var lpL: SynthOnePole
    private var lpR: SynthOnePole

    override init(sampleRate sr: Float, gains: SynthGains) {
        // 4 Hz offset between ears (theta range).
        l1 = SynthOsc(freq: 110, sampleRate: sr)
        l2 = SynthOsc(freq: 165, sampleRate: sr, phase: 1)
        l3 = SynthOsc(freq: 220, sampleRate: sr, phase: 2)
        r1 = SynthOsc(freq: 114, sampleRate: sr)
        r2 = SynthOsc(freq: 169, sampleRate: sr, phase: 1)
        r3 = SynthOsc(freq: 224, sampleRate: sr, phase: 2)
        swell = SynthWander(period: 11, sampleRate: sr)
        swell2 = SynthWander(period: 7, sampleRate: sr)
        lpL = SynthOnePole(cutoff: 400, sampleRate: sr)
        lpR = SynthOnePole(cutoff: 400, sampleRate: sr)
        super.init(sampleRate: sr, gains: gains)
    }

    override func sample() -> (Float, Float) {
        let a = 0.85 + 0.15 * swell.next()
        let b = 0.7 + 0.3 * swell2.next()
        let l = (l1.next() * 0.6 + l2.next() * 0.3 * b + l3.next() * 0.16 * (2 - b)) * a
        let r = (r1.next() * 0.6 + r2.next() * 0.3 * b + r3.next() * 0.16 * (2 - b)) * a
        let bedL = lpL.process(pL.process(nL.white())) * 0.4
        let bedR = lpR.process(pR.process(nR.white())) * 0.4
        return (l * 0.55 + bedL, r * 0.55 + bedR)
    }
}

// MARK: - Chimes

nonisolated private struct SynthChimeNote {
    var active = false
    var env: Float = 0
    var attack: Float = 0
    var p1: Float = 0
    var p2: Float = 0
    var p3: Float = 0
    var i1: Float = 0
    var i2: Float = 0
    var i3: Float = 0
    var amp: Float = 0
    var panL: Float = 0.7
    var panR: Float = 0.7
}

nonisolated final class SynthChimesVoice: SynthVoice {
    private static let noteCount = 6
    private static func ratio(_ degree: Int) -> Float {
        switch degree {
        case 0: 1
        case 1: 9.0 / 8.0
        case 2: 5.0 / 4.0
        case 3: 3.0 / 2.0
        default: 5.0 / 3.0
        }
    }

    private let notes: UnsafeMutablePointer<SynthChimeNote>
    private let delayL: UnsafeMutablePointer<Float>
    private let delayR: UnsafeMutablePointer<Float>
    private let lenL: Int
    private let lenR: Int
    private var posL = 0
    private var posR = 0
    private var fbL: Float = 0
    private var fbR: Float = 0
    private var rng = SynthNoise()
    private var countdown: Float = 0.8
    private var echoCountdown: Float = -1
    private var lastIndex = -1
    private let decayCoef: Float
    private let attackInc: Float
    private let dampA: Float

    override init(sampleRate sr: Float, gains: SynthGains) {
        notes = .allocate(capacity: Self.noteCount)
        notes.initialize(repeating: SynthChimeNote(), count: Self.noteCount)
        let dl = Int(0.37 * sr)
        let dr = Int(0.49 * sr)
        lenL = dl
        lenR = dr
        delayL = .allocate(capacity: dl)
        delayR = .allocate(capacity: dr)
        delayL.initialize(repeating: 0, count: dl)
        delayR.initialize(repeating: 0, count: dr)
        decayCoef = expf(-1 / (1.7 * sr))
        attackInc = 1 / (0.004 * sr)
        dampA = 1 - expf(-twoPi * 3500 / sr)
        super.init(sampleRate: sr, gains: gains)
    }

    deinit {
        notes.deallocate()
        delayL.deallocate()
        delayR.deallocate()
    }

    private func trigger() {
        var slot = -1
        for i in 0..<Self.noteCount where !notes[i].active { slot = i; break }
        if slot < 0 { return }
        var idx = Int(rng.unit() * 10) % 10
        if idx == lastIndex { idx = (idx + 3) % 10 }
        lastIndex = idx
        let octave: Float = idx >= 5 ? 2 : 1
        let f = 261.63 * Self.ratio(idx % 5) * octave
        let pan = rng.unit()
        var n = SynthChimeNote()
        n.active = true
        n.env = 1
        n.i1 = twoPi * f / sampleRate
        n.i2 = twoPi * f * 2.756 / sampleRate
        n.i3 = twoPi * f * 5.404 / sampleRate
        n.amp = 0.45 + 0.4 * rng.unit()
        n.panL = cosf(pan * Float.pi / 2)
        n.panR = sinf(pan * Float.pi / 2)
        notes[slot] = n
    }

    override func sample() -> (Float, Float) {
        let dt = 1 / sampleRate
        countdown -= dt
        if countdown <= 0 {
            trigger()
            countdown = 1.8 + 4.2 * rng.unit()
            if rng.unit() < 0.35 { echoCountdown = 0.22 + 0.2 * rng.unit() }
        }
        if echoCountdown > 0 {
            echoCountdown -= dt
            if echoCountdown <= 0 { trigger() }
        }

        var dryL: Float = 0
        var dryR: Float = 0
        for i in 0..<Self.noteCount where notes[i].active {
            var n = notes[i]
            n.attack = min(1, n.attack + attackInc)
            n.env *= decayCoef
            n.p1 += n.i1; if n.p1 >= twoPi { n.p1 -= twoPi }
            n.p2 += n.i2; if n.p2 >= twoPi { n.p2 -= twoPi }
            n.p3 += n.i3; if n.p3 >= twoPi { n.p3 -= twoPi }
            let e = n.env * n.attack
            let s = (sinf(n.p1) + 0.22 * sinf(n.p2) * e + 0.06 * sinf(n.p3) * e * e) * e * n.amp * 0.5
            dryL += s * n.panL
            dryR += s * n.panR
            if n.env < 1e-4 { n.active = false }
            notes[i] = n
        }

        // Ping-pong feedback echo with a darkening filter in the loop.
        let wetL = delayL[posL]
        let wetR = delayR[posR]
        fbL += dampA * (wetR - fbL)
        fbR += dampA * (wetL - fbR)
        delayL[posL] = dryL + fbL * 0.42
        delayR[posR] = dryR + fbR * 0.42
        posL += 1; if posL >= lenL { posL = 0 }
        posR += 1; if posR >= lenR { posR = 0 }
        return (dryL + wetL * 0.5, dryR + wetR * 0.5)
    }
}

// MARK: - Factory

nonisolated enum SynthFactory {
    static func makeVoice(_ kind: SoundKind, sampleRate: Float, gains: SynthGains) -> SynthVoice {
        let voice = rawVoice(kind, sampleRate: sampleRate, gains: gains)
        voice.trim = trim(for: kind)
        voice.setWarmth(cutoff: warmth(for: kind))
        return voice
    }

    /// Low-pass cutoff in Hz: how soft each sound is. Lower = rounder and less hissy.
    private static func warmth(for kind: SoundKind) -> Float {
        switch kind {
        case .white: 2800
        case .pink: 2200
        case .brown: 1200
        case .rain: 12000
        case .heavyRain: 1900
        case .ocean: 12000
        case .wind: 1300
        case .crickets: 5200
        case .thunder: 600
        case .stream: 12000
        case .forest: 12000
        case .fan: 1500
        case .hum: 900
        case .train: 1100
        case .fireplace: 2600
        case .drone: 1000
        case .chimes: 4500
        case .calmPads, .singingBowls, .softPiano, .musicBox, .deepSpace,
             .deepRelaxation, .etherealRelaxation, .peaceOfMind, .quietPiano,
             .sleepPad, .deltaDrift, .medBowl, .medStrikes, .medGong, .medHimalayan: 12000
        }
    }
    /// Measured offline: brings each voice to roughly -17 dBFS RMS at full level.
    private static func trim(for kind: SoundKind) -> Float {
        switch kind {
        case .white: 0.9
        case .pink: 0.6
        case .brown: 0.8
        case .rain: 1.3
        case .heavyRain: 0.47
        case .ocean: 1.5
        case .wind: 1.2
        case .crickets: 1.0
        case .thunder: 0.6
        case .stream: 1.3
        case .forest: 1.2
        case .fan: 0.4
        case .hum: 0.5
        case .train: 0.55
        case .fireplace: 0.75
        case .drone: 0.55
        case .chimes: 1.0
        case .calmPads: 1.1
        case .singingBowls: 1.45
        case .softPiano: 1.5
        case .musicBox: 1.5
        case .deepSpace: 0.95
        case .deepRelaxation, .etherealRelaxation, .peaceOfMind, .quietPiano: 1.0
        case .sleepPad, .deltaDrift, .medBowl, .medStrikes, .medGong, .medHimalayan: 1.0
        }
    }

    private static func rawVoice(_ kind: SoundKind, sampleRate: Float, gains: SynthGains) -> SynthVoice {
        switch kind {
        case .white: SynthWhiteVoice(sampleRate: sampleRate, gains: gains)
        case .pink: SynthPinkVoice(sampleRate: sampleRate, gains: gains)
        case .brown: SynthBrownVoice(sampleRate: sampleRate, gains: gains)
        case .rain: SynthLoopVoice(resource: "nature_rain", sampleRate: sampleRate, gains: gains)
        case .heavyRain: SynthRainVoice(heavy: true, sampleRate: sampleRate, gains: gains)
        case .ocean: SynthLoopVoice(resource: "nature_ocean", sampleRate: sampleRate, gains: gains)
        case .wind: SynthWindVoice(sampleRate: sampleRate, gains: gains)
        case .crickets: SynthCricketsVoice(sampleRate: sampleRate, gains: gains)
        case .thunder: SynthThunderVoice(sampleRate: sampleRate, gains: gains)
        case .stream: SynthLoopVoice(resource: "nature_stream", sampleRate: sampleRate, gains: gains)
        case .forest: SynthLoopVoice(resource: "nature_forest", sampleRate: sampleRate, gains: gains)
        case .fan: SynthFanVoice(sampleRate: sampleRate, gains: gains)
        case .hum: SynthHumVoice(sampleRate: sampleRate, gains: gains)
        case .train: SynthTrainVoice(sampleRate: sampleRate, gains: gains)
        case .fireplace: SynthFireplaceVoice(sampleRate: sampleRate, gains: gains)
        case .drone: SynthDroneVoice(sampleRate: sampleRate, gains: gains)
        case .chimes: SynthChimesVoice(sampleRate: sampleRate, gains: gains)
        case .calmPads: SynthLoopVoice(resource: "music_pads", sampleRate: sampleRate, gains: gains)
        case .singingBowls: SynthLoopVoice(resource: "music_bowls", sampleRate: sampleRate, gains: gains)
        case .softPiano: SynthLoopVoice(resource: "music_piano", sampleRate: sampleRate, gains: gains)
        case .musicBox: SynthLoopVoice(resource: "music_musicbox", sampleRate: sampleRate, gains: gains)
        case .deepSpace: SynthLoopVoice(resource: "music_space", sampleRate: sampleRate, gains: gains)
        case .deepRelaxation: SynthLoopVoice(resource: "music_deeprelax", sampleRate: sampleRate, gains: gains)
        case .etherealRelaxation: SynthLoopVoice(resource: "music_ethereal", sampleRate: sampleRate, gains: gains)
        case .sleepPad: SynthLoopVoice(resource: "music_sleeppad", sampleRate: sampleRate, gains: gains)
        case .deltaDrift: SynthLoopVoice(resource: "music_delta", sampleRate: sampleRate, gains: gains)
        case .medBowl: SynthLoopVoice(resource: "med_bowl", sampleRate: sampleRate, gains: gains)
        case .medStrikes: SynthLoopVoice(resource: "med_strikes", sampleRate: sampleRate, gains: gains)
        case .medGong: SynthLoopVoice(resource: "med_gong", sampleRate: sampleRate, gains: gains)
        case .medHimalayan: SynthLoopVoice(resource: "med_himalayan", sampleRate: sampleRate, gains: gains)
        case .peaceOfMind: SynthLoopVoice(resource: "music_peace", sampleRate: sampleRate, gains: gains)
        case .quietPiano: SynthLoopVoice(resource: "music_quietpiano", sampleRate: sampleRate, gains: gains)
        }
    }

    /// Built in a nonisolated context so the render closure is not main-actor isolated.
    static func makeNode(voice: SynthVoice, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
            voice.render(audioBufferList, frames: Int(frameCount))
            return noErr
        }
    }
}
