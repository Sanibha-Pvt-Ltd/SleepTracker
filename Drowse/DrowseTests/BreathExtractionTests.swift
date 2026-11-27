import AVFoundation
import XCTest
@testable import Drowse

final class BreathExtractionTests: XCTestCase {
    private func tone(_ hz: Double, rate: Double, seconds: Double = 10) -> [Float] {
        (0..<Int(rate * seconds)).map { Float(sin(2 * .pi * hz * Double($0) / rate)) }
    }

    private func meanFrame(_ frames: [Float]) -> Double {
        let s = frames.dropFirst(10)       // filter settling
        return s.reduce(0) { $0 + Double($1) } / Double(s.count)
    }

    func testRumbleBelowTheBreathingBandIsRejectedFarMoreThanByTheOldFilter() {
        var env = BreathingEnvelope(sampleRate: 16_000); let rumble = meanFrame(env.add(tone(84, rate: 16_000)))
        env = BreathingEnvelope(sampleRate: 16_000); let band = meanFrame(env.add(tone(700, rate: 16_000)))
        XCTAssertLessThan(rumble / band, 0.02, "an 84 Hz rumble must sit at least 34 dB below the breathing band (the old filter: -12 dB)")
    }

    func testEnvelopeLevelDoesNotDependOnTheMicrophoneSampleRate() {
        var a = BreathingEnvelope(sampleRate: 16_000), b = BreathingEnvelope(sampleRate: 48_000)
        let fa = meanFrame(a.add(tone(700, rate: 16_000))), fb = meanFrame(b.add(tone(700, rate: 48_000)))
        XCTAssertEqual(fa, fb, accuracy: 0.03 * fa)
        XCTAssertEqual(fa, 0.7071, accuracy: 0.03)
    }

    func testEnvelopeMemoryIsConstantAndFramesAreExactlyOnePerHundredMilliseconds() {
        var env = BreathingEnvelope(sampleRate: 48_000)
        XCTAssertEqual(env.add([Float](repeating: 0.1, count: 48_000 * 60)).count, 600)
        env.reset()
        XCTAssertEqual(env.add([Float](repeating: 0.1, count: 4_799)).count, 0, "a partial frame is held, never emitted")
    }

    // MARK: Reprocessing saved audio

    private struct RNG {
        var s: UInt64
        mutating func u() -> Float { s = s &* 6364136223846793005 &+ 1442695040888963407; return Float(s >> 40) / Float(1 << 24) }
        mutating func g() -> Float { let a = max(u(), 1e-7), b = u(); return (-2 * log(a)).squareRoot() * cos(2 * .pi * b) }
    }

    private func writeRecording(id: UUID, start: Date, seconds: Int, breathing: Bool) throws {
        let dir = AudioReprocessor.directory(for: id)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var r = RNG(s: 9)
        let n = 16_000 * seconds
        var x = (0..<n).map { _ in 0.02 * r.g() }
        if breathing {
            var t: Float = 0.5
            while t < Float(seconds) - 1 {
                let a = Int(t * 16_000), len = Int(1.2 * 16_000)
                for i in a..<min(n, a + len) { x[i] += 0.04 * sin(.pi * Float(i - a) / Float(len)) * r.g() }
                t += 4 * (1 + 0.1 * (r.u() * 2 - 1))
            }
        }
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let file = try AVAudioFile(forWriting: dir.appendingPathComponent("night-000.m4a"),
                                   settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000])
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n))!
        buf.frameLength = AVAudioFrameCount(n)
        x.withUnsafeBufferPointer { _ = memcpy(buf.floatChannelData![0], $0.baseAddress!, n * 4) }
        try file.write(from: buf)
        let wall = ISO8601DateFormatter().string(from: start)
        let tl = ["checkpoints": [["wallClock": wall, "fileSeconds": 0, "segment": "night-000.m4a", "segmentSeconds": 0]]] as [String: Any]
        try JSONSerialization.data(withJSONObject: tl).write(to: dir.appendingPathComponent("timeline.json"))
    }

    func testReprocessingPlacesMinutesByWallClockAndNeverFillsShortOnes() throws {
        let id = UUID(), start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try writeRecording(id: id, start: start, seconds: 150, breathing: true)      // 2.5 minutes of audio
        defer { try? FileManager.default.removeItem(at: AudioReprocessor.directory(for: id)) }
        let out = try AudioReprocessor.recomputeBreathing(nightID: id, nightStart: start, minutes: 4)
        XCTAssertNotNil(out.fields[0]); XCTAssertNotNil(out.fields[1])
        XCTAssertEqual(out.fields[2], .noAudio, "30 s of audio is not a minute")
        XCTAssertNil(out.fields[3], "no audio at all for the fourth minute: nothing is invented")
        XCTAssertEqual(out.shortMinutes, 1)
        XCTAssertEqual(out.gapsFound, 0)
        XCTAssertTrue(out.fields[1]?.detected ?? false, "clear breathing in the saved audio is recovered")
        XCTAssertLessThan(out.audioSeconds, 150.5)
    }

    func testReprocessingPureNoiseFindsNoBreathing() throws {
        let id = UUID(), start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try writeRecording(id: id, start: start, seconds: 130, breathing: false)
        defer { try? FileManager.default.removeItem(at: AudioReprocessor.directory(for: id)) }
        let out = try AudioReprocessor.recomputeBreathing(nightID: id, nightStart: start, minutes: 3)
        XCTAssertFalse(out.fields[1]?.detected ?? true)
    }

    func testMissingRecordingIsAnErrorNotAnEmptyAnalysis() {
        XCTAssertThrowsError(try AudioReprocessor.recomputeBreathing(nightID: UUID(), nightStart: Date(), minutes: 5))
    }

    func testRecomputedBreathingReplacesOnlyBreathFields() {
        var m = SleepMinute(); m.level = 0.4; m.movement = 2; m.motion = 0.05; m.breathEventStatus = "detected"
        let f = BreathFields.noAudio
        let r = m.replacingBreath(with: f)
        XCTAssertEqual(r.level, 0.4); XCTAssertEqual(r.movement, 2); XCTAssertEqual(r.motion, 0.05)
        XCTAssertEqual(r.breathEventStatus, BreathEventDetector.Status.insufficientAudio.rawValue)
    }
}
