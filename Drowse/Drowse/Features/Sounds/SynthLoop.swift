import Foundation
import AVFoundation

/// Plays a bundled, seamlessly looping stereo recording (the meditation music) through the same gain, fade and
/// level path as the synthesized voices. The loop is decoded to 16-bit PCM on a background queue after the voice
/// is created, so adding a layer never blocks the UI; until decoding finishes the voice is silent.
nonisolated final class SynthLoopVoice: SynthVoice {
    private let data: UnsafeMutablePointer<Int16>
    private let frames: Int
    private let ready: UnsafeMutablePointer<Int32>
    private var position: Double
    private let step: Double
    private let url: URL?

    init(resource: String, sampleRate: Float, gains: SynthGains) {
        url = Bundle.main.url(forResource: resource, withExtension: "m4a")
        var length = 0
        var sourceRate = 22_050.0
        if let url, let file = try? AVAudioFile(forReading: url) {
            length = Int(file.length)
            sourceRate = file.processingFormat.sampleRate
        }
        frames = max(length, 1)
        data = .allocate(capacity: frames * 2)
        data.initialize(repeating: 0, count: frames * 2)
        ready = .allocate(capacity: 1)
        ready.initialize(to: 0)
        step = sourceRate / Double(sampleRate)
        // Start somewhere inside the loop so repeated plays and stacked layers don't always line up.
        var rng = SynthNoise()
        position = Double(rng.unit()) * Double(frames)
        super.init(sampleRate: sampleRate, gains: gains)
        if length > 0 { DispatchQueue.global(qos: .userInitiated).async { self.decode() } }
    }

    deinit {
        data.deallocate()
        ready.deallocate()
    }

    private func decode() {
        guard let url, let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384) else { return }
        var written = 0
        while written < frames {
            do { try file.read(into: buffer, frameCount: 16_384) } catch { break }
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            guard let channels = buffer.floatChannelData else { break }
            let left = channels[0]
            let right = buffer.format.channelCount > 1 ? channels[1] : channels[0]
            for i in 0..<min(n, frames - written) {
                data[(written + i) * 2] = Int16(max(-1, min(1, left[i])) * 32_767)
                data[(written + i) * 2 + 1] = Int16(max(-1, min(1, right[i])) * 32_767)
            }
            written += n
        }
        OSMemoryBarrierShim.publish(ready)
    }

    override func sample() -> (Float, Float) {
        guard ready.pointee == 1 else { return (0, 0) }
        let i = Int(position)
        let frac = Float(position - Double(i))
        let j = i + 1 == frames ? 0 : i + 1
        let scale: Float = 1 / 32_768
        let l = (Float(data[i * 2]) + (Float(data[j * 2]) - Float(data[i * 2])) * frac) * scale
        let r = (Float(data[i * 2 + 1]) + (Float(data[j * 2 + 1]) - Float(data[i * 2 + 1])) * frac) * scale
        position += step
        if position >= Double(frames) { position -= Double(frames) }
        return (l, r)
    }
}

/// Publishes the "decoded" flag after the PCM writes so the audio thread never sees a half-filled buffer.
nonisolated private enum OSMemoryBarrierShim {
    static func publish(_ flag: UnsafeMutablePointer<Int32>) {
        OSMemoryBarrier()
        flag.pointee = 1
    }
}
