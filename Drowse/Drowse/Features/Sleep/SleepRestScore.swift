import Foundation

/// A 0-100 score built only from what the phone measured: how much of the night was recorded against the sleep goal,
/// how many recorded minutes were free of movement and speech, and how much of it was snoring. It makes NO claim about
/// sleep stages or how long you actually slept; "calm" means no movement, speech or phone motion, not "asleep". Missing
/// or unrecorded time never counts (a night that stopped early scores on its recorded minutes only).
nonisolated struct RestScore: Equatable, Sendable {
    var total: Int
    /// Of 50: recorded minutes against the goal.
    var duration: Double
    /// Of 30: share of recorded minutes without movement, speech or phone motion.
    var calm: Double
    /// Of 20: 20 for no snoring, falling to 0 when half the recorded minutes are snoring.
    var snoring: Double
    var recordedMinutes: Int
    var activeMinutes: Int
    var snoreMinutes: Int
    var goalMinutes: Int

    static let minimumRecordedMinutes = 60

    static func make(bins: [SleepMinute], goalHours: Double) -> RestScore? {
        let recorded = bins.filter(\.covered)
        guard recorded.count >= minimumRecordedMinutes else { return nil }
        let active = recorded.filter { $0.movement >= 2 || $0.speech >= 0.3 || ($0.motion ?? 0) >= 0.1 }.count
        let snore = recorded.filter(\.isSnoring).count
        let goal = max(1, Int((goalHours * 60).rounded()))
        let n = Double(recorded.count)
        let duration = min(1, n / Double(goal)) * 50
        let calm = (1 - Double(active) / n) * 30
        let snoring = (1 - min(1, Double(snore) / n / 0.5)) * 20
        return RestScore(total: Int((duration + calm + snoring).rounded()), duration: duration, calm: calm, snoring: snoring,
                         recordedMinutes: recorded.count, activeMinutes: active, snoreMinutes: snore, goalMinutes: goal)
    }
}

extension SleepNight {
    /// The goal the user set in the app (hours), default 7.
    private static var goalHours: Double {
        let v = UserDefaults.standard.double(forKey: "drowse.sleepGoalHours")
        return v > 0 ? v : 7
    }

    /// Observation-based score for nights with sound analysis; nil for time-only or very short recordings.
    var restScore: RestScore? {
        summary.hasAudio ? RestScore.make(bins: bins, goalHours: Self.goalHours) : nil
    }

    /// The score to show: the stage-based one where real stages exist (provider or legacy), otherwise the rest score.
    var displayScore: Int? { hasStageData ? summary.score : restScore?.total }
}
