import SwiftUI
import AVFoundation
import MediaPlayer
import Observation

/// A full-length meditation track bundled with the app.
struct RelaxMusicTrack: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let blurb: String
    let resource: String
    let symbol: String
    let hue: Double

    var url: URL? { Bundle.main.url(forResource: resource, withExtension: "m4a") }

    /// Exact length in minutes, read from the bundled file.
    var minutes: Int {
        guard let url, let file = try? AVAudioFile(forReading: url) else { return 0 }
        return max(1, Int((Double(file.length) / file.processingFormat.sampleRate / 60).rounded()))
    }

    var colors: [Color] {
        [Color(hue: hue, saturation: 0.5, brightness: 0.55),
         Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.28)]
    }
}

enum RelaxMusicLibrary {
    static let all: [RelaxMusicTrack] = [
        RelaxMusicTrack(id: "deeprelax", title: "Deep Relaxation", artist: "Kevin MacLeod",
                        blurb: "Slow, soft ambient pads that settle the mind", resource: "full_deeprelax",
                        symbol: "sparkles", hue: 0.62),
        RelaxMusicTrack(id: "ethereal", title: "Ethereal Relaxation", artist: "Kevin MacLeod",
                        blurb: "Floating, airy ambient soundscape", resource: "full_ethereal",
                        symbol: "cloud.fill", hue: 0.55),
        RelaxMusicTrack(id: "peace", title: "Peace of Mind", artist: "Kevin MacLeod",
                        blurb: "Long, gentle ambient music, softened and levelled for Drowse", resource: "full_peace",
                        symbol: "heart.fill", hue: 0.75),
        RelaxMusicTrack(id: "piano", title: "Relaxing Piano", artist: "Kevin MacLeod",
                        blurb: "Unhurried solo piano with plenty of space", resource: "full_piano",
                        symbol: "pianokeys.inverse", hue: 0.08),
    ]
}

/// Plays one full meditation track at a time: play/pause, seeking, optional repeat, a sleep timer with a smooth
/// fade, background playback and lock-screen controls. Starting a track stops any story narration, and vice versa,
/// so only one of them ever owns the lock-screen controls.
@Observable
final class RelaxMusicPlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = RelaxMusicPlayer()

    static let timerOptions: [Int] = [15, 30, 45, 60, 90]
    private static let fadeSeconds: TimeInterval = 60

    private(set) var track: RelaxMusicTrack?
    private(set) var isPlaying = false
    private(set) var hasFinished = false
    private(set) var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 1
    private(set) var timerRemaining: TimeInterval?
    private(set) var endedBySleepTimer = false
    var repeats = false {
        didSet { player?.numberOfLoops = repeats ? -1 : 0 }
    }

    var isActive: Bool { track != nil }

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var timerEnd: Date?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var sessionActive = false
    @ObservationIgnored private var remoteRegistered = false
    @ObservationIgnored private var observersRegistered = false

    private override init() { super.init() }

    // MARK: Transport

    func play(_ new: RelaxMusicTrack) {
        if track?.id == new.id {
            if hasFinished { seek(to: 0); resume() } else if !isPlaying { resume() }
            return
        }
        RelaxNarrator.shared.stop()
        player?.stop()
        guard let url = new.url, let next = try? AVAudioPlayer(contentsOf: url) else {
            track = nil
            return
        }
        next.delegate = self
        next.numberOfLoops = repeats ? -1 : 0
        next.prepareToPlay()
        player = next
        track = new
        duration = max(1, next.duration)
        position = 0
        hasFinished = false
        endedBySleepTimer = false
        registerObserversIfNeeded()
        registerRemoteIfNeeded()
        resume()
    }

    func togglePlayPause() {
        guard track != nil else { return }
        if hasFinished { seek(to: 0); resume() }
        else if isPlaying { pause() }
        else { resume() }
    }

    func pause() {
        guard isPlaying else { return }
        player?.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func resume() {
        guard let player, !isPlaying else { return }
        endedBySleepTimer = false
        withSession {
            player.volume = self.currentVolume()
            player.play()
            self.isPlaying = true
            self.hasFinished = false
            self.startTickerIfNeeded()
            self.updateNowPlaying()
        }
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        player.currentTime = min(max(0, time), max(0, duration - 0.5))
        position = player.currentTime
        updateNowPlaying()
    }

    func skip(by seconds: TimeInterval) { seek(to: position + seconds) }

    func stop() {
        player?.stop()
        player = nil
        track = nil
        isPlaying = false
        hasFinished = false
        position = 0
        stopTicker()
        cancelSleepTimer()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Sleep timer

    func setSleepTimer(minutes: Int?) {
        guard let minutes else { cancelSleepTimer(); return }
        timerEnd = Date().addingTimeInterval(Double(minutes) * 60)
        timerRemaining = Double(minutes) * 60
        startTickerIfNeeded()
    }

    private func cancelSleepTimer() {
        timerEnd = nil
        timerRemaining = nil
        player?.volume = 1
    }

    private func currentVolume() -> Float {
        guard let end = timerEnd else { return 1 }
        return Float(min(1, max(0, end.timeIntervalSinceNow / Self.fadeSeconds)))
    }

    // MARK: Internals

    /// Activates the audio session off the main thread the first time (and again after an interruption).
    private func withSession(_ body: @escaping @MainActor () -> Void) {
        if sessionActive { body(); return }
        DrowseAudioSession.activate { [weak self] in
            self?.sessionActive = true
            body()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard finished === self.player else { return }
            self.isPlaying = false
            self.hasFinished = true
            self.position = self.duration
            self.stopTicker()
            self.cancelSleepTimer()
            self.updateNowPlaying()
        }
    }

    private func startTickerIfNeeded() {
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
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
            if remaining <= 0 {
                cancelSleepTimer()
                player?.pause()
                isPlaying = false
                endedBySleepTimer = true
                updateNowPlaying()
                return
            }
            timerRemaining = remaining
            if isPlaying { player?.volume = currentVolume() }
        }
        if isPlaying, let player { position = player.currentTime }
        if track == nil || (!isPlaying && timerEnd == nil) { stopTicker() }
    }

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

    private enum RemoteAction { case play, pause, toggle, seek(TimeInterval) }

    private func registerRemoteIfNeeded() {
        guard !remoteRegistered else { return }
        remoteRegistered = true
        Self.registerRemote { action in
            Task { @MainActor in RelaxMusicPlayer.shared.handleRemote(action) }
        }
    }

    nonisolated private static func registerRemote(_ send: @escaping @Sendable (RemoteAction) -> Void) {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { _ in send(.play); return .success }
        c.pauseCommand.addTarget { _ in send(.pause); return .success }
        c.togglePlayPauseCommand.addTarget { _ in send(.toggle); return .success }
        c.changePlaybackPositionCommand.addTarget { event in
            if let e = event as? MPChangePlaybackPositionCommandEvent { send(.seek(e.positionTime)) }
            return .success
        }
    }

    private func handleRemote(_ a: RemoteAction) {
        guard track != nil else { return }
        switch a {
        case .play: if !isPlaying { togglePlayPause() }
        case .pause: pause()
        case .toggle: togglePlayPause()
        case .seek(let t): seek(to: t)
        }
    }

    private func updateNowPlaying() {
        guard let track else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: "Drowse · Meditation music",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
    }
}
