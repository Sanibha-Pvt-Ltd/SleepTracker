import Foundation
import AVFoundation
import AudioToolbox
import MediaPlayer
import UIKit
import Observation

/// Plays up to `maxLayers` procedurally synthesized sounds at once through a single AVAudioEngine.
/// Each layer is an `AVAudioSourceNode` running a `SynthVoice`; nothing is loaded from disk or network.
@Observable
final class SoundEngine {
    static let shared = SoundEngine()

    static let maxLayers = 5
    static let defaultLayerVolume: Float = 0.7
    static let fadeOutDuration: TimeInterval = 30
    static let timerPresetMinutes = [15, 30, 45, 60, 90, 120]

    // MARK: Observable state

    private(set) var layers: [SoundLayer] = []
    private(set) var isPlaying = false
    private(set) var masterVolume: Float = 0.8
    /// Name of the saved/preset mix that produced the current layers, cleared when the user edits layers.
    private(set) var activeMixName: String?
    private(set) var timerEnd: Date?
    private(set) var timerSecondsRemaining = 0
    private(set) var timerTotalSeconds = 0
    private(set) var errorMessage: String?

    var isTimerActive: Bool { timerEnd != nil }

    /// Short description of what is playing, used by the mini player and Now Playing.
    var title: String {
        if let activeMixName { return activeMixName }
        let names = layers.compactMap { $0.kind?.title }
        switch names.count {
        case 0: return "Nothing playing"
        case 1: return names[0]
        case 2: return names.joined(separator: " + ")
        default: return "\(names[0]) + \(names.count - 1) more"
        }
    }

    // MARK: Private state

    private struct ActiveVoice {
        let node: AVAudioSourceNode
        let voice: SynthVoice
    }

    private struct Persisted: Codable {
        var layers: [SoundLayer]
        var master: Float
        var mixName: String?
    }

    @ObservationIgnored private let gains = SynthGains(master: 0.8, fade: 0)
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var format: AVAudioFormat?
    @ObservationIgnored private var voices: [String: ActiveVoice] = [:]
    @ObservationIgnored private var configObserver: NSObjectProtocol?
    @ObservationIgnored private var tickTimer: Timer?
    @ObservationIgnored private var pauseTask: Task<Void, Never>?
    @ObservationIgnored private var resumeAfterInterruption = false
    @ObservationIgnored private let defaultsKey = "drowse.sounds.state.v1"
    @ObservationIgnored private lazy var artwork: MPMediaItemArtwork = Self.makeArtwork()

    // MARK: Init

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let state = try? JSONDecoder().decode(Persisted.self, from: data) {
            layers = Array(state.layers.filter { $0.kind != nil }.prefix(Self.maxLayers))
            masterVolume = min(max(state.master, 0.05), 1)
            activeMixName = layers.isEmpty ? nil : state.mixName
            gains.master.pointee = masterVolume
        }
        setUpRemoteCommands()
        observeSystemNotifications()
    }

    // MARK: Layer control

    func contains(_ kind: SoundKind) -> Bool {
        layers.contains { $0.soundID == kind.rawValue }
    }

    func volume(of kind: SoundKind) -> Float {
        layers.first { $0.soundID == kind.rawValue }?.volume ?? Self.defaultLayerVolume
    }

    /// Adds the sound if absent (starting playback) or removes it. Returns `false` if the layer limit blocked it.
    @discardableResult
    func toggle(_ kind: SoundKind) -> Bool {
        if contains(kind) {
            remove(kind)
            return true
        }
        guard layers.count < Self.maxLayers else { return false }
        layers.append(SoundLayer(soundID: kind.rawValue, volume: Self.defaultLayerVolume))
        activeMixName = nil
        layersChanged()
        if !isPlaying { play() }
        return true
    }

    func remove(_ kind: SoundKind) {
        guard let index = layers.firstIndex(where: { $0.soundID == kind.rawValue }) else { return }
        layers.remove(at: index)
        activeMixName = nil
        if layers.isEmpty {
            stopAll()
        } else {
            layersChanged()
        }
    }

    func setVolume(_ volume: Float, for kind: SoundKind) {
        guard let index = layers.firstIndex(where: { $0.soundID == kind.rawValue }) else { return }
        layers[index].volume = min(max(volume, 0), 1)
        voices[kind.rawValue]?.voice.level = layers[index].volume
        activeMixName = nil
        persist()
    }

    func setMasterVolume(_ volume: Float) {
        masterVolume = min(max(volume, 0), 1)
        gains.master.pointee = masterVolume
        persist()
    }

    /// Replaces the whole mix and starts playing it.
    func apply(_ mix: SoundMix) {
        let valid = Array(mix.layers.filter { $0.kind != nil }.prefix(Self.maxLayers))
        guard !valid.isEmpty else { return }
        layers = valid
        activeMixName = mix.name
        layersChanged()
        play()
    }

    func renameActiveMix(from old: String, to new: String) {
        if activeMixName == old { activeMixName = new; persist(); updateNowPlaying() }
    }

    // MARK: Transport

    func play() {
        guard !layers.isEmpty, !isActivating else { return }
        pauseTask?.cancel()
        pauseTask = nil
        isActivating = true
        DrowseAudioSession.activate { [weak self] in
            guard let self else { return }
            self.isActivating = false
            self.startEngine()
        }
    }

    private func startEngine() {
        guard !layers.isEmpty else { return }
        let engine = ensureEngine()
        syncVoices()
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                errorMessage = "Audio couldn't start. Check your volume and try again."
                isPlaying = false
                applyFade()
                return
            }
        }
        errorMessage = nil
        isPlaying = true
        applyFade()
        updateNowPlaying()
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        applyFade()
        updateNowPlaying()
        schedulePause()
    }

    func togglePlayback() {
        if isPlaying { pause() } else { play() }
    }

    /// Fades everything out, clears all layers and cancels the sleep timer.
    func stopAll() {
        cancelTimer()
        isPlaying = false
        applyFade()
        for id in Array(voices.keys) { retireVoice(id) }
        layers = []
        activeMixName = nil
        persist()
        updateNowPlaying()
        schedulePause()
    }

    // MARK: Sleep timer

    func startTimer(minutes: Int) { startTimer(seconds: minutes * 60) }

    func startTimer(seconds: Int) {
        guard seconds > 0 else { return }
        timerTotalSeconds = seconds
        timerSecondsRemaining = seconds
        timerEnd = Date().addingTimeInterval(TimeInterval(seconds))
        scheduleTick()
        applyFade()
    }

    func cancelTimer() {
        timerEnd = nil
        timerSecondsRemaining = 0
        timerTotalSeconds = 0
        tickTimer?.invalidate()
        tickTimer = nil
        applyFade()
    }

    private func scheduleTick() {
        tickTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func tick() {
        guard let end = timerEnd else {
            tickTimer?.invalidate()
            tickTimer = nil
            return
        }
        let remaining = end.timeIntervalSinceNow
        if remaining <= 0 {
            cancelTimer()
            pause()
            return
        }
        let seconds = Int(remaining.rounded(.up))
        if seconds != timerSecondsRemaining { timerSecondsRemaining = seconds }
        applyFade()
    }

    /// Fade target: 0 when paused, ramps down linearly through the last 30 s of a sleep timer.
    private func applyFade() {
        var target: Float = isPlaying ? 1 : 0
        if isPlaying, let end = timerEnd {
            let remaining = end.timeIntervalSinceNow
            if remaining < Self.fadeOutDuration {
                target = Float(max(0, remaining) / Self.fadeOutDuration)
            }
        }
        gains.fade.pointee = target
    }

    // MARK: Engine plumbing

    @ObservationIgnored private var isActivating = false


    private func ensureEngine() -> AVAudioEngine {
        if let engine { return engine }
        let newEngine = AVAudioEngine()
        let rate = newEngine.outputNode.outputFormat(forBus: 0).sampleRate
        let fmt = AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : 48_000, channels: 2)!

        // A peak limiter after the mixer keeps stacked layers from clipping.
        let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0))
        newEngine.attach(limiter)
        newEngine.connect(newEngine.mainMixerNode, to: limiter, format: fmt)
        newEngine.connect(limiter, to: newEngine.outputNode, format: fmt)

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: newEngine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildAfterConfigurationChange() }
        }
        engine = newEngine
        format = fmt
        return newEngine
    }

    private func tearDownEngine() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        engine?.stop()
        engine = nil
        format = nil
        voices = [:]
    }

    private func rebuildAfterConfigurationChange() {
        let wasPlaying = isPlaying
        tearDownEngine()
        if wasPlaying {
            isPlaying = false
            play()
        }
    }

    private func layersChanged() {
        persist()
        if engine != nil { syncVoices() }
        updateNowPlaying()
    }

    /// Makes the set of attached source nodes match `layers`.
    private func syncVoices() {
        guard let engine, let format else { return }
        let wanted = Set(layers.map(\.soundID))
        for id in Array(voices.keys) where !wanted.contains(id) { retireVoice(id) }
        for layer in layers {
            guard let kind = layer.kind else { continue }
            if let active = voices[layer.soundID] {
                active.voice.level = layer.volume
                continue
            }
            let voice = SynthFactory.makeVoice(kind, sampleRate: Float(format.sampleRate), gains: gains)
            voice.level = layer.volume
            let node = SynthFactory.makeNode(voice: voice, format: format)
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            voices[layer.soundID] = ActiveVoice(node: node, voice: voice)
        }
    }

    /// Fades a voice to silence, then detaches its node once the fade has finished.
    private func retireVoice(_ id: String) {
        guard let active = voices.removeValue(forKey: id) else { return }
        active.voice.level = 0
        Task { [node = active.node] in
            try? await Task.sleep(for: .milliseconds(500))
            node.engine?.detach(node)
        }
    }

    private func schedulePause() {
        pauseTask?.cancel()
        pauseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self, !self.isPlaying else { return }
            self.engine?.pause()
        }
    }

    // MARK: System integration

    private func observeSystemNotifications() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated { self?.handleInterruption(type: type, options: options) }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated { self?.handleRouteChange(reason: reason) }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildAfterConfigurationChange() }
        }
    }

    private func handleInterruption(type: UInt?, options: UInt?) {
        guard let type, let kind = AVAudioSession.InterruptionType(rawValue: type) else { return }
        switch kind {
        case .began:
            if isPlaying {
                resumeAfterInterruption = true
                isPlaying = false
                applyFade()
                updateNowPlaying()
            }
        case .ended:
            let shouldResume = options.map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? false
            if resumeAfterInterruption && shouldResume { play() }
            resumeAfterInterruption = false
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reason: UInt?) {
        guard let reason, let why = AVAudioSession.RouteChangeReason(rawValue: reason) else { return }
        // Headphones unplugged / Bluetooth disconnected: don't suddenly blast the speaker.
        if why == .oldDeviceUnavailable, isPlaying { pause() }
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayback() }
            return .success
        }
        center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.seekForwardCommand.isEnabled = false
        center.seekBackwardCommand.isEnabled = false
        center.changePlaybackPositionCommand.isEnabled = false
    }

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard !layers.isEmpty else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "Drowse",
            MPMediaItemPropertyAlbumTitle: "Sleep Sounds",
            MPMediaItemPropertyArtwork: artwork,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        center.playbackState = isPlaying ? .playing : .paused
    }

    /// Rendered up front and wrapped in a nonisolated closure: MediaPlayer calls the provider off the main thread.
    nonisolated private static func makeArtwork() -> MPMediaItemArtwork {
        let size = CGSize(width: 512, height: 512)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(red: 0.17, green: 0.18, blue: 0.40, alpha: 1).cgColor,
                          UIColor(red: 0.05, green: 0.06, blue: 0.14, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray,
                                         locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero,
                                                     end: CGPoint(x: size.width, y: size.height), options: [])
            }
            let config = UIImage.SymbolConfiguration(pointSize: 220, weight: .regular)
            if let symbol = UIImage(systemName: "moon.stars.fill", withConfiguration: config)?
                .withTintColor(UIColor(red: 0.75, green: 0.78, blue: 1, alpha: 1), renderingMode: .alwaysOriginal) {
                let rect = CGRect(x: (size.width - symbol.size.width) / 2, y: (size.height - symbol.size.height) / 2,
                                  width: symbol.size.width, height: symbol.size.height)
                symbol.draw(in: rect)
            }
        }
        return MPMediaItemArtwork(boundsSize: size) { _ in image }
    }

    // MARK: Persistence

    private func persist() {
        let state = Persisted(layers: layers, master: masterVolume, mixName: activeMixName)
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}
