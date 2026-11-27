import AVFoundation
import Foundation

/// The breathing measurements of one minute, exactly as the live pipeline stores them in `SleepMinute`.
nonisolated struct BreathFields: Equatable, Codable, Sendable {
    var breathingStatus: String
    var breathingRate: Float?
    var breathingPeriodicity: Float?
    var breathEventStatus: String
    var breathCount: Int
    var breathIntervalMean: Float?
    var breathIntervalCV: Float?
    var breathCoverage: Float
    var breathContrast: Float

    var detected: Bool { breathEventStatus == BreathEventDetector.Status.detected.rawValue }

    /// One source of truth for turning a minute of envelope frames into breath features (live pipeline and reprocessing).
    static func measure(frames: [Float], hadGap: Bool) -> BreathFields {
        let expected = Int(60 / BreathingEnvelope.frameSeconds)
        let breathing = BreathingDetector.analyze(frames: frames, expectedFrames: expected, hadGap: hadGap)
        let events = BreathEventDetector.analyze(frames: frames, expectedFrames: expected, hadGap: hadGap)
        let found = events.status == .detected
        return BreathFields(breathingStatus: breathing.status.rawValue, breathingRate: breathing.rateBPM,
                            breathingPeriodicity: breathing.status == .detected ? breathing.periodicity : nil,
                            breathEventStatus: events.status.rawValue, breathCount: events.peaks.count,
                            breathIntervalMean: found ? events.meanInterval.map(Float.init) : nil,
                            breathIntervalCV: found ? events.intervalCV.map(Float.init) : nil,
                            breathCoverage: events.coverage, breathContrast: events.contrast)
    }

    /// A minute with no usable audio: nothing is measured and nothing is guessed.
    static let noAudio = BreathFields(breathingStatus: BreathingDetector.Status.insufficientAudio.rawValue, breathingRate: nil,
                                      breathingPeriodicity: nil, breathEventStatus: BreathEventDetector.Status.insufficientAudio.rawValue,
                                      breathCount: 0, breathIntervalMean: nil, breathIntervalCV: nil, breathCoverage: 0, breathContrast: 0)
}

extension SleepMinute {
    /// The same minute with its breathing measurements replaced (levels, events, motion and everything else untouched).
    func replacingBreath(with f: BreathFields) -> SleepMinute {
        var m = self
        m.breathingStatus = f.breathingStatus; m.breathingRate = f.breathingRate; m.breathingPeriodicity = f.breathingPeriodicity
        m.breathEventStatus = f.breathEventStatus; m.breathCount = f.breathCount; m.breathIntervalMean = f.breathIntervalMean
        m.breathIntervalCV = f.breathIntervalCV; m.breathCoverage = f.breathCoverage; m.breathContrast = f.breathContrast
        return m
    }
}

/// Recomputes a saved night's breathing features from its raw audio (debug evaluation recordings in
/// `Documents/EvaluationRecordings/<night-id>`), with the current extractor. The audio is decoded in 10 s chunks and
/// reduced minute by minute, so memory stays bounded (one chunk, one minute of 100 ms frames, four filter sections).
/// Minutes are placed by the timeline's real wall-clock times; a gap or restart resets the filter and a minute with
/// less than 54 s of audio is "no audio", never filled.
nonisolated enum AudioReprocessor {
    struct Output: Sendable {
        var fields: [Int: BreathFields]
        var recomputedMinutes: Int
        var shortMinutes: Int
        var gapsFound: Int
        var audioSeconds: Double
    }

    enum Failure: Error, LocalizedError {
        case noRecording, noTimeline
        var errorDescription: String? {
            switch self {
            case .noRecording: "No saved audio exists for this night."
            case .noTimeline: "The recording has no readable timeline, so its audio cannot be placed in time."
            }
        }
    }

    static func directory(for night: UUID) -> URL {
        URL.documentsDirectory.appendingPathComponent("EvaluationRecordings/\(night.uuidString)", isDirectory: true)
    }

    private struct Checkpoint { var wall: Date; var file: Double }

    static func recomputeBreathing(nightID: UUID, nightStart: Date, minutes: Int) throws -> Output {
        let dir = directory(for: nightID)
        let segments = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".m4a") }.sorted()
        guard !segments.isEmpty else { throw Failure.noRecording }
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("timeline.json")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = root["checkpoints"] as? [[String: Any]] else { throw Failure.noTimeline }
        let iso = ISO8601DateFormatter()
        let cps: [Checkpoint] = raw.compactMap { c in
            guard let w = c["wallClock"] as? String, let d = iso.date(from: w), let f = (c["fileSeconds"] as? NSNumber)?.doubleValue else { return nil }
            return Checkpoint(wall: d, file: f)
        }
        guard !cps.isEmpty else { throw Failure.noTimeline }
        // Wall time of a position in the concatenated audio: the latest checkpoint at or before it, plus the offset.
        func wall(atFile f: Double) -> Date {
            let c = cps.last { $0.file <= f + 1e-6 } ?? cps[0]
            return c.wall.addingTimeInterval(f - c.file)
        }

        var fields: [Int: BreathFields] = [:]
        var envelope: BreathingEnvelope?
        var frames: [Float] = []
        var currentMinute = -1, samplesInMinute = 0, rate = 16_000.0
        var gaps = 0, short = 0, fileSeconds = 0.0, lastWall: Date?
        // `pendingGap`: the next minute starts after a restart or gap (as `cur.breathGap` in the live pipeline).
        var minuteHadGap = false, pendingGap = true

        func finish(_ minute: Int) {
            guard minute >= 0, minute < minutes else { return }
            if Double(samplesInMinute) / rate >= 54 { fields[minute] = .measure(frames: frames, hadGap: minuteHadGap) }
            else { fields[minute] = .noAudio; short += 1 }
        }

        for name in segments {
            let file = try AVAudioFile(forReading: dir.appendingPathComponent(name))
            rate = file.processingFormat.sampleRate
            if envelope == nil { envelope = BreathingEnvelope(sampleRate: rate) }
            let chunk = AVAudioFrameCount(rate * 10)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { continue }
            while file.framePosition < file.length {
                try file.read(into: buffer, frameCount: chunk)
                let n = Int(buffer.frameLength); if n == 0 { break }
                let t = wall(atFile: fileSeconds)
                if let lw = lastWall, abs(t.timeIntervalSince(lw)) > 1.5 { gaps += 1; envelope?.reset(); pendingGap = true }
                lastWall = t.addingTimeInterval(Double(n) / rate)
                // a chunk may straddle a minute boundary: split it
                let startOffset = t.timeIntervalSince(nightStart)
                var consumed = 0
                while consumed < n {
                    let minute = Int(floor((startOffset + Double(consumed) / rate) / 60))
                    let minuteEnd = Double(minute + 1) * 60
                    let take = min(n - consumed, max(1, Int(((minuteEnd - (startOffset + Double(consumed) / rate)) * rate).rounded(.up))))
                    if minute != currentMinute { finish(currentMinute); currentMinute = minute; frames = []; samplesInMinute = 0; minuteHadGap = false }
                    if pendingGap { minuteHadGap = true; pendingGap = false }
                    let slice = UnsafeBufferPointer(start: buffer.floatChannelData![0] + consumed, count: take)
                    frames += envelope!.add(slice)
                    samplesInMinute += take
                    consumed += take
                }
                fileSeconds += Double(n) / rate
            }
        }
        finish(currentMinute)
        return Output(fields: fields, recomputedMinutes: fields.values.filter { $0 != .noAudio }.count, shortMinutes: short,
                      gapsFound: gaps, audioSeconds: fileSeconds)
    }
}
