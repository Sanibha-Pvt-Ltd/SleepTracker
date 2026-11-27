import AVFoundation
import os
import SoundAnalysis

/// Real-time overnight audio analysis: one AVAudioEngine input tap feeds
///  1. an RMS level / noise-event (movement) detector,
///  2. SoundAnalysis' built-in classifier (snoring, cough, sneeze, speech), and
///  3. an optional short snore-clip recorder (2 s pre-roll + up to 7 s, so ≤ 9 s per clip, ≤ 30 clips per night).
///
/// All mutable state is owned by `queue`; the main actor only calls `start/stop/restart/drain`.
nonisolated final class SleepAudioPipeline: NSObject, SNResultsObserving, @unchecked Sendable {
    enum PipelineError: LocalizedError {
        case noInput
        var errorDescription: String? { "No microphone input is available on this device." }
    }

    struct Drain {
        var bins: [SleepMinute] = []
        var clips: [SleepClip] = []
        /// Smoothed loudness 0...1 for the live meter.
        var level: Float = 0
        var snoring = false
        var classifierActive = false
        /// Why the sound classifier stopped, for the on-screen notice.
        var classifierError: String?
        /// Most tap buffers waiting for the analysis queue at once since the last drain, and buffers dropped because
        /// the queue fell more than `maxBacklog` buffers behind (their audio is missing from the minute, never invented).
        var backlogMax = 0
        var droppedBuffers = 0
    }

    /// Upper bound on tap buffers waiting for analysis (about 4 s of audio at 48 kHz with 4096-frame buffers), so a
    /// stalled analysis queue cannot grow memory without limit overnight.
    static let maxBacklog = 48

    private struct Backlog {
        var pending = 0
        var max = 0
        var dropped = 0
        /// Drops not yet seen by the analysis queue: the next processed buffer is not contiguous with the previous one.
        var unseenDrops = false
    }

    static let maxClipsPerNight = 30
    /// A buffer whose largest sample reaches this is counted as clipped.
    static let clipLevel: Float = 0.999
    private static let preRoll: Double = 2
    private static let maxClipSeconds: Double = 9
    private static let minClipGap: TimeInterval = 240

    private struct TapBuffer: @unchecked Sendable {
        let buffer: AVAudioPCMBuffer
        let sampleTime: AVAudioFramePosition
    }

    private struct Accumulator {
        var levelSum: Float = 0
        var count = 0
        var peak: Float = 0
        var movement = 0
        var windows = 0
        var snoreWindows = 0
        var speechWindows = 0
        var disturbances = 0
        var soundEvents = 0
        var loudEvents = 0
        var uncertainEvents = 0
        var roomChanged = false
        var audioSeconds: Double = 0
        var clippedBuffers = 0
        var breathFrames: [Float] = []
        var breathGap = false

        func finalized() -> SleepMinute {
            guard count > 0 else { return SleepMinute(covered: false) }
            let b = BreathFields.measure(frames: breathFrames, hadGap: breathGap)
            return SleepMinute(level: levelSum / Float(count), peak: peak, movement: movement,
                               snore: windows == 0 ? 0 : Float(snoreWindows) / Float(windows),
                               disturbances: disturbances,
                               speech: windows == 0 ? 0 : Float(speechWindows) / Float(windows), covered: true,
                               soundEvents: soundEvents, loudEvents: loudEvents, uncertainEvents: uncertainEvents,
                               roomChanged: roomChanged ? true : nil,
                               audioSeconds: Float(audioSeconds), clippedFraction: Float(clippedBuffers) / Float(count),
                               breathingStatus: b.breathingStatus, breathingRate: b.breathingRate,
                               breathingPeriodicity: b.breathingPeriodicity,
                               breathEventStatus: b.breathEventStatus, breathCount: b.breathCount,
                               breathIntervalMean: b.breathIntervalMean, breathIntervalCV: b.breathIntervalCV,
                               breathCoverage: b.breathCoverage, breathContrast: b.breathContrast)
        }
    }

    // Immutable configuration
    private let queue = DispatchQueue(label: "app.drowse.sleep.audio", qos: .userInitiated)
    private var engine = AVAudioEngine()
    private let backlog = OSAllocatedUnfairLock(initialState: Backlog())
    private let startDate: Date
    private let saveClips: Bool
    private let clipsDirectory: URL

    // Queue-owned state
    private var sampleRate: Double = 44_100
    private var envelope = BreathingEnvelope(sampleRate: 44_100)
    #if DEBUG
    private var evaluationRecorder: EvaluationRecorder?
    #endif
    private var stagingSink: (@Sendable ([Float], Double, Date) -> Void)?
    private var analyzer: SNAudioStreamAnalyzer?
    private var classifierActive = false
    private var classifierError: String?
    private var cur = Accumulator()
    private var binIndex = 0
    private var completed: [SleepMinute] = []
    private var newClips: [SleepClip] = []
    private var liveLevel: Float = 0
    private var lastSnoreAt: Date?
    private var snoreTimes: [Date] = []
    private var lastCoughAt = Date.distantPast
    // background-noise tracker and sound events (one-second windows)
    private var tracker = SleepNoiseTracker()
    private var windowStart: Date?
    private var windowSumSquares: Double = 0
    private var windowFrames = 0
    private var snoreHistory: [Date] = []
    // pre-roll ring buffer (mono)
    private var ring: [Float] = []
    private var ringPos = 0
    private var ringFilled = 0
    // clip recorder
    private var clipFile: AVAudioFile?
    private var clipName = ""
    private var clipStart = Date()
    private var clipFrames = 0
    private var clipMaxFrames = 0
    private var clipBestConfidence: Float = 0
    private var clipCount = 0
    private var lastClipEnd = Date.distantPast

    init(startDate: Date, saveClips: Bool, clipsDirectory: URL) {
        self.startDate = startDate
        self.saveClips = saveClips
        self.clipsDirectory = clipsDirectory
        super.init()
    }

    #if DEBUG
    /// DEBUG builds only: also record the whole night for offline evaluation (see `EvaluationRecorder`).
    func enableEvaluationRecording(nightID: UUID) {
        queue.sync { evaluationRecorder = EvaluationRecorder(nightID: nightID, start: startDate) }
    }
    #endif

    // MARK: Control (main thread)

    /// Where captured mono samples go for sleep-stage inference. This pipeline stays the only microphone owner.
    func setStagingSink(_ sink: (@Sendable ([Float], Double, Date) -> Void)?) {
        queue.sync { stagingSink = sink }
    }

    /// Shared audio-session configuration for all Drowse features (mixes with other audio, never `.measurement`).
    static func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try session.setActive(true)
    }

    var isRunning: Bool { engine.isRunning }

    func start() throws {
        try Self.configureSession()
        try configureEngine()
    }

    /// Rebuilds the tap after an interruption or route change (the input format may have changed). After a media
    /// services reset every audio object is invalid, so `newEngine` replaces the engine itself.
    func restart(newEngine: Bool = false) throws {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if newEngine { engine = AVAudioEngine() }
        queue.sync { finishClip() }
        try Self.configureSession()
        try configureEngine()
    }

    private func configureEngine() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw PipelineError.noInput }

        queue.sync { prepareState(format: format) }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, time in
            guard let self else { return }
            let accepted = self.backlog.withLock { b -> Bool in
                guard b.pending < Self.maxBacklog else { b.dropped += 1; b.unseenDrops = true; return false }
                b.pending += 1
                b.max = Swift.max(b.max, b.pending)
                return true
            }
            guard accepted else { return }
            guard let copy = Self.copy(buffer) else { self.backlog.withLock { $0.pending -= 1 }; return }
            let tap = TapBuffer(buffer: copy, sampleTime: time.sampleTime)
            self.queue.async {
                let gap = self.backlog.withLock { b -> Bool in
                    b.pending -= 1
                    defer { b.unseenDrops = false }
                    return b.unseenDrops
                }
                if gap { self.cur.breathGap = true; self.envelope.reset() }
                self.process(tap)
            }
        }
        engine.prepare()
        try engine.start()
    }

    /// Stops capture and returns whatever has not been drained yet, including the partially filled last minute.
    func stop() -> Drain {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        return queue.sync {
            finishClip()
            #if DEBUG
            evaluationRecorder?.finish()
            evaluationRecorder = nil
            #endif
            analyzer?.removeAllRequests()
            analyzer = nil
            if cur.count > 0 { completed.append(cur.finalized()) }
            cur = Accumulator()
            return takeDrain()
        }
    }

    func drain() -> Drain { queue.sync { takeDrain() } }

    private func takeDrain() -> Drain {
        defer { completed.removeAll(); newClips.removeAll() }
        let snoring = lastSnoreAt.map { Date().timeIntervalSince($0) < 3 } ?? false
        let b = backlog.withLock { b -> Backlog in
            let out = b
            b.max = b.pending
            b.dropped = 0
            return out
        }
        return Drain(bins: completed, clips: newClips, level: liveLevel, snoring: snoring,
                     classifierActive: classifierActive, classifierError: classifierError,
                     backlogMax: b.max, droppedBuffers: b.dropped)
    }

    // MARK: Setup (queue)

    private func prepareState(format: AVAudioFormat) {
        sampleRate = format.sampleRate
        envelope = BreathingEnvelope(sampleRate: format.sampleRate)
        cur.breathGap = true            // a (re)start breaks the breathing rhythm's continuity
        // A (re)start is an interruption: the tracker drops open events and any pending confirmation, and the missing
        // time is never treated as silence.
        windowStart = nil; windowSumSquares = 0; windowFrames = 0
        tracker.interrupt(at: Date().timeIntervalSince(startDate))
        #if DEBUG
        evaluationRecorder?.markRestart()
        #endif
        ring = [Float](repeating: 0, count: Int(sampleRate * Self.preRoll))
        ringPos = 0
        ringFilled = 0
        analyzer?.removeAllRequests()
        analyzer = nil
        classifierActive = false
        classifierError = nil
        do {
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            let analyzer = SNAudioStreamAnalyzer(format: format)
            try analyzer.add(request, withObserver: self)
            self.analyzer = analyzer
            classifierActive = true
        } catch {
            // Loudness-only mode; the UI reports `classifierActive == false` and the reason.
            classifierError = "setup failed: \(error.localizedDescription) [\(format.sampleRate) Hz, \(format.channelCount) ch]"
        }
    }

    /// Below about -120 dBFS the signal is digital silence, not a quiet room (a phone's own noise floor is near
    /// -90 dBFS). The same limit is used in tests.
    static let unusableInputRMS: Float = 1e-6

    static func isUsableInput(rms: Float) -> Bool { rms.isFinite && rms >= unusableInputRMS }

    private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength),
              let src = buffer.floatChannelData, let dst = out.floatChannelData else { return nil }
        out.frameLength = buffer.frameLength
        let bytes = Int(buffer.frameLength) * MemoryLayout<Float>.size
        for c in 0..<Int(buffer.format.channelCount) { memcpy(dst[c], src[c], bytes) }
        return out
    }

    // MARK: Processing (queue)

    private func process(_ tap: TapBuffer) {
        let buffer = tap.buffer
        let n = Int(buffer.frameLength)
        guard n > 0, let channels = buffer.floatChannelData else { return }
        let channelCount = Int(buffer.format.channelCount)

        var sumSquares: Float = 0
        var maxAbs: Float = 0
        let mono = [Float](unsafeUninitializedCapacity: n) { out, count in
            for i in 0..<n {
                var s = channels[0][i]
                if channelCount > 1 {
                    for c in 1..<channelCount { s += channels[c][i] }
                    s /= Float(channelCount)
                }
                out[i] = s
                sumSquares += s * s
                maxAbs = max(maxAbs, abs(s))
            }
            count = n
        }
        let rms = (sumSquares / Float(n)).squareRoot()
        let now = Date()
        // The staging provider (if any) gets every buffer, including silent ones, so it can judge input health itself.
        stagingSink?(mono, sampleRate, now.addingTimeInterval(-Double(n) / sampleRate))
        // Exact digital silence (or NaN samples) means the microphone delivered nothing usable: muted, route lost,
        // permission revoked. A real room's noise floor is far above it. Such a buffer adds no level and no events, so
        // its minute stays uncovered (unknown) instead of reading as very quiet and therefore deep.
        #if DEBUG
        evaluationRecorder?.write(mono, sampleRate: sampleRate)
        #endif
        guard Self.isUsableInput(rms: rms) else {
            rollBin(now)
            // the breathing rhythm cannot span a stretch of unusable input
            cur.breathGap = true
            envelope.reset()
            return
        }
        let db = 20 * log10(max(rms, 1e-5))
        let level = min(1, max(0, (db + 80) / 60))

        rollBin(now)
        cur.levelSum += level
        cur.count += 1
        cur.peak = max(cur.peak, level)
        cur.audioSeconds += Double(n) / sampleRate
        if maxAbs >= Self.clipLevel { cur.clippedBuffers += 1 }
        cur.breathFrames += envelope.add(mono)
        liveLevel = liveLevel * 0.6 + level * 0.4

        trackWindow(sumSquares: sumSquares, frames: n, now: now)

        if clipFile != nil { writeClip(mono, now: now) }
        pushRing(mono)

        analyzer?.analyze(buffer, atAudioFramePosition: tap.sampleTime)
    }

    private func rollBin(_ now: Date) {
        let idx = max(0, Int(now.timeIntervalSince(startDate) / 60))
        guard idx > binIndex else { return }
        completed.append(cur.finalized())
        if idx - binIndex > 1 { completed.append(contentsOf: Array(repeating: SleepMinute(covered: false), count: idx - binIndex - 1)) }
        binIndex = idx
        cur = Accumulator()
    }

    // MARK: Background noise and sound events

    /// Aggregates buffers into one-second windows (mean power, same dBFS scale as `level`) and feeds the tracker.
    private func trackWindow(sumSquares: Float, frames: Int, now: Date) {
        if windowStart == nil { windowStart = now }
        windowSumSquares += Double(sumSquares)
        windowFrames += frames
        guard let start = windowStart, now.timeIntervalSince(start) >= 1, windowFrames > 0 else { return }
        let rms = Float((windowSumSquares / Double(windowFrames)).squareRoot())
        let db = 20 * log10(max(rms, 1e-5))
        windowStart = nil; windowSumSquares = 0; windowFrames = 0

        let output = tracker.add(db: db, at: now.timeIntervalSince(startDate))
        for event in output.events { record(event) }
        if output.roomChange != nil { cur.roomChanged = true }
    }

    /// Counts one finished sound event. Every event is kept in `soundEvents`; how much it counts as movement is
    /// decided by `SleepNoiseTracker.Event.evidence`: snoring at the same time is not movement, and events from the
    /// first 3 minutes (phone setup) are uncertain, not wake evidence.
    private func record(_ event: SleepNoiseTracker.Event) {
        cur.soundEvents += 1
        if event.severity >= .loud { cur.loudEvents += 1 }
        let begin = startDate.addingTimeInterval(event.start)
        let end = startDate.addingTimeInterval(event.end)
        let snoreNearby = snoreHistory.contains { $0 > begin.addingTimeInterval(-1.5) && $0 < end.addingTimeInterval(3) }
        switch event.evidence(snoreNearby: snoreNearby) {
        case .movement: cur.movement += 1
        case .uncertain: cur.uncertainEvents += 1
        case .none: break
        }
    }

    // MARK: Classification results

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        func conf(_ id: String) -> Float { Float(result.classification(forIdentifier: id)?.confidence ?? 0) }
        let snore = conf("snoring"), cough = max(conf("cough"), conf("sneeze")), speech = conf("speech")
        queue.async { self.apply(snore: snore, cough: cough, speech: speech) }
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {
        let message = "stopped: \(error.localizedDescription)"
        queue.async { self.classifierActive = false; self.classifierError = message }
    }

    func requestDidComplete(_ request: SNRequest) {}

    private func apply(snore: Float, cough: Float, speech: Float) {
        let now = Date()
        cur.windows += 1
        if snore >= 0.5 {
            cur.snoreWindows += 1
            lastSnoreAt = now
            snoreHistory.append(now)
            snoreHistory.removeAll { now.timeIntervalSince($0) > 60 }
            snoreTimes.append(now)
            snoreTimes.removeAll { now.timeIntervalSince($0) > 8 }
            if clipFile != nil { clipBestConfidence = max(clipBestConfidence, snore) }
            else if snore >= 0.6, snoreTimes.count >= 3 { startClip(now: now, confidence: snore) }
        }
        if cough >= 0.6, now.timeIntervalSince(lastCoughAt) > 2 {
            cur.disturbances += 1
            lastCoughAt = now
        }
        if speech >= 0.6 { cur.speechWindows += 1 }
    }

    // MARK: Snore clips

    private func pushRing(_ mono: [Float]) {
        guard !ring.isEmpty else { return }
        for s in mono {
            ring[ringPos] = s
            ringPos = (ringPos + 1) % ring.count
        }
        ringFilled = min(ring.count, ringFilled + mono.count)
    }

    private func ringSnapshot() -> [Float] {
        if ringFilled < ring.count { return Array(ring[0..<ringFilled]) }
        return Array(ring[ringPos...]) + Array(ring[..<ringPos])
    }

    private func startClip(now: Date, confidence: Float) {
        guard saveClips, clipCount < Self.maxClipsPerNight, now.timeIntervalSince(lastClipEnd) > Self.minClipGap else { return }
        let name = "snore-\(clipCount + 1).m4a"
        let url = clipsDirectory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: clipsDirectory, withIntermediateDirectories: true)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 48_000,
            ]
            let file = try AVAudioFile(forWriting: url, settings: settings)
            clipFile = file
            clipName = name
            clipFrames = 0
            clipMaxFrames = Int(sampleRate * Self.maxClipSeconds)
            clipBestConfidence = confidence
            let pre = ringSnapshot()
            clipStart = now.addingTimeInterval(-Double(pre.count) / sampleRate)
            clipCount += 1
            writeClip(pre, now: now)
        } catch {
            clipFile = nil
        }
    }

    private func writeClip(_ samples: [Float], now: Date) {
        guard let file = clipFile, !samples.isEmpty else { return }
        let room = clipMaxFrames - clipFrames
        let count = min(samples.count, room)
        if count > 0,
           let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)),
           let dst = buf.floatChannelData {
            buf.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { _ = memcpy(dst[0], $0.baseAddress!, count * MemoryLayout<Float>.size) }
            do {
                try file.write(from: buf)
                clipFrames += count
            } catch {
                clipFrames = clipMaxFrames
            }
        }
        if clipFrames >= clipMaxFrames { finishClip() }
    }

    private func finishClip() {
        guard let file = clipFile else { return }
        let url = file.url
        clipFile = nil   // releasing the AVAudioFile finalises the m4a
        lastClipEnd = Date()
        let duration = Double(clipFrames) / sampleRate
        if duration < 2 {
            try? FileManager.default.removeItem(at: url)
            clipCount -= 1
            return
        }
        newClips.append(SleepClip(date: clipStart, duration: duration, file: clipName, confidence: clipBestConfidence))
    }
}
