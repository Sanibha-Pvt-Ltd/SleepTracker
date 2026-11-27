import Foundation

// MARK: - Observations vs predictions
//
// Drowse keeps two kinds of data apart:
//
//  * Observations: what the microphone and accelerometer measured (`SleepMinute`: loudness, detected events,
//    coverage). A valid quiet recording is an observation. It is not evidence for any sleep stage.
//  * Predictions: sleep-stage output of an identified inference provider (`SleepStagePrediction`).
//
// A night's stage timeline distinguishes three situations (see `SleepStageTimeline.Kind`):
//
//  * no data         - nothing usable was recorded for that time,
//  * stage unavailable - audio exists, but no provider predicted a stage for it,
//  * a predicted stage - awake, light, deep or REM, tagged with the provider and model that produced it.
//
// Nothing in the app derives a stage from observations.

nonisolated enum SleepStage: String, Codable, CaseIterable, Sendable {
    case awake, light, deep, rem

    var phase: SleepPhase {
        switch self {
        case .awake: .awake
        case .light: .light
        case .deep: .deep
        case .rem: .rem
        }
    }
}

/// Per-stage probabilities exactly as a provider supplied them.
nonisolated struct StageProbabilities: Codable, Hashable, Sendable {
    var awake: Double
    var light: Double
    var deep: Double
    var rem: Double

    subscript(stage: SleepStage) -> Double {
        switch stage {
        case .awake: awake
        case .light: light
        case .deep: deep
        case .rem: rem
        }
    }

    /// Finite, each within 0...1, summing to 1 (±0.02 for rounding in the provider's output).
    var isValid: Bool {
        let all = [awake, light, deep, rem]
        return all.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 } && abs(all.reduce(0, +) - 1) <= 0.02
    }
}

/// What the provider (or Drowse) knows about the audio behind one prediction.
nonisolated struct StageInputQuality: Codable, Hashable, Sendable {
    /// Share (0...1) of the predicted interval for which usable audio reached the provider. Nil when not reported.
    /// A reported value of 0 means the prediction has no audio behind it and is treated as no data.
    var audioCoverage: Double?
    /// Provider-specific audio health text (for example "healthy", "flatline", "missingInput"). Nil when not reported.
    var providerStatus: String?

    static let notReported = StageInputQuality(audioCoverage: nil, providerStatus: nil)

    var hasAudio: Bool { (audioCoverage ?? 1) > 0 }
}

/// Which provider and model produced a prediction.
nonisolated struct StagingProviderIdentity: Codable, Hashable, Sendable {
    /// Stable machine identifier, e.g. "sleepcycle.sdk".
    var id: String
    var displayName: String
    /// Provider/model version string as the provider reports it. Never made up by Drowse.
    var modelVersion: String

    var label: String { "\(displayName) \(modelVersion)" }
}

/// One predicted stage for a time interval.
///
/// Epoch length is whatever the provider uses (30 s, 60 s, ...). Aggregation is by timestamp, never by count.
nonisolated struct SleepStagePrediction: Codable, Hashable, Sendable {
    var start: Date
    var end: Date
    var stage: SleepStage
    var providerID: String
    var modelVersion: String
    /// Only set when the provider supplied probabilities. Never filled in by Drowse.
    var probabilities: StageProbabilities?
    var inputQuality: StageInputQuality
    /// When the provider produced this prediction. A later `issuedAt` replaces an earlier prediction for the time
    /// they overlap (providers revise real-time output after the session).
    var issuedAt: Date

    var duration: TimeInterval { end.timeIntervalSince(start) }

    /// A prediction Drowse can place on the timeline: a finite, non-empty interval and valid probabilities if any.
    var isWellFormed: Bool {
        start.timeIntervalSinceReferenceDate.isFinite && end.timeIntervalSinceReferenceDate.isFinite
            && issuedAt.timeIntervalSinceReferenceDate.isFinite && end > start && (probabilities?.isValid ?? true)
    }
}

// MARK: - Per-night record

nonisolated enum StagingUnavailableReason: String, Codable, Sendable {
    /// No inference provider is configured in this build (no SDK / no credentials).
    case noProviderConfigured
    case notAuthorized
    case providerFailed
    /// The provider needs more usable audio than was recorded.
    case insufficientAudio
    /// A provider session was running when the app was interrupted and could not be resumed.
    case providerSessionLost
    /// Provider results have not arrived yet (for example server-side analysis still running).
    case pending

    var message: String {
        switch self {
        case .noProviderConfigured: "No sleep-staging model is set up in this version of Drowse."
        case .notAuthorized: "The sleep-staging provider did not authorise this device."
        case .providerFailed: "The sleep-staging provider reported an error for this night."
        case .insufficientAudio: "There was not enough usable audio to estimate sleep stages."
        case .providerSessionLost: "The staging session was interrupted and could not be recovered."
        case .pending: "Sleep stages are still being calculated."
        }
    }
}

/// The staging state saved with a night. Absent (nil on `SleepNight`) for nights recorded before providers existed,
/// which carry a legacy rule-based estimate instead.
nonisolated struct SleepStagingRecord: Codable, Hashable, Sendable {
    /// The one provider whose predictions this record holds. Nil while unavailable.
    var provider: StagingProviderIdentity?
    var predictions: [SleepStagePrediction]
    /// Why there are no predictions. Nil once predictions exist.
    var unavailableReason: StagingUnavailableReason?
    /// Predictions that were rejected on arrival (malformed, or from a different provider/model).
    var rejectedPredictions: Int

    static func unavailable(_ reason: StagingUnavailableReason, provider: StagingProviderIdentity? = nil) -> SleepStagingRecord {
        SleepStagingRecord(provider: provider, predictions: [], unavailableReason: reason, rejectedPredictions: 0)
    }

    var hasPredictions: Bool { !predictions.isEmpty }

    /// Adds provider output. Predictions that are malformed, or come from a different provider or model version than
    /// this record already holds, are rejected and counted; providers are never mixed within one night. Re-delivered
    /// identical predictions are ignored. Returns the number accepted.
    @discardableResult
    mutating func attach(_ incoming: [SleepStagePrediction], from identity: StagingProviderIdentity) -> Int {
        if let existing = provider, existing != identity {
            rejectedPredictions += incoming.count
            return 0
        }
        var accepted = 0
        for p in incoming {
            guard p.isWellFormed, p.providerID == identity.id, p.modelVersion == identity.modelVersion else {
                rejectedPredictions += 1
                continue
            }
            if !predictions.contains(p) { predictions.append(p) }
            accepted += 1
        }
        if accepted > 0 {
            provider = identity
            unavailableReason = nil
        } else if predictions.isEmpty {
            provider = identity
            unavailableReason = incoming.isEmpty ? .insufficientAudio : .providerFailed
        }
        return accepted
    }
}

/// Where a night's stage information comes from. Sources are never mixed within one night.
nonisolated enum SleepStageSource: Equatable, Sendable {
    /// Recorded before inference providers existed: hand-written rules, never validated. Shown as such.
    case legacyRules
    case provider(StagingProviderIdentity)
    /// Audio exists, no provider prediction is available.
    case unavailable(StagingUnavailableReason)
    /// Tracked without a microphone: there is nothing to stage.
    case notApplicable
}

// MARK: - Provider interface

nonisolated enum StagingAvailability: Equatable, Sendable {
    case available
    case unavailable(StagingUnavailableReason)
}

/// A replaceable sleep-staging inference provider (an SDK, a server API, an on-device model).
///
/// Microphone ownership: `SleepAudioPipeline` is the only thing that captures the microphone and configures the
/// audio session. A provider receives samples through `ingest` and must not start its own capture or touch
/// `AVAudioSession`. An SDK that insists on capturing audio itself cannot be plugged in through this interface until
/// it is confirmed to accept external audio, or the pipeline is changed to take samples from the SDK instead
/// (see docs/sleep-staging.md).
///
/// All methods may be called from any thread. Implementations must not block.
nonisolated protocol SleepStagingProvider: AnyObject, Sendable {
    var identity: StagingProviderIdentity { get }

    /// Whether the provider can run now (credentials, authorisation, model files). Never throws: a failure is a reason.
    func availability() async -> StagingAvailability

    /// Starts a provider session for a night. Throws when the provider cannot start.
    func begin(sessionID: UUID, at start: Date) async throws

    /// Mono Float samples captured by Drowse, `startingAt` being the time of the first sample. Called from the
    /// audio queue: thread-safe, non-blocking.
    func ingest(samples: [Float], sampleRate: Double, startingAt: Date)

    /// The microphone stopped or resumed (call, other app, route change). Providers use this to mark audio gaps.
    func recordingInterrupted(at date: Date)
    func recordingResumed(at date: Date)

    /// Ends the session and returns all predictions. May take a long time for server-side providers; may throw.
    func finish(sessionID: UUID, at end: Date) async throws -> [SleepStagePrediction]

    /// Drops a session without results (discarded night).
    func abandon(sessionID: UUID) async
}

nonisolated extension SleepStagingProvider {
    func ingest(samples: [Float], sampleRate: Double, startingAt: Date) {}
    func recordingInterrupted(at date: Date) {}
    func recordingResumed(at date: Date) {}
    func abandon(sessionID: UUID) async {}
}

/// How a night's provider session starts and ends, kept separate from the recording session so it can be tested with
/// a fake provider.
nonisolated enum SleepStagingRun {
    enum Start: Equatable, Sendable {
        case running
        case unavailable(StagingUnavailableReason)
    }

    /// Checks availability and begins the provider session. A provider that throws is `providerFailed`; it never
    /// leaves Drowse guessing.
    static func start(_ provider: SleepStagingProvider, sessionID: UUID, at start: Date) async -> Start {
        switch await provider.availability() {
        case .unavailable(let reason):
            return .unavailable(reason)
        case .available:
            do {
                try await provider.begin(sessionID: sessionID, at: start)
                return .running
            } catch {
                return .unavailable(.providerFailed)
            }
        }
    }

    /// Ends the provider session and builds the night's staging record. Predictions from another provider or model
    /// version, or malformed ones, are rejected; a failure leaves the night "stage unavailable" with a reason.
    static func collect(_ provider: SleepStagingProvider, sessionID: UUID, end: Date) async -> SleepStagingRecord {
        let identity = provider.identity
        var record = SleepStagingRecord.unavailable(.pending, provider: identity)
        do {
            record.attach(try await provider.finish(sessionID: sessionID, at: end), from: identity)
        } catch {
            record = .unavailable(.providerFailed, provider: identity)
        }
        return record
    }
}

/// The provider Drowse ships with until a real model is integrated. It never predicts anything.
nonisolated final class NoStagingProvider: SleepStagingProvider {
    let identity = StagingProviderIdentity(id: "none", displayName: "No provider", modelVersion: "-")

    func availability() async -> StagingAvailability { .unavailable(.noProviderConfigured) }
    func begin(sessionID: UUID, at start: Date) async throws {}
    func finish(sessionID: UUID, at end: Date) async throws -> [SleepStagePrediction] { [] }
}

/// The provider the app uses. Replace `current` when an SDK adapter that is authorised for this build exists.
nonisolated enum SleepStagingProviders {
    static let current: SleepStagingProvider = NoStagingProvider()
}
