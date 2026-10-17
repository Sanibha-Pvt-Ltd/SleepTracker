import Foundation

// MARK: - Nights

enum RestedLevel: String, Codable, CaseIterable, Identifiable {
    case tired, okay, rested
    var id: String { rawValue }
    var label: String {
        switch self { case .tired: "Tired"; case .okay: "Okay"; case .rested: "Rested" }
    }
    /// Distinct shapes (not just colour) for the three answers.
    var symbol: String {
        switch self { case .tired: "moon.zzz"; case .okay: "cloud.sun"; case .rested: "sun.max" }
    }
    var dotSymbol: String {
        switch self { case .tired: "circle"; case .okay: "circle.lefthalf.filled"; case .rested: "circle.fill" }
    }
}

enum SleepSource: String, Codable {
    case manual, sample, healthKit, microphone
    var label: String {
        switch self {
        case .manual: "Manual"
        case .sample: "Sample data"
        case .healthKit: "Apple Health"
        case .microphone: "Sound estimate"
        }
    }
    var symbol: String {
        switch self {
        case .manual: "pencil.line"
        case .sample: "testtube.2"
        case .healthKit: "heart.text.square"
        case .microphone: "waveform"
        }
    }
    /// Whether this source produced the night without the user typing it in.
    var isAutomatic: Bool { self == .healthKit || self == .microphone }
}

/// Only ever present when the source supplied it. Never fabricated for manual or microphone nights.
struct SleepStages: Codable, Equatable {
    var coreMinutes: Int
    var deepMinutes: Int
    var remMinutes: Int
    var awakeMinutes: Int
}

struct Night: Identifiable, Codable, Equatable {
    var id = UUID()
    /// Start of the night (in bed / recording started).
    var bedtime: Date
    /// End of the night (out of bed / recording stopped).
    var wakeTime: Date
    var source: SleepSource
    var edited = false
    /// Time asleep as supplied by the source (Apple Health asleep samples, or the microphone estimate).
    /// `nil` means only the bed-to-wake window is known.
    var asleepMinutes: Int?
    /// Source-supplied only.
    var awakenings: Int?
    /// Source-supplied only.
    var stages: SleepStages?
    /// Microphone nights only: sound events per minute from `bedtime`. Numbers only; no audio is kept.
    var soundActivity: [Int]?
    /// Microphone nights only: when the estimator thinks sleep started and ended.
    var estimatedSleepStart: Date?
    var estimatedSleepEnd: Date?

    /// The morning this night belongs to.
    var wakeDay: Day { Day(wakeTime) }
    var windowMinutes: Int { max(0, Int(wakeTime.timeIntervalSince(bedtime) / 60)) }
    /// The number used in averages and comparisons: recorded/estimated time asleep when the source has it,
    /// otherwise the logged window.
    var durationMinutes: Int { asleepMinutes ?? windowMinutes }
    var hasAsleepData: Bool { asleepMinutes != nil }

    /// What `durationMinutes` means for this particular night.
    var durationMeaning: String {
        switch source {
        case .manual: "Logged sleep window (bed to wake). Not measured time asleep."
        case .sample: "Sample data. Not a real recording."
        case .healthKit:
            hasAsleepData
                ? "Time asleep as recorded in Apple Health."
                : "Time in bed from Apple Health. No time-asleep data was recorded for this night."
        case .microphone:
            "Estimated from sound picked up by the iPhone microphone. No audio was saved. An estimate, not a measurement."
        }
    }

    /// Drops everything the source supplied, leaving a plain logged window. Used when the user edits the times.
    mutating func clearSourceDetails() {
        asleepMinutes = nil; awakenings = nil; stages = nil
        soundActivity = nil; estimatedSleepStart = nil; estimatedSleepEnd = nil
    }
}

/// An overnight microphone recording in progress. Saved every few minutes so a crash loses little.
struct SleepSession: Codable, Equatable {
    var id = UUID()
    var startedAt: Date
    /// Sound events per completed minute since `startedAt`.
    var minutes: [Int] = []
    var lastUpdated: Date
}

// MARK: - Onboarding profile

enum Concern: String, Codable, CaseIterable, Identifiable {
    case fallingAsleep, wakingAtNight, wakingEarly, tiredInMorning, irregular, notSure
    var id: String { rawValue }
    var label: String {
        switch self {
        case .fallingAsleep: "Taking a long time to fall asleep"
        case .wakingAtNight: "Waking up during the night"
        case .wakingEarly: "Waking up too early"
        case .tiredInMorning: "Feeling tired in the morning"
        case .irregular: "An irregular schedule"
        case .notSure: "Not sure yet"
        }
    }
    /// Experiment order shown during onboarding. Ordering only; not a recommendation of efficacy.
    var suggestedOrder: [ExperimentKind] {
        switch self {
        case .fallingAsleep: [.windDown, .screens, .caffeine, .bedroom, .bedtime]
        case .wakingAtNight: [.bedroom, .caffeine, .screens, .windDown, .bedtime]
        case .wakingEarly: [.bedtime, .bedroom, .caffeine, .windDown, .screens]
        case .tiredInMorning: [.bedtime, .caffeine, .screens, .windDown, .bedroom]
        case .irregular: [.bedtime, .windDown, .screens, .caffeine, .bedroom]
        case .notSure: [.caffeine, .bedtime, .screens, .windDown, .bedroom]
        }
    }
}

enum DataPath: String, Codable { case manual, samplePreview, healthKit, microphone }

struct ReminderSettings: Codable, Equatable {
    var enabled = false
    /// Minutes after midnight.
    var minutes = 21 * 60 + 30
}

// MARK: - Comparison rules

/// Provisional, user-configurable rules. They are descriptive heuristics for this prototype,
/// not validated statistics. A copy is stored on each experiment when it starts so that
/// later changes never rewrite an existing result.
struct ComparisonRules: Codable, Equatable {
    /// Valid experiment nights we aim for.
    var targetValidNights = 7
    /// Fewer valid nights than this → "Not enough nights to tell".
    var minValidNights = 5
    /// Extra evenings allowed beyond `targetValidNights` when nights are missing.
    var maxExtensionNights = 7
    /// Baseline = valid nights in the last N mornings up to and including the start day.
    var baselineWindowNights = 14
    /// Fewer baseline nights than this → "Not enough nights to tell".
    var minBaselineNights = 5
    /// Logged windows outside this range are treated as invalid (typos, naps).
    var minNightMinutes = 120
    var maxNightMinutes = 960
    /// |difference in average duration| below this counts as "similar".
    var similarMinutes = 20
    /// Rested-morning comparison needs at least this many check-ins on EACH side.
    var minCheckInsPerSide = 3
    /// Difference in rested share (percentage points) at or above this counts as a difference.
    var restedSharePoints = 15

    static let standard = ComparisonRules()
    var maxEvenings: Int { targetValidNights + maxExtensionNights }
}

// MARK: - Experiments

enum ExperimentKind: String, Codable, CaseIterable, Identifiable {
    case bedtime, caffeine, screens, bedroom, windDown
    var id: String { rawValue }

    var title: String {
        switch self {
        case .bedtime: "Bedtime consistency"
        case .caffeine: "Earlier caffeine cutoff"
        case .screens: "Evening screens off"
        case .bedroom: "Bedroom environment"
        case .windDown: "Wind-down routine"
        }
    }

    var symbol: String {
        switch self {
        case .bedtime: "bed.double"
        case .caffeine: "cup.and.saucer"
        case .screens: "iphone.slash"
        case .bedroom: "thermometer.medium"
        case .windDown: "moon.haze"
        }
    }

    var summary: String {
        switch self {
        case .bedtime: "Get into bed at about the same time each night for seven nights."
        case .caffeine: "Have your last coffee, tea, or energy drink before a set time for seven days."
        case .screens: "Put phones, tablets, and TV away at a set time each evening."
        case .bedroom: "Change one thing about your bedroom (cooler, darker, or quieter) for seven nights."
        case .windDown: "Spend a fixed stretch of time winding down before bed, away from work and news."
        }
    }

    var limitations: String {
        switch self {
        case .bedtime: "Weekends, travel, and shift work make a steady bedtime hard to compare. A logged bed time is not the time you fell asleep."
        case .caffeine: "Sensitivity varies a lot, and hidden caffeine (chocolate, some medicines) is not tracked. Seven days is a short window."
        case .screens: "What you do instead of screens also matters, and this can't separate the two."
        case .bedroom: "Weather and season change room conditions on their own. We don't measure temperature, light, or noise."
        case .windDown: "A busy or stressful week can outweigh any routine, and this can't separate those effects."
        }
    }

    var targetFieldName: String {
        switch self {
        case .bedtime: "Target bedtime"
        case .caffeine: "Last caffeine before"
        case .screens: "Screens off by"
        case .bedroom: "Bedroom change"
        case .windDown: "Wind-down length"
        }
    }

    /// Selectable target values. Clock targets are minutes after midnight; wind-down is minutes;
    /// bedroom is an index into `bedroomChoices`.
    var targetOptions: [Int] {
        switch self {
        case .bedtime: stride(from: 21 * 60, through: 25 * 60, by: 15).map { $0 % 1440 }
        case .caffeine: stride(from: 12 * 60, through: 18 * 60, by: 30).map { $0 }
        case .screens: stride(from: 20 * 60, through: 23 * 60 + 30, by: 30).map { $0 }
        case .bedroom: Array(0..<ExperimentKind.bedroomChoices.count)
        case .windDown: [10, 15, 20, 30, 45]
        }
    }

    var defaultTarget: Int {
        switch self {
        case .bedtime: 23 * 60
        case .caffeine: 14 * 60
        case .screens: 22 * 60
        case .bedroom: 0
        case .windDown: 20
        }
    }

    static let bedroomChoices = ["Cooler", "Darker", "Quieter"]

    func targetLabel(_ v: Int) -> String {
        switch self {
        case .bedtime, .caffeine, .screens: Fmt.clock(v)
        case .bedroom: Self.bedroomChoices[min(max(v, 0), Self.bedroomChoices.count - 1)]
        case .windDown: "\(v) min"
        }
    }

    /// Short plan title, e.g. "Caffeine cutoff: 2 PM".
    func planTitle(_ v: Int) -> String {
        switch self {
        case .bedtime: "In bed by \(Fmt.clock(v))"
        case .caffeine: "Caffeine cutoff: \(Fmt.clock(v))"
        case .screens: "Screens off: \(Fmt.clock(v))"
        case .bedroom: "Bedroom: \(targetLabel(v).lowercased())"
        case .windDown: "Wind-down: \(v) min"
        }
    }

    /// The one yes/no question, answered in the evening. Records adherence only.
    func question(_ v: Int) -> String {
        switch self {
        case .bedtime: "Will you be in bed by \(Fmt.clock(v)) tonight?"
        case .caffeine: "Did you finish caffeine before \(Fmt.clock(v)) today?"
        case .screens: "Did you turn screens off by \(Fmt.clock(v)) tonight?"
        case .bedroom: "Did you make your bedroom \(targetLabel(v).lowercased()) tonight?"
        case .windDown: "Did you wind down for \(v) minutes tonight?"
        }
    }
}

struct PauseSpan: Codable, Equatable {
    var from: Day
    /// Exclusive resume day. `nil` while still paused.
    var to: Day?
}

enum ExperimentStatus: String, Codable {
    case active, paused, completed, stopped
    var isRunning: Bool { self == .active || self == .paused }
}

/// Frozen when the experiment starts. Never recomputed afterwards.
struct Baseline: Codable, Equatable {
    var fromDay: Day
    var toDay: Day
    var durations: [Int]
    var checkIns: [RestedLevel]

    var nightCount: Int { durations.count }
    var averageMinutes: Int? { durations.isEmpty ? nil : Int((Double(durations.reduce(0, +)) / Double(durations.count)).rounded()) }
    var restedCount: Int { checkIns.filter { $0 == .rested }.count }
}

enum DurationVerdict: String, Codable { case longer, shorter, similar }
enum FeelingVerdict: String, Codable { case moreRested, fewerRested, similar, notEnoughCheckIns }
enum Outcome: String, Codable { case longer, shorter, similar, disagreement, insufficient }

struct ExperimentResult: Codable, Equatable {
    var validNights: Int
    var resolvedEvenings: Int
    var durations: [Int]
    var averageMinutes: Int?
    var checkIns: [RestedLevel]
    var adherenceYes: Int
    var adherenceNo: Int
    var adherenceUnanswered: Int
    var durationVerdict: DurationVerdict?
    var feelingVerdict: FeelingVerdict
    var outcome: Outcome
    var durationDiffMinutes: Int?
    /// Experiment rested share minus baseline rested share, in percentage points.
    var restedShareDiffPoints: Int?
    var baselineNights: Int
    var finalizedOn: Day

    var restedCount: Int { checkIns.filter { $0 == .rested }.count }
}

struct Experiment: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: ExperimentKind
    var target: Int
    var startDay: Day
    var status: ExperimentStatus = .active
    var pauses: [PauseSpan] = []
    /// Keyed by evening `Day.key`. Missing key = not answered.
    var adherence: [String: Bool] = [:]
    var baseline: Baseline
    var rules: ComparisonRules
    var endedDay: Day?
    var result: ExperimentResult?
    /// True if sample nights existed when this started, so "delete sample data" can remove it too.
    var includesSampleData = false

    var planTitle: String { kind.planTitle(target) }
}
