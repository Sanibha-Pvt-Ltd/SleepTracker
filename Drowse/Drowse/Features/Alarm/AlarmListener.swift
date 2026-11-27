import AVFoundation
import Observation

/// Thread-safe running mean-square accumulator fed from the audio tap.
nonisolated final class AlarmRMSMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var sumSquares = 0.0
    private var count = 0

    func ingest(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }
        let ch = data[0]
        var s = 0.0
        for i in 0..<n { let v = Double(ch[i]); s += v * v }
        lock.lock(); sumSquares += s; count += n; lock.unlock()
    }

    /// Mean level since the previous call in dBFS, or nil if no audio arrived.
    func takeDecibels() -> Double? {
        lock.lock()
        let s = sumSquares, c = count
        sumSquares = 0; count = 0
        lock.unlock()
        guard c > 0 else { return nil }
        return 10 * log10(max(s / Double(c), 1e-10))
    }

    static func tapBlock(_ meter: AlarmRMSMeter) -> AVAudioNodeTapBlock {
        { buffer, _ in meter.ingest(buffer) }
    }
}

/// Optional "smart detection": listens through the microphone while the app is open or running in the background
/// (kept alive by the audio background mode) and reports sustained movement noise. Nothing is recorded or stored.
@Observable
final class AlarmListener {
    static let shared = AlarmListener()

    enum State: Equatable {
        case idle
        case starting
        case listening
        case denied
        case failed(String)
    }

    private(set) var state: State = .idle
    /// 0...1 meter for the UI.
    private(set) var level: Double = 0
    /// True once the baseline noise floor has been learned.
    private(set) var isCalibrated = false
    /// True when recent noise looks like movement or stirring.
    private(set) var movementDetected = false

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private let meter = AlarmRMSMeter()
    @ObservationIgnored private var baseline = -70.0
    @ObservationIgnored private var seconds = 0
    @ObservationIgnored private var events: [Date] = []

    private static let calibrationSeconds = 120
    private init() {}

    var isListening: Bool { state == .listening }

    func start() async {
        guard state != .listening, state != .starting else { return }
        state = .starting
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { state = .denied; return }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            state = .failed("Could not start the audio session.")
            return
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            state = .failed("No microphone input is available on this device.")
            return
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: AlarmRMSMeter.tapBlock(meter))
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            state = .failed("The microphone could not be started.")
            return
        }
        self.engine = engine
        _ = meter.takeDecibels()
        seconds = 0
        events = []
        isCalibrated = false
        movementDetected = false
        state = .listening
    }

    func stop() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        if state == .listening || state == .starting { state = .idle }
        level = 0
        movementDetected = false
        isCalibrated = false
        events = []
    }

    /// Call once per second while listening.
    func tick(now: Date = .now) {
        guard state == .listening, let db = meter.takeDecibels() else { return }
        level = min(1, max(0, (db + 80) / 60))
        seconds += 1
        if seconds <= 10 {
            baseline = seconds == 1 ? db : baseline + (db - baseline) / Double(seconds)
        } else if db < baseline + 6 {
            // Slowly follow the room's quiet level, ignoring loud events.
            baseline += (db - baseline) / (seconds < Self.calibrationSeconds ? 20 : 300)
        }
        isCalibrated = seconds >= Self.calibrationSeconds
        if isCalibrated, db > baseline + 10, db > -55 { events.append(now) }
        events.removeAll { now.timeIntervalSince($0) > 30 }
        movementDetected = isCalibrated && events.count >= 4
    }
}
