import Foundation
import SwiftUI

// MARK: - Per-minute data captured overnight

/// One minute of overnight audio statistics. Only numbers are stored here; raw audio is never kept
/// except for the optional short snore clips.
nonisolated struct SleepMinute: Codable, Hashable, Sendable {
    /// Mean loudness, 0...1 (maps -80...-20 dBFS).
    var level: Float = 0
    /// Loudest buffer in the minute, 0...1.
    var peak: Float = 0
    /// Movement / noise events detected by the RMS detector (rustling, turning over…).
    var movement: Int = 0
    /// Fraction (0...1) of classifier windows in this minute labelled "snoring".
    var snore: Float = 0
    /// Coughs and sneezes heard in this minute.
    var disturbances: Int = 0
    /// Fraction (0...1) of classifier windows containing speech.
    var speech: Float = 0
    /// False when the microphone was not capturing during this minute (e.g. interruption).
    var covered: Bool = true
    /// Share (0...1) of accelerometer samples in this minute with noticeable change. Nil for nights recorded
    /// without it, or when the phone was not on the bed.
    var motion: Float?
    /// Sound events (noise floor + 6 dB and up) that ended in this minute, and how many of them were loud
    /// (+15 dB and up). Recorded for review and tuning; the sleep estimate does not use them directly.
    var soundEvents: Int?
    var loudEvents: Int?
    /// Sound events from the first 3 minutes of recording that reached movement strength but cannot be attributed to
    /// the sleeper (phone placement, setup). Kept for review; counted only as weak evidence, never as movement.
    var uncertainEvents: Int?
    /// True on the minute in which a sustained rise of the room's background level (cooler, fan, AC) was confirmed.
    var roomChanged: Bool?
    /// Seconds of usable audio captured in this minute (digital silence and gaps excluded). Nil for older nights.
    var audioSeconds: Float?
    /// Share (0...1) of audio buffers in this minute that reached full scale (clipping). Nil for older nights.
    var clippedFraction: Float?
    /// Breathing rhythm found in this minute by `BreathingDetector` (status raw value; rate and peak strength only when
    /// detected). Nil for older nights. A rhythm is a measurement, not a sleep stage.
    var breathingStatus: String?
    var breathingRate: Float?
    var breathingPeriodicity: Float?
    /// Accelerometer samples taken in this minute (about 600 at 10 Hz). Nil when the accelerometer was not running.
    var motionSamples: Int?
    /// Individual breaths found by `BreathEventDetector` (independent of regularity): status raw value, breath count,
    /// mean interval (s), interval coefficient of variation, share of 10 s windows with a breath, peak contrast.
    /// Intervals and their variation exist only when breaths were reliably detected. Nil for older nights.
    var breathEventStatus: String?
    var breathCount: Int?
    var breathIntervalMean: Float?
    var breathIntervalCV: Float?
    var breathCoverage: Float?
    var breathContrast: Float?
    /// Breathing found in the phone's accelerometer by `MotionBreathingDetector` (independent of fan and room noise):
    /// status raw value, rate (/min), mean breath interval (s), interval variation, share of 10 s windows with a breath,
    /// spectral prominence and sharpness, and the band-passed motion RMS (g). Rate/interval/variation exist only when
    /// detected. Nil for nights recorded before this existed or when the accelerometer was not running.
    var motionBreathStatus: String?
    var motionBreathRate: Float?
    var motionBreathIntervalMean: Float?
    var motionBreathCV: Float?
    var motionBreathCoverage: Float?
    var motionBreathProminence: Float?
    var motionBreathSharpness: Float?
    var motionBreathRMS: Float?

    var isSnoring: Bool { covered && snore >= SleepAnalyzer.snoreMinuteThreshold }
}

nonisolated struct SleepClip: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    /// Wall-clock time the clip starts.
    var date: Date
    var duration: TimeInterval
    /// File name inside the night's clip folder.
    var file: String
    /// Best snoring confidence seen while recording the clip (0...1).
    var confidence: Float
}

// MARK: - Analysis result

nonisolated enum SleepPhase: String, Codable, CaseIterable, Sendable {
    /// `awake`, `light`, `deep`, `rem` are stages (legacy rule estimates or provider predictions, see
    /// `SleepNight.stageSource`). `unavailable` is time with audio but no stage prediction. `unknown` is time with
    /// no usable audio (missing, interrupted or digital-silence input). Neither is a sleep stage or counts as asleep.
    case awake, light, deep, rem, unavailable, unknown

    var label: String {
        switch self {
        case .awake: "Awake"
        case .light: "Light"
        case .deep: "Deep"
        case .rem: "REM"
        case .unavailable: "Stage unavailable"
        case .unknown: "No data"
        }
    }

    /// Chart row (higher = closer to awake). Rows below 0 are not drawn.
    var row: Double {
        switch self {
        case .awake: 3
        case .rem: 2
        case .light: 1
        case .deep: 0
        case .unavailable: -1
        case .unknown: -2
        }
    }

    var isStage: Bool { self != .unavailable && self != .unknown }
}

nonisolated struct SleepPhaseSegment: Codable, Hashable, Sendable {
    var phase: SleepPhase
    /// Minutes since the start of the night; `endMinute` is exclusive.
    var startMinute: Int
    var endMinute: Int
    var minutes: Int { endMinute - startMinute }
}

nonisolated struct SleepScoreParts: Codable, Hashable, Sendable {
    var duration: Double   // of 50
    var efficiency: Double // of 25
    var snoring: Double    // of 15
    var latency: Double    // of 10
}

nonisolated struct SleepSummary: Codable, Hashable, Sendable {
    /// False when the night was tracked without a microphone: no phases, efficiency or snoring data exist.
    var hasAudio: Bool
    var inBedMinutes: Int
    var asleepMinutes: Int
    var awakeMinutes: Int
    var lightMinutes: Int
    var deepMinutes: Int
    /// Minutes from getting into bed to estimated sleep onset.
    var latencyMinutes: Int
    /// asleep / in bed, 0...1.
    var efficiency: Double
    var snoreMinutes: Int
    /// snoreMinutes / asleepMinutes, 0...1.
    var snoreFraction: Double
    var movementEvents: Int
    var coughs: Int
    var speechMinutes: Int
    var awakenings: Int
    var phases: [SleepPhaseSegment]
    /// 0...100, nil when there was no audio to base it on.
    var score: Int?
    var scoreParts: SleepScoreParts?
}

nonisolated struct SleepNight: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var start: Date
    var end: Date
    var bins: [SleepMinute]
    var clips: [SleepClip]
    var summary: SleepSummary
    /// Staging state for nights recorded with inference providers. Nil for nights recorded before that: those carry
    /// the legacy rule-based estimate in `summary` (see `stageSource`).
    var staging: SleepStagingRecord?
    var savedToHealth: Bool = false
    /// Set when tracking ended without the user stopping it (the app was terminated). Nil for normally stopped nights.
    var recordingStop: SleepRecordingStop?

    var duration: TimeInterval { end.timeIntervalSince(start) }

    func date(atMinute minute: Int) -> Date { start.addingTimeInterval(Double(minute) * 60) }

    /// The calendar day the user woke up on; used to label the night in history.
    var wakeDay: Date { Calendar.current.startOfDay(for: end) }
}

/// Tracking that ended because the app stopped running, not because the user stopped it. The minutes from
/// `lastRecorded` to `gapEnd` are stored as uncovered (No data); nothing is inferred about them.
nonisolated struct SleepRecordingStop: Codable, Hashable, Sendable {
    /// Last checkpoint written while recording: the end of the recorded data.
    var lastRecorded: Date
    /// When Drowse was next launched and found the unfinished night: the latest the session can have lasted.
    var noticedAt: Date
    /// End of the stored "not recorded" interval (`noticedAt`, capped at `maxGap` after `lastRecorded`).
    var gapEnd: Date
    /// Last diagnostics event before the stop (e.g. "heartbeat", "interruption-began"), if a diagnostics log existed.
    var lastEvent: String?
    /// Last known state from the diagnostics log: memory MB, thermal state, app state, audio engine, battery.
    var lastState: [String: String]?

    static let maxGap: TimeInterval = 12 * 3600

    static func make(checkpoint cp: SleepCheckpoint, noticedAt: Date, lastStatus: [[String: Any]]) -> SleepRecordingStop {
        let gapEnd = max(cp.lastUpdate, min(noticedAt, cp.lastUpdate.addingTimeInterval(maxGap)))
        // events written by the relaunch itself are not part of the session's last state
        let before = lastStatus.filter { ($0["event"] as? String).map { !$0.hasPrefix("relaunch") && !$0.hasPrefix("recovery") } ?? false }
        let last = before.last
        let beat = before.last { $0["event"] as? String == "heartbeat" }
        var state: [String: String]?
        if let beat {
            state = [:]
            for key in ["t", "memoryMB", "thermal", "appState", "engineRunning", "battery", "charging", "backlogMax", "droppedBuffers", "protectedData"] {
                if let v = beat[key] { state?[key] = "\(v)" }
            }
        }
        return SleepRecordingStop(lastRecorded: cp.lastUpdate, noticedAt: noticedAt, gapEnd: gapEnd,
                                  lastEvent: last?["event"] as? String, lastState: state)
    }
}

extension SleepNight {
    /// Start to end of the stored night. For a night that stopped early this runs until Drowse was reopened
    /// (capped), so it is an upper bound, not time in bed.
    var sessionMinutes: Int { Int((duration / 60).rounded()) }

    /// Minutes in which audio was actually captured (covered minutes). Nights without audio record only times.
    var recordedMinutes: Int {
        summary.hasAudio ? bins.filter(\.covered).count : sessionMinutes
    }

    /// Minutes the stage rules assigned to Light, Deep or REM; nil when stages cannot be estimated for this night.
    /// Only recorded minutes can count; missing time is never sleep.
    var estimatedSleepMinutes: Int? {
        guard case .unavailable = stageSource, hasBreathMeasurements else { return nil }
        let o = SleepStageRuleEngine.analyze(bins: bins, start: start)
        return o.filter { $0.stage == .light || $0.stage == .deep || $0.stage == .rem }.count
    }
}

/// Written every 30 s while tracking so an interrupted night can be recovered after a crash or relaunch.
nonisolated struct SleepCheckpoint: Codable, Sendable {
    var id: UUID
    var start: Date
    var lastUpdate: Date
    var hasAudio: Bool
    var bins: [SleepMinute]
    var clips: [SleepClip]
    /// Set by the first launch that finds this checkpoint unfinished, so "Decide Later" does not stretch the gap.
    var noticedAt: Date?
}

// MARK: - Presentation helpers

extension SleepPhase {
    var color: Color {
        switch self {
        case .awake: Palette.accentWarm
        case .light: Palette.accent.opacity(0.55)
        case .deep: Palette.accent
        case .rem: Palette.accentWarm.opacity(0.55)
        case .unavailable, .unknown: Palette.textFaint
        }
    }
}

extension SleepSummary {
    /// Minutes with no usable audio (derived from the stored phases; nights saved before this existed read 0).
    var unknownMinutes: Int { minutes(in: .unknown) }
    /// Minutes with audio but no stage prediction.
    var unavailableMinutes: Int { minutes(in: .unavailable) }
    var remMinutes: Int { minutes(in: .rem) }

    private func minutes(in phase: SleepPhase) -> Int { phases.filter { $0.phase == phase }.reduce(0) { $0 + $1.minutes } }
}

extension SleepNight {
    /// Where this night's stages come from. Sources are never mixed.
    var stageSource: SleepStageSource {
        guard summary.hasAudio else { return .notApplicable }
        guard let staging else { return .legacyRules }
        if let provider = staging.provider, staging.hasPredictions { return .provider(provider) }
        return .unavailable(staging.unavailableReason ?? .noProviderConfigured)
    }

    /// True when the summary's stage figures (asleep time, efficiency, awakenings, stage minutes, score) exist.
    var hasStageData: Bool {
        switch stageSource {
        case .legacyRules, .provider: true
        case .unavailable, .notApplicable: false
        }
    }

    /// True when the night has per-minute breath measurements, so `SleepStageRuleEngine` can estimate stages.
    /// Nights recorded before breath measurement existed (or without audio) have none.
    var hasBreathMeasurements: Bool {
        summary.hasAudio && bins.contains { $0.breathEventStatus != nil }
    }
}

extension SleepNight {
    /// "7h 5m asleep" when stages exist, otherwise the time in bed. Never a sleep time from an unavailable stage.
    var durationSummary: String {
        hasStageData
            ? "\(SleepFormat.duration(minutes: summary.asleepMinutes)) asleep"
            : "\(SleepFormat.duration(minutes: summary.inBedMinutes)) in bed"
    }
}

enum SleepFormat {
    static func duration(minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    static func hoursMinutes(_ seconds: TimeInterval) -> String { duration(minutes: Int(seconds / 60)) }

    static func clock(_ minutesSinceMidnight: Int) -> Date {
        Calendar.current.date(bySettingHour: minutesSinceMidnight / 60, minute: minutesSinceMidnight % 60, second: 0, of: Date()) ?? Date()
    }

    static func scoreLabel(_ score: Int) -> String {
        switch score {
        case 85...: "Excellent"
        case 70..<85: "Good"
        case 50..<70: "Fair"
        default: "Poor"
        }
    }

    static func percent(_ fraction: Double) -> String { "\(Int((fraction * 100).rounded()))%" }
}
