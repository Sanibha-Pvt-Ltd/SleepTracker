#if DEBUG
import AVFoundation
import Foundation

/// DEBUG builds only, opt-in: records the whole night's microphone input (16 kHz mono AAC) so the rule engine and
/// breathing detector can be checked offline against a reference. Never in release builds, never uploaded. Files:
/// `Documents/EvaluationRecordings/<night id>/night-000.m4a, night-001.m4a, ...` (10-minute segments) and
/// `timeline.json`, which maps positions in the audio to wall-clock time (a checkpoint every minute, at every segment
/// start and at every restart), so the audio can be aligned with a reference device (Apple Watch / sleep study).
///
/// The recording contains everything the microphone hears, including speech in the room. Delete it after evaluation.
nonisolated final class EvaluationRecorder: @unchecked Sendable {   // confined to the pipeline's queue
    struct Checkpoint: Codable {
        /// Seconds of audio written before this point, over all segments.
        var fileSeconds: Double
        var wallClock: Date
        var note: String?
        /// Segment file in progress at this point and the position inside it.
        var segment: String?
        var segmentSeconds: Double?
    }
    struct Timeline: Codable {
        var nightID: UUID
        var started: Date
        var sampleRate: Double
        var device: String
        var checkpoints: [Checkpoint]
        var note = "Audio written by Drowse DEBUG evaluation recording. Silence and interruptions are not padded: use the checkpoints."
        /// The microphone's own rate (the file is resampled to `sampleRate`).
        var inputSampleRate: Double?
    }

    static let defaultsKey = "debug.recordEvaluationAudio"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }

    static func directory(for night: UUID) -> URL {
        URL.documentsDirectory.appendingPathComponent("EvaluationRecordings", isDirectory: true)
            .appendingPathComponent(night.uuidString, isDirectory: true)
    }

    private let dir: URL
    private var file: AVAudioFile?
    private var timeline: Timeline
    private var framesWritten: Int64 = 0
    private var lastCheckpoint = Date.distantPast
    private var failed = false

    init(nightID: UUID, start: Date) {
        dir = Self.directory(for: nightID)
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        timeline = Timeline(nightID: nightID, started: start, sampleRate: 0, device: machine, checkpoints: [])
    }

    /// The file is always 16 kHz mono AAC: the microphone may deliver 44.1, 48 or 96 kHz (the simulator gives 96 kHz,
    /// which the AAC encoder rejects), and 16 kHz keeps the breathing and snoring bands at about 14 MB per hour.
    static let fileSampleRate = 16_000.0
    /// Segments are closed (finalised) every 10 minutes: an unfinished m4a is unreadable, so a killed app loses at most
    /// the segment in progress instead of the whole night.
    static var segmentSeconds: Double {
        let v = UserDefaults.standard.double(forKey: "debugEvaluationSegmentSeconds")   // verification runs only
        return v > 0 ? v : 600
    }
    private var segmentIndex = 0
    private var segmentFrames: Int64 = 0
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?

    /// Called on the pipeline queue for every captured buffer.
    func write(_ mono: [Float], sampleRate: Double) {
        guard !failed, !mono.isEmpty else { return }
        do {
            if file == nil {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.fileSampleRate,
                                               AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000]
                file = try AVAudioFile(forWriting: dir.appendingPathComponent(segmentName(segmentIndex)), settings: settings)
                timeline.sampleRate = Self.fileSampleRate
                timeline.inputSampleRate = sampleRate
                inputFormat = nil                      // a new file needs a converter for its own processing format
            }
            guard let file else { return }
            if inputFormat?.sampleRate != sampleRate {
                guard let input = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
                      let conv = AVAudioConverter(from: input, to: file.processingFormat) else {
                    throw NSError(domain: "EvaluationRecorder", code: 1, userInfo: [NSLocalizedDescriptionKey: "no converter from \(sampleRate) Hz"])
                }
                inputFormat = input
                converter = conv
            }
            guard let inputFormat, let converter,
                  let inBuf = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(mono.count)),
                  let src = inBuf.floatChannelData else { return }
            inBuf.frameLength = AVAudioFrameCount(mono.count)
            mono.withUnsafeBufferPointer { _ = memcpy(src[0], $0.baseAddress!, mono.count * MemoryLayout<Float>.size) }
            let capacity = AVAudioFrameCount(Double(mono.count) * Self.fileSampleRate / sampleRate) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity) else { return }
            var supplied = false
            var convError: NSError?
            converter.convert(to: out, error: &convError) { _, status in
                if supplied { status.pointee = .noDataNow; return nil }
                supplied = true
                status.pointee = .haveData
                return inBuf
            }
            if let convError { throw convError }
            let now = Date()
            if now.timeIntervalSince(lastCheckpoint) >= 60 { checkpoint(now, note: nil) }
            if out.frameLength > 0 {
                try file.write(from: out)
                framesWritten += Int64(out.frameLength)
                segmentFrames += Int64(out.frameLength)
                // close the segment (finalising it) so a crash or force-quit later in the night cannot corrupt it
                if Double(segmentFrames) >= Self.segmentSeconds * Self.fileSampleRate {
                    self.file = nil
                    segmentIndex += 1
                    segmentFrames = 0
                    checkpoint(Date(), note: "segment start")
                }
            }
        } catch {
            failed = true
            checkpoint(Date(), note: "write failed, recording stopped: \(error.localizedDescription)")
        }
    }

    /// Restarts (interruption, route change) leave a hole in the file; the checkpoint records where.
    func markRestart() { checkpoint(Date(), note: "restart") }

    func finish() {
        checkpoint(Date(), note: "end")
        file = nil                                     // closes and finalises the current segment
    }

    private func segmentName(_ i: Int) -> String { String(format: "night-%03d.m4a", i) }

    private func checkpoint(_ at: Date, note: String?) {
        guard timeline.sampleRate > 0 || note != nil else { return }
        lastCheckpoint = at
        let rate = timeline.sampleRate > 0 ? timeline.sampleRate : Self.fileSampleRate
        timeline.checkpoints.append(Checkpoint(fileSeconds: Double(framesWritten) / rate, wallClock: at, note: note,
                                               segment: segmentName(segmentIndex),
                                               segmentSeconds: Double(segmentFrames) / rate))
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? enc.encode(timeline).write(to: dir.appendingPathComponent("timeline.json"), options: .atomic)
    }
}
#endif
