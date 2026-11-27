import AVFoundation
import Observation

/// Procedural PCM generator for the five alarm tones. Everything is synthesized from sine partials; there are no audio assets.
nonisolated enum AlarmToneSynth {
    private struct Note { let t: Double; let freq: Double; let dur: Double; let amp: Double }
    private enum Voice { case bell, marimba, pad, box, bowl }

    // Equal-tempered pitches (Hz) used by the melodies.
    private static func hz(_ midi: Int) -> Double { 440 * pow(2, Double(midi - 69) / 12) }

    /// Seamlessly loopable mono samples for a tone (tails wrap around the loop point).
    static func loop(for tone: AlarmTone, sampleRate: Double) -> [Float] {
        let (voice, length, notes) = score(for: tone)
        let total = Int(length * sampleRate)
        var out = [Double](repeating: 0, count: total)
        for note in notes {
            let start = Int(note.t * sampleRate)
            let n = Int(note.dur * sampleRate)
            for i in 0..<n {
                let tau = Double(i) / sampleRate
                out[(start + i) % total] += sample(voice, tau: tau, dur: note.dur, f: note.freq) * note.amp
            }
        }
        let peak = max(out.map { abs($0) }.max() ?? 1, 0.0001)
        let gain = 0.85 / peak
        return out.map { Float($0 * gain) }
    }

    private static func sample(_ v: Voice, tau: Double, dur: Double, f: Double) -> Double {
        let twoPi = 2 * Double.pi
        let attack = min(1, tau / 0.006)
        switch v {
        case .bell:
            let p: [(Double, Double, Double)] = [(1, 1, 1.1), (2.76, 0.42, 2.2), (5.4, 0.2, 3.4), (8.93, 0.08, 5)]
            return attack * p.reduce(0) { $0 + $1.1 * sin(twoPi * f * $1.0 * tau) * exp(-tau * $1.2) }
        case .marimba:
            return attack * (sin(twoPi * f * tau) * exp(-tau * 5.5) + 0.28 * sin(twoPi * f * 4 * tau) * exp(-tau * 16))
        case .box:
            return attack * (sin(twoPi * f * tau) * exp(-tau * 3.0)
                             + 0.35 * sin(twoPi * f * 3 * tau) * exp(-tau * 8)
                             + 0.12 * sin(twoPi * f * 5 * tau) * exp(-tau * 14))
        case .pad:
            let env = pow(sin(Double.pi * min(tau / dur, 1)), 2)
            let tone = sin(twoPi * f * tau) + sin(twoPi * f * 1.004 * tau) + 0.45 * sin(twoPi * f * 2 * tau)
                + 0.15 * sin(twoPi * f * 3 * tau)
            return env * tone * 0.5
        case .bowl:
            let beat = sin(twoPi * f * tau) + sin(twoPi * (f + 1.6) * tau)
            let over = 0.35 * sin(twoPi * f * 2.71 * tau) * exp(-tau * 0.9) + 0.12 * sin(twoPi * f * 5.18 * tau) * exp(-tau * 1.6)
            let swell = min(1, tau / 0.04)
            return swell * (0.5 * beat * exp(-tau * 0.55) + over)
        }
    }

    private static func score(for tone: AlarmTone) -> (Voice, Double, [Note]) {
        switch tone {
        case .softChimes:
            // C major pentatonic, slow and open.
            let pitches = [79, 76, 81, 84, 83, 79, 74, 76]
            let notes = pitches.enumerated().map { Note(t: Double($0.offset) * 1.4, freq: hz($0.element), dur: 4.5, amp: 0.7) }
            return (.bell, 11.2, notes)
        case .morningDew:
            let up = [72, 76, 79, 84, 79, 76]
            var notes: [Note] = []
            for (bar, base) in [0, 5].enumerated() {
                for (i, p) in up.enumerated() {
                    notes.append(Note(t: Double(bar) * 3.6 + Double(i) * 0.3, freq: hz(p + base), dur: 1.6, amp: 0.8))
                }
                notes.append(Note(t: Double(bar) * 3.6 + 1.9, freq: hz(88 + base), dur: 1.6, amp: 0.5))
            }
            return (.marimba, 7.2, notes)
        case .sunriseGlow:
            let chords: [[Int]] = [[48, 60, 64, 67, 74], [53, 60, 65, 69, 76], [55, 62, 67, 71, 74]]
            var notes: [Note] = []
            for (i, chord) in chords.enumerated() {
                for p in chord { notes.append(Note(t: Double(i) * 4.5, freq: hz(p), dur: 6.5, amp: 0.4)) }
            }
            return (.pad, 13.5, notes)
        case .musicBox:
            let melody = [76, 79, 84, 83, 79, 81, 79, 76, 74, 77, 81, 79, 77, 76, 74, 72]
            let notes = melody.enumerated().map { Note(t: Double($0.offset) * 0.5, freq: hz($0.element), dur: 2.2, amp: 0.8) }
            return (.box, 8.5, notes)
        case .singingBowl:
            let notes = [Note(t: 0, freq: hz(60), dur: 8.5, amp: 0.9), Note(t: 4.6, freq: hz(55), dur: 8.5, amp: 0.8)]
            return (.bowl, 9.2, notes)
        }
    }

    /// Writes a rising-volume 29 second WAV into Library/Sounds so a local notification can play it
    /// (iOS only plays custom notification sounds shorter than 30 s from the app bundle or Library/Sounds).
    /// Returns the file name to use with `UNNotificationSound(named:)`.
    static func ensureNotificationSound(for tone: AlarmTone) -> String? {
        let name = "drowse-\(tone.rawValue)-v1.wav"
        guard let lib = try? FileManager.default.url(for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        let dir = lib.appendingPathComponent("Sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return name }

        let rate = 22050.0
        let loop = loop(for: tone, sampleRate: rate)
        let total = Int(29 * rate)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        for i in 0..<total {
            let rise = 0.18 + 0.82 * Float(i) / Float(total)
            channel[i] = loop[i % loop.count] * rise
        }
        buffer.frameLength = AVAudioFrameCount(total)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            try file.write(from: buffer)
            return name
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }
}

/// Plays alarm tones in app (ringing with a slow volume rise, or a short preview).
@Observable
final class AlarmTonePlayer {
    static let shared = AlarmTonePlayer()

    private(set) var isRinging = false
    private(set) var previewing: AlarmTone?
    /// 0...1 current output gain while ringing.
    private(set) var level: Double = 0

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var node: AVAudioPlayerNode?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var buffers: [AlarmTone: AVAudioPCMBuffer] = [:]

    private init() {}

    private func buffer(for tone: AlarmTone) -> AVAudioPCMBuffer? {
        if let b = buffers[tone] { return b }
        let rate = 44100.0
        let samples = AlarmToneSynth.loop(for: tone, sampleRate: rate)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let ch = b.floatChannelData?[0] else { return nil }
        samples.withUnsafeBufferPointer { ch.update(from: $0.baseAddress!, count: samples.count) }
        b.frameLength = AVAudioFrameCount(samples.count)
        buffers[tone] = b
        return b
    }

    /// Rings `tone` on loop, rising from nearly silent to full over `riseSeconds`.
    func startRinging(_ tone: AlarmTone, riseSeconds: Double = 60) {
        begin(tone)
        isRinging = true
        let started = Date()
        let startGain = 0.05
        apply(gain: startGain)
        schedule { [weak self] in
            guard let self else { return }
            let f = min(1, Date().timeIntervalSince(started) / riseSeconds)
            self.apply(gain: startGain + (1 - startGain) * f * f)
        }
    }

    func preview(_ tone: AlarmTone) {
        stop()
        begin(tone)
        previewing = tone
        apply(gain: 0.55)
        let t = Timer(timeInterval: 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if self?.previewing == tone { self?.stop() } }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        node?.stop()
        engine?.stop()
        node = nil
        engine = nil
        isRinging = false
        previewing = nil
        level = 0
    }

    private func schedule(_ body: @escaping @MainActor () -> Void) {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.25, repeats: true) { _ in MainActor.assumeIsolated { body() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func apply(gain: Double) {
        level = gain
        node?.volume = Float(gain)
    }

    private func begin(_ tone: AlarmTone) {
        stop()
        guard let buf = buffer(for: tone) else { return }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try? s.setActive(true)
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: buf.format)
        node.scheduleBuffer(buf, at: nil, options: .loops, completionHandler: nil)
        do {
            try engine.start()
            node.play()
            self.engine = engine
            self.node = node
        } catch {
            self.engine = nil
            self.node = nil
        }
    }
}
