import AVFoundation
import Observation
import UIKit

enum SleepFinishResult {
    case saved(UUID)
    /// Shorter than 20 minutes, or the user discarded it.
    case discarded
}

enum SleepMicPermission {
    case granted, denied, undetermined

    static var current: SleepMicPermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .granted
        case .denied: .denied
        default: .undetermined
        }
    }

    static func request() async -> Bool { await AVAudioApplication.requestRecordPermission() }
}

/// Lifecycle of one overnight tracking run: start (bedtime) → live capture → stop (wake time) → analysis & save.
/// A checkpoint is written every 30 s so a crash or force-quit can be recovered on the next launch.
@Observable
final class SleepSession {
    static let shared = SleepSession()

    enum Mode { case audio, timeOnly }

    private typealias StagingOutcome = SleepStagingRun.Start

    private(set) var isRunning = false
    private(set) var mode: Mode = .audio
    private(set) var startDate = Date()
    private(set) var elapsed: TimeInterval = 0
    /// Live loudness 0...1 for the sleep-mode meter.
    private(set) var liveLevel: Float = 0
    private(set) var isSnoringNow = false
    private(set) var snoreClipCount = 0
    /// Human-readable state shown in the UI when something is degraded (no mic, interruption, no classifier).
    private(set) var notice: String?
    /// An unfinished night found at launch; the UI must resolve it with `resolveRecovery`.
    private(set) var pendingRecovery: SleepCheckpoint?

    var minimumDuration: TimeInterval {
        #if DEBUG
        // `-debugMinimumMinutes N` lets short verification sessions be saved. Debug builds only.
        let override = UserDefaults.standard.double(forKey: "debugMinimumMinutes")
        if override > 0 { return override * 60 }
        #endif
        return Double(SleepAnalyzer.minimumMinutes) * 60
    }
    var isTooShortToSave: Bool { elapsed < minimumDuration }

    @ObservationIgnored private let store = SleepStore.shared
    @ObservationIgnored private var pipeline: SleepAudioPipeline?
    @ObservationIgnored private var motion: SleepMotionRecorder?
    @ObservationIgnored private var nightID = UUID()
    @ObservationIgnored private let stagingProvider: SleepStagingProvider = SleepStagingProviders.current
    @ObservationIgnored private var stagingStart: Task<Void, Never>?
    @ObservationIgnored private var stagingOutcome: StagingOutcome?
    @ObservationIgnored private var bins: [SleepMinute] = []
    @ObservationIgnored private var clips: [SleepClip] = []
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var tickCount = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var lastRestartAttempt = Date.distantPast
    @ObservationIgnored private var diagnostics: SleepDiagnostics?
    @ObservationIgnored private var backlogMax = 0
    @ObservationIgnored private var droppedBuffers = 0
    #if DEBUG
    @ObservationIgnored private var accelCSV: AccelRecorder?
    #endif

    private init() {
        pendingRecovery = store.loadCheckpoint()
        if var cp = pendingRecovery, cp.noticedAt == nil {
            let now = Date()
            cp.noticedAt = now
            store.writeCheckpoint(cp)
            pendingRecovery = cp
            SleepDiagnostics(sessionID: cp.id).log("relaunch-found-unfinished-session", [
                "lastCheckpoint": cp.lastUpdate.timeIntervalSince1970, "minutesSinceCheckpoint": (now.timeIntervalSince(cp.lastUpdate) / 60).rounded(),
            ].merging(SleepDiagnostics.build()) { a, _ in a })
        }
    }

    // MARK: Start

    /// Starts tracking. With `withAudio` the microphone pipeline is started; if that is impossible (no input device,
    /// session error) the night is still tracked as bedtime/wake time only and `notice` explains why.
    func start(withAudio: Bool) {
        guard !isRunning else { return }
        // An unfinished night the user has not resolved yet is saved (with its missing interval), never overwritten.
        if pendingRecovery != nil { resolveRecovery(save: true) }
        store.clearCheckpoint()

        nightID = UUID()
        diagnostics = SleepDiagnostics(sessionID: nightID)
        backlogMax = 0
        droppedBuffers = 0
        UIDevice.current.isBatteryMonitoringEnabled = true
        startDate = Date()
        elapsed = 0
        bins = []
        clips = []
        snoreClipCount = 0
        liveLevel = 0
        isSnoringNow = false
        notice = nil
        mode = .timeOnly
        stagingStart = nil
        stagingOutcome = nil

        if withAudio {
            let pipe = SleepAudioPipeline(startDate: startDate, saveClips: SleepSettings.shared.saveSnoreClips,
                                          clipsDirectory: SleepStore.clipsDirectory(for: nightID))
            do {
                try pipe.start()
                pipeline = pipe
                #if DEBUG
                if EvaluationRecorder.isEnabled { pipe.enableEvaluationRecording(nightID: nightID) }
                #endif
                mode = .audio
                beginStaging(sessionID: nightID, at: startDate, pipeline: pipe)
                let recorder = SleepMotionRecorder(start: startDate)
                #if DEBUG
                if EvaluationRecorder.isEnabled {
                    let csv = AccelRecorder(nightID: nightID)
                    accelCSV = csv
                    recorder.rawSample = { csv.add(time: $0, x: $1, y: $2, z: $3) }
                }
                #endif
                recorder.begin()
                motion = recorder
            } catch SleepAudioPipeline.PipelineError.noInput {
                notice = "No microphone input is available, so only your bedtime and wake time are tracked."
            } catch {
                notice = "The microphone could not be started (\(error.localizedDescription)). Only bedtime and wake time are tracked."
            }
        } else {
            notice = "Microphone access is off, so only your bedtime and wake time are tracked."
        }

        isRunning = true
        UIApplication.shared.isIdleTimerDisabled = true
        installObservers()
        diagnostics?.log("session-start", SleepDiagnostics.build().merging(status()) { a, _ in a }.merging([
            "mode": mode == .audio ? "audio" : "timeOnly", "notice": notice ?? "",
            "sampleRate": AVAudioSession.sharedInstance().sampleRate,
        ]) { a, _ in a })
        checkpoint()
        tickCount = 0
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
    }

    // MARK: Tick

    private func tick() {
        guard isRunning else { return }
        elapsed = Date().timeIntervalSince(startDate)
        tickCount += 1

        if mode == .audio, let pipeline {
            let d = pipeline.drain()
            bins.append(contentsOf: d.bins)
            attachMotion()
            absorb(d.clips)
            liveLevel = d.level
            isSnoringNow = d.snoring
            backlogMax = max(backlogMax, d.backlogMax)
            droppedBuffers += d.droppedBuffers
            if !pipeline.isRunning {
                restartAudio(pipeline, force: false, why: "engine-not-running")
            } else if !d.classifierActive {
                notice = "Sound classification is unavailable, so snoring can't be detected. Movement and noise are still tracked." + (d.classifierError.map { " (\($0))" } ?? "")
            } else if notice != nil {
                notice = nil
            }
        }
        if tickCount % 30 == 0 { checkpoint() }
        if tickCount % 60 == 0 { heartbeat() }
    }

    /// Device and app state for diagnostics. Main actor (reads UIApplication).
    private func status() -> [String: Any] {
        var s: [String: Any] = [
            "thermal": SleepDiagnostics.thermal(),
            "lowPower": ProcessInfo.processInfo.isLowPowerModeEnabled,
            "appState": { switch UIApplication.shared.applicationState {
                case .active: "active"; case .inactive: "inactive"; case .background: "background"; @unknown default: "unknown" } }(),
            "protectedData": UIApplication.shared.isProtectedDataAvailable,
            "battery": Double(UIDevice.current.batteryLevel),
            "charging": UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full,
            "otherAudio": AVAudioSession.sharedInstance().isOtherAudioPlaying,
        ]
        if let mb = SleepDiagnostics.footprintMB() { s["memoryMB"] = mb }
        if let input = AVAudioSession.sharedInstance().currentRoute.inputs.first { s["input"] = input.portType.rawValue }
        return s
    }

    /// Once a minute: the last known state before any termination.
    private func heartbeat() {
        var s = status()
        s["elapsedMin"] = (elapsed / 60 * 10).rounded() / 10
        s["bins"] = bins.count
        s["engineRunning"] = pipeline?.isRunning ?? false
        s["backlogMax"] = backlogMax
        s["droppedBuffers"] = droppedBuffers
        s["lastBinAudioSeconds"] = Double(bins.last?.audioSeconds ?? -1)
        diagnostics?.log("heartbeat", s)
        backlogMax = 0
        droppedBuffers = 0
    }

    private func absorb(_ newClips: [SleepClip]) {
        clips.append(contentsOf: newClips)
        snoreClipCount = clips.count
    }

    /// Adds the accelerometer summary to every finished minute that does not have one yet.
    private func attachMotion() {
        guard let motion else { return }
        for i in bins.indices where bins[i].motion == nil {
            bins[i].motion = motion.fraction(minute: i)
            bins[i].motionSamples = motion.samples(minute: i)
            if let r = motion.breath(minute: i) {
                bins[i].motionBreathStatus = r.status.rawValue
                bins[i].motionBreathRate = r.rateBPM.map(Float.init)
                bins[i].motionBreathIntervalMean = r.meanInterval.map(Float.init)
                bins[i].motionBreathCV = r.intervalCV.map(Float.init)
                bins[i].motionBreathCoverage = Float(r.coverage)
                bins[i].motionBreathProminence = Float(r.prominence)
                bins[i].motionBreathSharpness = Float(r.sharpness)
                bins[i].motionBreathRMS = Float(r.rms)
            }
        }
    }

    private func checkpoint() {
        let t0 = Date()
        let result = store.writeCheckpoint(SleepCheckpoint(id: nightID, start: startDate, lastUpdate: Date(), hasAudio: mode == .audio, bins: bins, clips: clips))
        if case .failure(let error) = result {
            diagnostics?.log("checkpoint-failed", ["error": error.localizedDescription, "protectedData": UIApplication.shared.isProtectedDataAvailable])
        } else if case .success(let bytes) = result, tickCount % 600 == 0 {
            diagnostics?.log("checkpoint", ["bytes": bytes, "ms": (Date().timeIntervalSince(t0) * 1000).rounded()])
        }
    }

    // MARK: Interruptions

    private func installObservers() {
        removeObservers()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let reason = note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated {
                guard let self, let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                self.diagnostics?.log(type == .began ? "interruption-began" : "interruption-ended",
                                      self.status().merging(["reason": Int(reason ?? 999), "options": Int(options ?? 0)]) { a, _ in a })
                if type == .began {
                    self.notice = "Recording paused by another app or call; it resumes automatically."
                    if self.stagingOutcome == .running { self.stagingProvider.recordingInterrupted(at: Date()) }
                } else if let pipeline = self.pipeline {
                    self.restartAudio(pipeline, force: true, why: "interruption-ended")
                    if self.stagingOutcome == .running { self.stagingProvider.recordingResumed(at: Date()) }
                }
            }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let pipeline = self.pipeline else { return }
                self.restartAudio(pipeline, force: true, why: "engine-configuration-change")
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated { self?.diagnostics?.log("route-change", ["reason": Int(reason ?? 999)].merging(self?.status() ?? [:]) { a, _ in a }) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereLostNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.diagnostics?.log("media-services-lost", self?.status() ?? [:])
                self?.notice = "The phone's audio system restarted; recording resumes automatically."
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            // Every audio object is invalid after a reset: rebuild the engine, not just the tap.
            MainActor.assumeIsolated {
                guard let self, let pipeline = self.pipeline else { return }
                self.diagnostics?.log("media-services-reset", self.status())
                self.restartAudio(pipeline, force: true, why: "media-services-reset", newEngine: true)
            }
        })
        let lifecycle: [(Notification.Name, String)] = [
            (UIApplication.didEnterBackgroundNotification, "app-background"),
            (UIApplication.willEnterForegroundNotification, "app-foreground"),
            (UIApplication.willTerminateNotification, "app-will-terminate"),
            (UIApplication.didReceiveMemoryWarningNotification, "memory-warning"),
            (UIApplication.protectedDataWillBecomeUnavailableNotification, "protected-data-unavailable"),
            (UIApplication.protectedDataDidBecomeAvailableNotification, "protected-data-available"),
            (ProcessInfo.thermalStateDidChangeNotification, "thermal-change"),
            (Notification.Name.NSProcessInfoPowerStateDidChange, "low-power-change"),
        ]
        for (name, event) in lifecycle {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    var s = self.status()
                    s["elapsedMin"] = (self.elapsed / 60 * 10).rounded() / 10
                    s["engineRunning"] = self.pipeline?.isRunning ?? false
                    self.diagnostics?.log(event, s)
                    // the process may not get another chance to save
                    if event == "app-will-terminate" || event == "memory-warning" || event == "app-background" { self.checkpoint() }
                }
            })
        }
    }

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    private func restartAudio(_ pipeline: SleepAudioPipeline, force: Bool, why: String, newEngine: Bool = false) {
        guard force || Date().timeIntervalSince(lastRestartAttempt) > 10 else { return }
        lastRestartAttempt = Date()
        do {
            try pipeline.restart(newEngine: newEngine)
            notice = nil
            diagnostics?.log("audio-restart", ["why": why, "ok": true, "newEngine": newEngine])
        } catch {
            notice = "Recording is paused (\(error.localizedDescription)). Trying again…"
            diagnostics?.log("audio-restart", ["why": why, "ok": false, "error": "\(error)", "newEngine": newEngine])
        }
    }

    // MARK: Finish

    /// Stops tracking. Sessions shorter than 20 minutes are discarded (the UI asks first via `isTooShortToSave`).
    @discardableResult
    func finish(discard: Bool = false) -> SleepFinishResult {
        guard isRunning else { return .discarded }
        ticker?.cancel()
        ticker = nil
        removeObservers()

        if let pipeline {
            pipeline.setStagingSink(nil)
            let d = pipeline.stop()
            bins.append(contentsOf: d.bins)
            absorb(d.clips)
        }
        attachMotion()
        motion?.end()
        #if DEBUG
        accelCSV?.finish(); accelCSV = nil
        #endif
        motion = nil
        pipeline = nil
        let end = Date()
        elapsed = end.timeIntervalSince(startDate)
        isRunning = false
        liveLevel = 0
        isSnoringNow = false
        notice = nil
        UIApplication.shared.isIdleTimerDisabled = false
        SleepScreen.restore()
        store.clearCheckpoint()
        diagnostics?.log("session-finish", ["elapsedMin": (elapsed / 60).rounded(), "bins": bins.count, "discard": discard])
        diagnostics?.flush()
        diagnostics = nil

        let stagingRan = stagingStart != nil
        stagingStart = nil
        if discard || elapsed < minimumDuration {
            try? FileManager.default.removeItem(at: SleepStore.clipsDirectory(for: nightID))
            if stagingRan { let p = stagingProvider, id = nightID; Task { await p.abandon(sessionID: id) } }
            return .discarded
        }
        var initial: SleepStagingRecord?
        if mode == .audio {
            switch stagingOutcome {
            case .running: initial = .unavailable(.pending, provider: stagingProvider.identity)
            case .unavailable(let reason): initial = .unavailable(reason)
            case nil: initial = .unavailable(.noProviderConfigured)
            }
        }
        let night = SleepAnalyzer.makeNight(id: nightID, start: startDate, end: end, bins: bins, clips: clips,
                                            hasAudio: mode == .audio, staging: initial)
        commit(night)
        if mode == .audio, stagingOutcome == .running { completeStaging(nightID: night.id, sessionID: nightID, end: end) }
        return .saved(night.id)
    }

    // MARK: Recovery

    /// Resolves a night left behind by a termination (crash, force-quit, or iOS ending the app). The recorded part is
    /// kept exactly as checkpointed; the time from the last checkpoint until this launch noticed the night is stored as
    /// an explicit "not recorded" interval (uncovered minutes = No data), never as sleep.
    @discardableResult
    func resolveRecovery(save: Bool) -> SleepFinishResult {
        guard let cp = pendingRecovery else { return .discarded }
        pendingRecovery = nil
        store.clearCheckpoint()
        let log = SleepDiagnostics(sessionID: cp.id)
        let minutes = cp.lastUpdate.timeIntervalSince(cp.start) / 60
        guard save, minutes >= Double(SleepAnalyzer.minimumMinutes) else {
            log.log("recovery-discarded", ["recordedMin": minutes.rounded()])
            try? FileManager.default.removeItem(at: SleepStore.clipsDirectory(for: cp.id))
            return .discarded
        }
        let stop = SleepRecordingStop.make(checkpoint: cp, noticedAt: cp.noticedAt ?? Date(),
                                           lastStatus: SleepDiagnostics.tail(sessionID: cp.id, count: 40))
        let recovered: SleepStagingRecord? = stagingProvider is NoStagingProvider
            ? nil : .unavailable(.providerSessionLost, provider: stagingProvider.identity)
        #if DEBUG
        // The evaluation recording's finished segments are already on disk; note where and why they end.
        let evalDir = EvaluationRecorder.directory(for: cp.id)
        if FileManager.default.fileExists(atPath: evalDir.path) {
            let note: [String: String] = ["lastCheckpoint": cp.lastUpdate.ISO8601Format(), "noticedAt": stop.noticedAt.ISO8601Format(),
                                          "note": "Session ended by termination; the open segment after the last finished one may be unreadable."]
            try? JSONSerialization.data(withJSONObject: note, options: [.prettyPrinted, .sortedKeys]).write(to: evalDir.appendingPathComponent("recovery.json"))
        }
        #endif
        var night = SleepAnalyzer.makeNight(id: cp.id, start: cp.start, end: stop.gapEnd, bins: cp.bins, clips: cp.clips,
                                            hasAudio: cp.hasAudio, staging: recovered)
        night.recordingStop = stop
        log.log("recovery-saved", ["recordedMin": minutes.rounded(), "gapMin": (stop.gapEnd.timeIntervalSince(stop.lastRecorded) / 60).rounded()])
        log.flush()
        commit(night)
        return .saved(night.id)
    }

    private func commit(_ night: SleepNight) {
        // Drop clip records whose file never made it to disk.
        var night = night
        let kept = night.clips.filter { FileManager.default.fileExists(atPath: store.clipURL(night: night, clip: $0).path) }
        night.clips = kept
        store.add(night)
        #if DEBUG
        SleepAnalyzer.logStaging(night)
        #endif
        saveToHealthIfEnabled(night.id)
    }

    private func saveToHealthIfEnabled(_ id: UUID) {
        guard SleepSettings.shared.saveToHealth else { return }
        Task {
            guard let night = SleepStore.shared.night(id) else { return }
            if await SleepHealth.save(night) { SleepStore.shared.markSavedToHealth(id) }
        }
    }

    // MARK: Staging provider

    /// Starts the provider session for audio nights. Until it reports in, the night has no staging.
    private func beginStaging(sessionID: UUID, at start: Date, pipeline: SleepAudioPipeline) {
        let provider = stagingProvider
        stagingOutcome = nil
        stagingStart = Task { @MainActor [weak self] in
            let outcome = await SleepStagingRun.start(provider, sessionID: sessionID, at: start)
            if outcome == .running {
                pipeline.setStagingSink { samples, rate, at in provider.ingest(samples: samples, sampleRate: rate, startingAt: at) }
            }
            self?.stagingOutcome = outcome
        }
    }

    /// Collects the provider's predictions after a night was saved and attaches them. Server-side providers may take
    /// minutes; the saved night shows "calculating" until then.
    private func completeStaging(nightID: UUID, sessionID: UUID, end: Date) {
        let provider = stagingProvider
        Task { @MainActor in
            let record = await SleepStagingRun.collect(provider, sessionID: sessionID, end: end)
            SleepStore.shared.updateStaging(nightID, record)
            // Health only gets stages once they exist: replace the earlier in-bed-only entry.
            if SleepSettings.shared.saveToHealth, record.hasPredictions {
                await SleepHealth.delete(nightID: nightID)
                if let night = SleepStore.shared.night(nightID), await SleepHealth.save(night) {
                    SleepStore.shared.markSavedToHealth(nightID)
                }
            }
        }
    }
}

// MARK: - Screen dimming

/// Dims the display for the sleep-mode clock screen and restores the user's brightness afterwards.
@MainActor
enum SleepScreen {
    private static var original: CGFloat?

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }

    static func dim() { set(0.03) }
    static func raise() { set(0.35) }

    private static func set(_ value: CGFloat) {
        guard let screen else { return }
        if original == nil { original = screen.brightness }
        screen.brightness = value
    }

    static func restore() {
        guard let original else { return }
        screen?.brightness = original
        Self.original = nil
    }
}
