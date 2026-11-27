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

enum SleepSource: String, Codable, CaseIterable {
    case manual, sample, healthKit, microphone
    var label: String {
        switch self {
        case .manual: "Manual"
        case .sample: "Demo data"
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
}

/// How a night's record should be labelled everywhere it appears.
enum RecordKind: Equatable {
    case imported, soundEstimate, manual, corrected, demo
    var label: String {
        switch self {
        case .imported: "Imported · Apple Health"
        case .soundEstimate: "Sound estimate · iPhone"
        case .manual: "Manual"
        case .corrected: "Corrected"
        case .demo: "Demo data"
        }
    }
    var symbol: String {
        switch self {
        case .imported: "heart.text.square"
        case .soundEstimate: "waveform"
        case .manual: "pencil.line"
        case .corrected: "pencil.and.outline"
        case .demo: "testtube.2"
        }
    }
}

/// Only ever present when the source supplied it. Never fabricated for manual or microphone nights.
struct SleepStages: Codable, Equatable {
    var coreMinutes: Int
    var deepMinutes: Int
    var remMinutes: Int
    var awakeMinutes: Int
}

/// The values a source originally supplied. Kept when the user corrects an imported night,
/// so a correction never silently replaces the record and can be undone.
struct ImportedValues: Codable, Equatable {
    var bedtime: Date
    var wakeTime: Date
    var asleepMinutes: Int?
    var awakeMinutes: Int?
    var awakenings: Int?
    var stages: SleepStages?
}

struct Night: Identifiable, Codable, Equatable {
    var id = UUID()
    /// In bed.
    var bedtime: Date
    /// Out of bed.
    var wakeTime: Date
    /// Where the record originally came from. Never changes, even after a correction.
    var source: SleepSource
    /// Time asleep: recorded by Apple Health, or the user's own estimate for manual nights.
    /// `nil` means only the bed-to-wake window is known.
    var asleepMinutes: Int?
    /// Optional time awake during the night (user estimate or source-supplied).
    var awakeMinutes: Int?
    /// Source-supplied only.
    var awakenings: Int?
    /// Source-supplied only.
    var stages: SleepStages?
    /// Optional short journal note. Never sent anywhere.
    var note: String?
    /// Set when the user corrected an imported, sound-estimated or demo night: the source's original values.
    var imported: ImportedValues?
    /// Microphone nights only: sound events per minute from `bedtime`. Numbers only; no audio is kept.
    var soundActivity: [Int]?
    /// Microphone nights only: when the estimator thinks sleep started and ended.
    var estimatedSleepStart: Date?
    var estimatedSleepEnd: Date?

    /// The morning this night belongs to.
    var wakeDay: Day { Day(wakeTime) }
    var windowMinutes: Int { max(0, Int(wakeTime.timeIntervalSince(bedtime) / 60)) }
    /// The number used in averages and comparisons: time asleep when known, otherwise the bed-to-wake window.
    var durationMinutes: Int { asleepMinutes ?? windowMinutes }
    var hasAsleepData: Bool { asleepMinutes != nil }
    var isCorrected: Bool { imported != nil }

    var recordKind: RecordKind {
        if isCorrected { return .corrected }
        switch source {
        case .manual: return .manual
        case .healthKit: return .imported
        case .microphone: return .soundEstimate
        case .sample: return .demo
        }
    }

    /// What `durationMinutes` means for this particular night.
    var durationMeaning: String {
        if isCorrected {
            return hasAsleepData
                ? "Time asleep after your correction. The original \(source.label) values are kept."
                : "Time in bed after your correction. The original \(source.label) values are kept."
        }
        switch source {
        case .manual:
            return hasAsleepData
                ? "Your own estimate of time asleep."
                : "Time in bed you logged. Time asleep wasn't estimated."
        case .sample: return "Demo data. Not a real recording."
        case .healthKit:
            return hasAsleepData
                ? "Time asleep as recorded in Apple Health."
                : "Time in bed from Apple Health. No time-asleep data was recorded."
        case .microphone:
            return "Estimated from sound picked up by the iPhone microphone. No audio was saved. An estimate, not a measurement."
        }
    }

    var currentValues: ImportedValues {
        ImportedValues(bedtime: bedtime, wakeTime: wakeTime, asleepMinutes: asleepMinutes,
                       awakeMinutes: awakeMinutes, awakenings: awakenings, stages: stages)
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

/// Resolves a journal entry's clock times into a real window, handling nights that cross midnight.
enum NightWindow {
    /// - Parameters:
    ///   - wakeDay: the morning the user woke up.
    ///   - bedMinutes / wakeMinutes: minutes after midnight on a clock.
    /// Bedtime is read as the shorter of two possibilities: earlier on the wake day (1:30 AM → 8 AM, 6.5 h) or the
    /// evening before (11 PM → 7 AM, 8 h). Equal clock times read as 24 h, which validation rejects.
    static func resolve(wakeDay: Day, bedMinutes: Int, wakeMinutes: Int) -> (bedtime: Date, wakeTime: Date) {
        let wake = wakeDay.at(minutes: wakeMinutes)
        let sameDay = bedMinutes < wakeMinutes
        let bed = (sameDay ? wakeDay : wakeDay - 1).at(minutes: bedMinutes)
        return (bed, wake)
    }

    static func clockMinutes(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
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
    /// Experiments that commonly relate to this frustration, most related first. Used by `Recommender`.
    var relatedKinds: [ExperimentKind] {
        switch self {
        case .fallingAsleep: [.windDown, .screens, .caffeine]
        case .wakingAtNight: [.bedroom, .caffeine]
        case .wakingEarly: [.bedtime, .bedroom]
        case .tiredInMorning: [.bedtime, .caffeine, .screens]
        case .irregular: [.bedtime, .windDown]
        case .notSure: []
        }
    }
}

enum DataPath: String, Codable { case manual, healthKit, microphone, demo }

struct ReminderSettings: Codable, Equatable {
    var enabled = false
    /// Minutes after midnight.
    var minutes = 21 * 60 + 30
    /// Reminders can be paused without losing the chosen time.
    var paused = false
}

// MARK: - Comparison rules

/// Provisional, user-configurable rules. They are descriptive heuristics, not validated statistics.
/// A copy is stored on each experiment when it starts so later changes never rewrite an existing result.
struct ComparisonRules: Codable, Equatable {
    /// Usable experiment nights we aim for.
    var targetValidNights = 7
    /// Fewer usable nights than this → "Not enough data".
    var minValidNights = 5
    /// Extra evenings allowed beyond the target when nights are missing.
    var maxExtensionNights = 7
    /// Baseline = usable nights in the last N mornings up to and including the start day.
    var baselineWindowNights = 14
    /// Fewer baseline nights than this → baseline collection first.
    var minBaselineNights = 5
    /// Nights outside this range are treated as unusable (typos, naps).
    var minNightMinutes = 120
    var maxNightMinutes = 960
    /// |difference in average duration| below this counts as "similar".
    var similarMinutes = 20
    /// Rested-morning comparison needs at least this many check-ins on EACH side.
    var minCheckInsPerSide = 3
    /// Difference in rested share (percentage points) at or above this counts as a difference.
    var restedSharePoints = 15

    static let standard = ComparisonRules()
}

// MARK: - Experiments

enum Adherence: String, Codable, CaseIterable, Identifiable {
    case yes, no, notSure
    var id: String { rawValue }
    var label: String {
        switch self { case .yes: "Yes"; case .no: "No"; case .notSure: "Not sure" }
    }
    var symbol: String {
        switch self { case .yes: "checkmark"; case .no: "xmark"; case .notSure: "questionmark" }
    }
}

enum ExperimentKind: String, Codable, CaseIterable, Identifiable {
    case bedtime, caffeine, screens, bedroom, windDown
    var id: String { rawValue }

    var title: String {
        switch self {
        case .bedtime: "Bedtime consistency"
        case .caffeine: "Caffeine timing"
        case .screens: "Evening screen routine"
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

    /// The question being explored.
    var exploringQuestion: String {
        switch self {
        case .bedtime: "Do I sleep longer or wake more rested when I go to bed at the same time each night?"
        case .caffeine: "Does finishing caffeine earlier in the day change how I sleep?"
        case .screens: "Does putting screens away earlier in the evening change how I sleep?"
        case .bedroom: "Does one change to my bedroom change how I sleep?"
        case .windDown: "Does a fixed wind-down before bed change how I sleep?"
        }
    }

    /// Why it may be worth observing. General background, not a promise.
    var whyObserve: String {
        switch self {
        case .bedtime: "A regular schedule is one of the most common sleep-hygiene suggestions. Whether it matters for you is what this checks."
        case .caffeine: "Caffeine can stay active for several hours, and people differ a lot in how sensitive they are."
        case .screens: "Evening screen use often pushes bedtime later and keeps the mind busy. Its effect differs from person to person."
        case .bedroom: "Many people sleep better somewhere cooler, darker, or quieter. Which one, if any, matters for you is unknown."
        case .windDown: "A short, regular routine can make it easier to switch off. Some people notice a difference; some don't."
        }
    }

    /// Panel title on the Tonight screen.
    var tonightTitle: String {
        switch self {
        case .bedtime: "A steadier bedtime"
        case .caffeine: "An earlier caffeine cutoff"
        case .screens: "Screens away earlier"
        case .bedroom: "A calmer bedroom"
        case .windDown: "A short wind-down"
        }
    }

    /// One short sentence under the panel title.
    var tonightNote: String {
        switch self {
        case .bedtime: "Get into bed at about the same time each night, then see how the seven nights compare."
        case .caffeine: "Finish your last coffee, tea or energy drink before this time, then see how the seven nights compare."
        case .screens: "Put phones, tablets and TV away by this time, then see how the seven nights compare."
        case .bedroom: "Make this one change to your bedroom each night, then see how the seven nights compare."
        case .windDown: "Spend this long winding down before bed, away from work and news, then see how the seven nights compare."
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

    /// Outcomes that can be compared with the data available.
    var comparableOutcomes: [String] {
        ["Average recorded sleep (time asleep, or time in bed when that's all that was recorded)",
         "Share of mornings you felt rested",
         "How often you followed the plan"]
    }

    var limitations: String {
        switch self {
        case .bedtime: "Weekends, travel, and shift work make a steady bedtime hard to compare. Getting into bed isn't the same as falling asleep."
        case .caffeine: "Hidden caffeine (chocolate, some medicines) isn't tracked, and seven days is a short window."
        case .screens: "What you do instead of screens also matters, and this can't separate the two."
        case .bedroom: "Weather and season change room conditions on their own. Tonight doesn't measure temperature, light, or noise."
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
        case .caffeine: Array(stride(from: 12 * 60, through: 18 * 60, by: 30))
        case .screens: Array(stride(from: 20 * 60, through: 23 * 60 + 30, by: 30))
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

    /// Tonight's one clear action, e.g. "Try your 2 PM caffeine cutoff."
    func tonightAction(_ v: Int) -> String {
        switch self {
        case .bedtime: "Be in bed by \(Fmt.clock(v))."
        case .caffeine: "Try your \(Fmt.clock(v)) caffeine cutoff."
        case .screens: "Put screens away by \(Fmt.clock(v))."
        case .bedroom: "Make your bedroom \(targetLabel(v).lowercased())."
        case .windDown: "Wind down for \(v) minutes before bed."
        }
    }

    /// The one daily check-in question. Records adherence only.
    func question(_ v: Int) -> String {
        switch self {
        case .bedtime: "Were you in bed by \(Fmt.clock(v))?"
        case .caffeine: "Did you finish caffeine before \(Fmt.clock(v)) today?"
        case .screens: "Did you put screens away by \(Fmt.clock(v))?"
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

struct TargetChange: Codable, Equatable {
    var day: Day
    var from: Int
    var to: Int
}

enum ExperimentStatus: String, Codable {
    case active, paused, completed, stopped
    var isRunning: Bool { self == .active || self == .paused }
}

/// What the user chose after reviewing a result.
enum ExperimentDecision: String, Codable {
    case continueRoutine, chooseAnother
    var label: String {
        switch self {
        case .continueRoutine: "Continuing this routine"
        case .chooseAnother: "Moved on to another experiment"
        }
    }
}

/// Frozen when the experiment starts. Never recomputed afterwards.
struct Baseline: Codable, Equatable {
    var fromDay: Day
    var toDay: Day
    var durations: [Int]
    var checkIns: [RestedLevel]
    /// Source label → number of baseline nights from it.
    var sources: [String: Int] = [:]

    var nightCount: Int { durations.count }
    var averageMinutes: Int? { durations.isEmpty ? nil : Int((Double(durations.reduce(0, +)) / Double(durations.count)).rounded()) }
    var restedCount: Int { checkIns.filter { $0 == .rested }.count }
}

enum DurationVerdict: String, Codable { case longer, shorter, similar }
enum FeelingVerdict: String, Codable { case moreRested, fewerRested, similar, notEnoughCheckIns }
enum Outcome: String, Codable { case longer, shorter, similar, disagreement, insufficient }

/// How an outcome is grouped in Insights.
enum InsightCategory: String, CaseIterable {
    case promising, unclear, insufficient
    var title: String {
        switch self {
        case .promising: "Promising patterns"
        case .unclear: "Unclear results"
        case .insufficient: "Not enough data"
        }
    }
    var symbol: String {
        switch self {
        case .promising: "sparkle"
        case .unclear: "questionmark.circle"
        case .insufficient: "circle.dashed"
        }
    }
}

struct ExperimentResult: Codable, Equatable {
    /// Experiment evenings covered (first and last evening).
    var fromDay: Day
    var toDay: Day
    /// Counts, kept distinct: evenings that have elapsed, mornings with any record, mornings with a usable record.
    var validNights: Int
    var resolvedEvenings: Int
    /// Mornings with a record, usable or not. Optional so results saved before this field existed still load.
    var loggedNights: Int?
    var durations: [Int]
    var averageMinutes: Int?
    var checkIns: [RestedLevel]
    var adherenceYes: Int
    var adherenceNo: Int
    var adherenceNotSure: Int
    var adherenceUnanswered: Int
    /// Evenings whose following morning has no usable night. Missing stays missing.
    var missingEvenings: [Day]
    /// Source label → number of experiment nights from it.
    var sources: [String: Int]
    var durationVerdict: DurationVerdict?
    var feelingVerdict: FeelingVerdict
    var outcome: Outcome
    var durationDiffMinutes: Int?
    /// Experiment rested share minus baseline rested share, in percentage points.
    var restedShareDiffPoints: Int?
    var baselineNights: Int
    var finalizedOn: Day

    var restedCount: Int { checkIns.filter { $0 == .rested }.count }

    var category: InsightCategory {
        switch outcome {
        case .insufficient: .insufficient
        case .longer: feelingVerdict == .fewerRested ? .unclear : .promising
        case .similar: feelingVerdict == .moreRested ? .promising : .unclear
        case .shorter, .disagreement: .unclear
        }
    }

    /// True when the result is insufficient or mixed, so observing longer is the suggested next step.
    var suggestsLongerObservation: Bool { outcome == .insufficient || outcome == .disagreement || outcome == .similar }
}

struct Experiment: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: ExperimentKind
    var target: Int
    var startDay: Day
    var status: ExperimentStatus = .active
    var pauses: [PauseSpan] = []
    /// Keyed by evening `Day.key`. Missing key = not answered.
    var adherence: [String: Adherence] = [:]
    var baseline: Baseline
    var rules: ComparisonRules
    var endedDay: Day?
    var result: ExperimentResult?
    /// "Observe for longer" adds evenings to the plan. Baseline stays frozen.
    var extraNights = 0
    var targetChanges: [TargetChange] = []
    var decision: ExperimentDecision?
    /// Why this experiment was suggested, captured when it started (shown on the result for traceability).
    var recommendationReasons: [String] = []
    /// True if demo nights existed when this started, so "delete demo data" can remove it too.
    var includesSampleData = false

    var planTitle: String { kind.planTitle(target) }
    var targetNights: Int { rules.targetValidNights + extraNights }
    var maxEvenings: Int { targetNights + rules.maxExtensionNights }
}

// MARK: - Saved observations

/// An observation the user chose to keep. Every field needed to trace it is stored with it.
struct SavedObservation: Identifiable, Codable, Equatable {
    var id = UUID()
    var savedAt: Date
    var text: String
    var experimentID: UUID?
    var experimentTitle: String
    var baselineFrom: Day
    var baselineTo: Day
    var experimentFrom: Day
    var experimentTo: Day
    var baselineNights: Int
    var experimentNights: Int
    var sources: [String: Int]
    var categoryRaw: String

    var category: InsightCategory { InsightCategory(rawValue: categoryRaw) ?? .unclear }
}

// MARK: - Baseline collection

/// Started when there isn't enough history for a baseline. The planned experiment starts once it's ready.
struct BaselineCollection: Codable, Equatable {
    var startedOn: Day
    var plannedKind: ExperimentKind
    var plannedTarget: Int
    var reasons: [String] = []
}
