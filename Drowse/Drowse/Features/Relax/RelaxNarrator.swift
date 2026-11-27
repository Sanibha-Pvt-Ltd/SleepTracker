import AVFoundation
import MediaPlayer
import Observation

/// Narrator voices bundled with the app. Audio was pre-rendered with an open neural text-to-speech model
/// (Kokoro, Apache-2.0), so playback is fully offline and sounds like a person, not a system voice.
enum RelaxVoice: String, CaseIterable, Identifiable {
    case heart, george

    var id: String { rawValue }
    var name: String {
        switch self {
        case .heart: "Heart"
        case .george: "George"
        }
    }
    var detail: String {
        switch self {
        case .heart: "Warm storyteller"
        case .george: "Low and calm"
        }
    }
}

/// Plays the pre-rendered narration of a `RelaxItem`, one paragraph file at a time (each file already ends
/// with that paragraph's pause). Supports paragraph navigation, speed, a sleep timer with a smooth volume
/// fade, background playback and lock-screen controls.
@Observable
final class RelaxNarrator: NSObject, AVAudioPlayerDelegate {
    static let shared = RelaxNarrator()

    static let speedOptions: [Double] = [0.8, 0.9, 1.0, 1.15, 1.3]
    static let timerOptions: [Int] = [10, 15, 20, 30, 45, 60]
    /// Last minute of the sleep timer is a fade to silence.
    private static let fadeSeconds: TimeInterval = 60

    // MARK: Observable state
    private(set) var item: RelaxItem?
    private(set) var paragraphIndex = 0
    private(set) var isPlaying = false
    private(set) var isPaused = false
    private(set) var hasFinished = false
    private(set) var progress: Double = 0
    private(set) var timerRemaining: TimeInterval?
    private(set) var endedBySleepTimer = false
    private(set) var speed: Double
    private(set) var voice: RelaxVoice
    private(set) var timerMinutes: Int?

    var isActive: Bool { item != nil }

    // MARK: Private state
    @ObservationIgnored private var player: AVAudioPlayer?
    /// Duration (at 1.0x) of every paragraph file of the loaded item, including its trailing pause.
    @ObservationIgnored private var durations: [Double] = []
    @ObservationIgnored private var totalDuration: Double = 1
    @ObservationIgnored private var timerEnd: Date?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var remoteRegistered = false
    @ObservationIgnored private var observersRegistered = false
    @ObservationIgnored private static let speedKey = "relax.speed.v1"
    @ObservationIgnored private static let voiceKey = "relax.voice.v2"
    @ObservationIgnored private static let manifest: [String: [String: [Double]]] = {
        guard let url = Bundle.main.url(forResource: "narration_manifest", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [String: [Double]]].self, from: data) else { return [:] }
        return decoded
    }()

    private override init() {
        let saved = UserDefaults.standard.double(forKey: Self.speedKey)
        speed = saved > 0 ? saved : 1.0
        voice = UserDefaults.standard.string(forKey: Self.voiceKey).flatMap(RelaxVoice.init(rawValue:)) ?? .heart
        super.init()
    }

    /// Exact audio length in minutes at 1.0x for the current voice, falling back to a word-count estimate.
    func audioMinutes(for item: RelaxItem) -> Int {
        guard let seconds = Self.manifest[voice.rawValue]?[item.id]?.reduce(0, +) else { return item.estimatedMinutes }
        return max(1, Int((seconds / 60).rounded()))
    }

    func setVoice(_ v: RelaxVoice) {
        guard v != voice else { return }
        voice = v
        UserDefaults.standard.set(v.rawValue, forKey: Self.voiceKey)
        guard item != nil, !hasFinished else { return }
        // Keep the listener's place: restart the current paragraph in the new voice.
        let wasPaused = isPaused
        let index = paragraphIndex
        loadDurations()
        startParagraph(index)
        if wasPaused { pause() }
    }

    func setSpeed(_ s: Double) {
        speed = s
        UserDefaults.standard.set(s, forKey: Self.speedKey)
        player?.rate = Float(s)
    }

    // MARK: Transport

    /// Loads and starts an item. Re-selecting the current item just resumes it.
    func play(_ new: RelaxItem) {
        if item?.id == new.id {
            if hasFinished { restartFromBeginning() } else if !isPlaying { resume() }
            return
        }
        RelaxMusicPlayer.shared.stop()
        load(new)
        RelaxStore.shared.markPlayed(new)
        startParagraph(0)
    }

    func togglePlayPause() {
        guard item != nil else { return }
        if hasFinished { restartFromBeginning() }
        else if isPlaying { pause() }
        else { resume() }
    }

    func pause() {
        guard isPlaying else { return }
        player?.pause()
        isPlaying = false
        isPaused = true
        updateNowPlaying()
    }

    func resume() {
        guard item != nil, !isPlaying else { return }
        if hasFinished { restartFromBeginning(); return }
        endedBySleepTimer = false
        if let player, isPaused {
            withSession {
                player.volume = self.currentVolume()
                player.play()
                self.isPlaying = true
                self.isPaused = false
                self.updateNowPlaying()
            }
        } else {
            startParagraph(paragraphIndex)
        }
    }

    /// Skip by whole paragraphs. A negative delta first returns to the start of the current paragraph
    /// when the narrator is part-way through it.
    func skip(by delta: Int) {
        guard let item else { return }
        var target = paragraphIndex + delta
        if delta < 0, (player?.currentTime ?? 0) > 2 { target = paragraphIndex }
        target = min(max(target, 0), item.paragraphs.count - 1)
        endedBySleepTimer = false
        hasFinished = false
        startParagraph(target)
    }

    func jump(toParagraph p: Int) {
        guard let item, p >= 0, p < item.paragraphs.count else { return }
        endedBySleepTimer = false
        hasFinished = false
        startParagraph(p)
    }

    func restartFromBeginning() {
        guard item != nil else { return }
        endedBySleepTimer = false
        hasFinished = false
        startParagraph(0)
    }

    func stop() {
        player?.stop()
        player = nil
        stopTicker()
        isPlaying = false
        isPaused = false
        hasFinished = false
        item = nil
        durations = []
        progress = 0
        paragraphIndex = 0
        cancelSleepTimer()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Sleep timer

    func setSleepTimer(minutes: Int?) {
        guard let minutes else { cancelSleepTimer(); return }
        timerMinutes = minutes
        timerEnd = Date().addingTimeInterval(Double(minutes) * 60)
        timerRemaining = Double(minutes) * 60
        startTickerIfNeeded()
    }

    private func cancelSleepTimer() {
        timerEnd = nil
        timerRemaining = nil
        timerMinutes = nil
        player?.volume = 1
    }

    private func endBySleepTimer() {
        cancelSleepTimer()
        player?.pause()
        isPlaying = false
        isPaused = true
        endedBySleepTimer = true
        updateNowPlaying()
    }

    /// 1 until the last minute of the sleep timer, then a linear fade to silence.
    private func currentVolume() -> Float {
        guard let end = timerEnd else { return 1 }
        return Float(min(1, max(0, end.timeIntervalSinceNow / Self.fadeSeconds)))
    }

    // MARK: Playback

    private func load(_ new: RelaxItem) {
        item = new
        hasFinished = false
        endedBySleepTimer = false
        paragraphIndex = 0
        progress = 0
        loadDurations()
        registerObserversIfNeeded()
        registerRemoteIfNeeded()
    }

    private func loadDurations() {
        guard let item else { return }
        if let exact = Self.manifest[voice.rawValue]?[item.id] {
            durations = exact
        } else {
            let each = Double(item.estimatedMinutes) * 60 / Double(max(1, item.paragraphs.count))
            durations = [Double](repeating: each, count: item.paragraphs.count)
        }
        totalDuration = max(1, durations.reduce(0, +))
    }

    /// Runs `body` once the audio session is active. Activation happens off the main thread the first time (and
    /// again after an interruption); later calls, such as moving to the next paragraph, run immediately.
    private func withSession(_ body: @escaping @MainActor () -> Void) {
        if sessionActive { body(); return }
        DrowseAudioSession.activate { [weak self] in
            self?.sessionActive = true
            body()
        }
    }

    private func startParagraph(_ index: Int) {
        guard item != nil, index >= 0, index < (item?.paragraphs.count ?? 0) else { return }
        player?.stop()
        withSession { self.beginParagraph(index) }
    }

    private func beginParagraph(_ index: Int) {
        guard let item, index >= 0, index < item.paragraphs.count else { return }
        player?.stop()
        paragraphIndex = index
        guard let url = Bundle.main.url(forResource: "nar_\(voice.rawValue)_\(item.id)_\(index)", withExtension: "m4a"),
              let next = try? AVAudioPlayer(contentsOf: url) else {
            // Audio for this paragraph is missing from the bundle: stop cleanly rather than skip silently.
            player = nil
            isPlaying = false
            isPaused = true
            updateNowPlaying()
            return
        }
        next.delegate = self
        next.enableRate = true
        next.rate = Float(speed)
        next.volume = currentVolume()
        next.prepareToPlay()
        next.play()
        player = next
        isPlaying = true
        isPaused = false
        hasFinished = false
        updatePosition()
        startTickerIfNeeded()
        updateNowPlaying()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard finished === self.player, let item = self.item else { return }
            if self.paragraphIndex + 1 < item.paragraphs.count {
                self.startParagraph(self.paragraphIndex + 1)
            } else {
                self.isPlaying = false
                self.isPaused = false
                self.hasFinished = true
                self.progress = 1
                self.stopTicker()
                self.cancelSleepTimer()
                self.updateNowPlaying()
            }
        }
    }

    private func updatePosition() {
        let before = durations.prefix(paragraphIndex).reduce(0, +)
        let within = (player?.currentTime ?? 0)
        progress = min(1, (before + within) / totalDuration)
    }

    private func startTickerIfNeeded() {
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        if let end = timerEnd {
            let remaining = end.timeIntervalSinceNow
            if remaining <= 0 { endBySleepTimer(); return }
            timerRemaining = remaining
            if isPlaying { player?.volume = currentVolume() }
        }
        if isPlaying { updatePosition() }
        if item == nil || (!isPlaying && timerEnd == nil) { stopTicker() }
    }

    // MARK: Audio session, remote controls, interruptions

    @ObservationIgnored private var sessionActive = false

    private func registerObserversIfNeeded() {
        guard !observersRegistered else { return }
        observersRegistered = true
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                               queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let opts = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated {
                guard let self, let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                if type == .began {
                    self.sessionActive = false
                    self.pause()
                } else if let opts, AVAudioSession.InterruptionOptions(rawValue: opts).contains(.shouldResume) {
                    self.resume()
                }
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                               queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                if let raw, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable { self?.pause() }
            }
        }
    }

    private enum RemoteAction { case play, pause, toggle, next, previous }

    private func registerRemoteIfNeeded() {
        guard !remoteRegistered else { return }
        remoteRegistered = true
        Self.registerRemote { action in
            Task { @MainActor in RelaxNarrator.shared.handleRemote(action) }
        }
    }

    nonisolated private static func registerRemote(_ send: @escaping @Sendable (RemoteAction) -> Void) {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { _ in send(.play); return .success }
        c.pauseCommand.addTarget { _ in send(.pause); return .success }
        c.togglePlayPauseCommand.addTarget { _ in send(.toggle); return .success }
        c.nextTrackCommand.addTarget { _ in send(.next); return .success }
        c.previousTrackCommand.addTarget { _ in send(.previous); return .success }
    }

    private func handleRemote(_ a: RemoteAction) {
        switch a {
        case .play: if isPlaying == false { togglePlayPause() }
        case .pause: pause()
        case .toggle: togglePlayPause()
        case .next: skip(by: 1)
        case .previous: skip(by: -1)
        }
    }

    private func updateNowPlaying() {
        guard let item else { return }
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: "Drowse · \(voice.name)",
            MPMediaItemPropertyAlbumTitle: item.kind.rawValue,
            MPMediaItemPropertyPlaybackDuration: totalDuration / speed,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: totalDuration * progress / speed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? speed : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
