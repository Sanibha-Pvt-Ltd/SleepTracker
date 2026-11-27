import AVFoundation
import Foundation
import Observation

/// Turns microphone buffers into "sound events per minute". Runs on the audio thread.
/// Audio is reduced to a loudness number per buffer and then discarded; nothing is stored or sent anywhere.
nonisolated final class SoundMeter: @unchecked Sendable {
    /// A buffer this many dB above the adaptive background level starts a sound event.
    private let eventThresholdDB: Float = 12
    /// Minimum gap between counted events, so one long noise counts once.
    private let refractorySeconds: Double = 2
    /// How quickly the background level follows a louder room (seconds).
    private let floorRiseSeconds: Double = 120

    private let lock = NSLock()
    private var startUptime: Double = 0
    private var floorDB: Float?
    private var isAbove = false
    private var lastEvent: Double = -.infinity
    private var minuteIndex = 0
    private var minuteEvents = 0
    private var minuteHasAudio = false
    private var closed: [Int] = []

    func reset() {
        lock.lock(); defer { lock.unlock() }
        startUptime = ProcessInfo.processInfo.systemUptime
        floorDB = nil; isAbove = false; lastEvent = -.infinity
        minuteIndex = 0; minuteEvents = 0; minuteHasAudio = false; closed = []
    }

    /// Installed from a nonisolated context so the tap block never assumes the main actor.
    func install(on node: AVAudioInputNode) {
        let format = node.outputFormat(forBus: 0)
        node.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.process(buffer)
        }
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0] else { return }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return }
        var sum: Float = 0
        for i in 0..<count { sum += samples[i] * samples[i] }
        let db = 20 * log10(max(sqrt(sum / Float(count)), 1e-7))
        let dt = Double(count) / buffer.format.sampleRate
        let now = ProcessInfo.processInfo.systemUptime

        lock.lock(); defer { lock.unlock() }
        advance(to: now)
        minuteHasAudio = true
        let floor = floorDB ?? db
        floorDB = db < floor ? db : floor + (db - floor) * Float(min(1, dt / floorRiseSeconds))
        let loud = db > (floorDB ?? db) + eventThresholdDB
        if loud && !isAbove && now - lastEvent >= refractorySeconds {
            minuteEvents += 1
            lastEvent = now
        }
        isAbove = loud
    }

    /// Closes every minute that has fully passed (wall-clock), so interruptions leave gaps instead of
    /// shifting later minutes. A minute with no audio at all is recorded as -1 ("no data").
    private func advance(to now: Double) {
        let index = Int((now - startUptime) / 60)
        while minuteIndex < index {
            closed.append(minuteHasAudio ? minuteEvents : -1)
            minuteIndex += 1
            minuteEvents = 0
            minuteHasAudio = false
        }
    }

    /// Minutes completed since the last call.
    func drain() -> [Int] {
        lock.lock(); defer { lock.unlock() }
        advance(to: ProcessInfo.processInfo.systemUptime)
        let out = closed
        closed = []
        return out
    }

    /// Final call when recording stops: completed minutes plus the current one if it has 30 s or more.
    func finish() -> [Int] {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        advance(to: now)
        var out = closed
        if (now - startUptime) - Double(minuteIndex) * 60 >= 30 { out.append(minuteHasAudio ? minuteEvents : -1) }
        closed = []
        return out
    }
}

enum MicrophoneAccess {
    case allowed, denied, notAsked
    var label: String {
        switch self { case .allowed: "Allowed"; case .denied: "Off in iOS Settings"; case .notAsked: "Asked when you start tracking" }
    }
}

enum SleepRecorderError: Error { case alreadyRecording, audioUnavailable(String) }

/// Overnight microphone listening. Requires the "audio" background mode so it keeps running while locked.
@Observable
final class SleepRecorder {
    private(set) var isRecording = false
    /// Set while iOS has paused recording (e.g. a phone call). Recording resumes when it ends.
    private(set) var isInterrupted = false

    /// Receives completed minutes on the main actor.
    @ObservationIgnored var onMinutes: (([Int]) -> Void)?
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let meter = SoundMeter()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var interruptionObserver: NSObjectProtocol?

    var access: MicrophoneAccess {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .allowed
        case .denied: .denied
        default: .notAsked
        }
    }

    func requestAccess() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start() throws {
        guard !isRecording else { throw SleepRecorderError.alreadyRecording }
        let session = AVAudioSession.sharedInstance()
        do {
            // .measurement turns off automatic gain, so loudness stays comparable through the night.
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true)
            meter.reset()
            meter.install(on: engine.inputNode)
            engine.prepare()
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            throw SleepRecorderError.audioUnavailable(error.localizedDescription)
        }
        isRecording = true
        isInterrupted = false
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began
            MainActor.assumeIsolated { self?.handleInterruption(began: began) }
        }
    }

    /// Stops listening and returns the minutes not yet delivered through `onMinutes`.
    func stop() -> [Int] {
        guard isRecording else { return [] }
        timer?.invalidate(); timer = nil
        if let o = interruptionObserver { NotificationCenter.default.removeObserver(o) }
        interruptionObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isRecording = false
        isInterrupted = false
        return meter.finish()
    }

    private func flush() {
        let minutes = meter.drain()
        if !minutes.isEmpty { onMinutes?(minutes) }
    }

    private func handleInterruption(began: Bool) {
        guard isRecording else { return }
        if began {
            isInterrupted = true
        } else {
            try? AVAudioSession.sharedInstance().setActive(true)
            isInterrupted = (try? engine.start()) == nil
        }
    }
}
