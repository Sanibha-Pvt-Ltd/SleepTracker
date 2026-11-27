import Foundation

/// Live background-noise tracker and sound-event detector. It is a plain value type with no audio or UI
/// dependencies, so it is deterministic and unit-testable. The audio pipeline feeds it one loudness value per
/// one-second window.
///
/// It is the sound-event / background layer. It does NOT decide whether anyone is awake: the offline sleep analysis
/// (`SleepAnalyzer`) keeps its own centred 25-minute median baseline and 3.6 dB activity rule for that.
/// Which baseline each part uses:
///   - This tracker: trailing 5-minute 10th-percentile floor, recalculated every 30 s, plus a 2-minute
///     sustained-change confirmation. Used only to detect and grade sound events and to mark room changes.
///   - `SleepAnalyzer`: centred ±12-minute median of per-minute levels, used for the weak loudness evidence.
///
/// All thresholds below come from the sound-detection requirements as given and are initial, unvalidated values.
nonisolated struct SleepNoiseTracker {
    enum Severity: Int, Comparable, Sendable {
        case event, loud, veryLoud
        static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    /// One detected sound event, graded against the noise floor at the time.
    struct Event: Equatable, Sendable {
        var start: TimeInterval
        var end: TimeInterval
        var peakOverFloorDB: Float
        var severity: Severity
        /// True when the event began within the first 3 minutes, while the floor was still provisional.
        var provisional: Bool
    }

    /// A confirmed sustained rise of the room's background level (a cooler, fan, AC or similar switching on).
    struct RoomChange: Equatable, Sendable {
        var startedAt: TimeInterval
        var confirmedAt: TimeInterval
        var deltaDB: Float
    }

    struct Output: Equatable, Sendable {
        var events: [Event] = []
        var roomChange: RoomChange?
    }

    // MARK: Thresholds (initial, unvalidated)

    /// Trailing window of observations used for the floor.
    static let floorWindow: TimeInterval = 300
    static let floorPercentile: Float = 0.10
    static let floorRecalculationInterval: TimeInterval = 30
    /// A floor is first produced after this much data.
    static let minimumFloorSeconds: TimeInterval = 15
    /// The floor is flagged provisional for this long after observation starts.
    static let provisionalSeconds: TimeInterval = 180
    static let eventOffsetDB: Float = 6
    static let loudOffsetDB: Float = 15
    static let veryLoudOffsetDB: Float = 25
    static let eventEndOffsetDB: Float = 3
    static let windowsToStartEvent = 2
    static let windowsToEndEvent = 3
    /// A rise of MORE than this much, measured against the room's typical (median) level before the change, that
    /// persists for `sustainedSeconds` of real observations becomes the new background level.
    static let sustainedRiseDB: Float = 10
    static let sustainedSeconds: TimeInterval = 120
    /// Each observation is one window of this many seconds.
    static let windowSeconds: TimeInterval = 1
    /// Observations needed before a "typical level before the change" can be trusted.
    static let referenceMinimumWindows = 20
    /// While confirming, a window may dip this far below the rise threshold (fan speed wobble) without counting as a miss.
    static let sustainedToleranceDB: Float = 3
    /// Share of windows during confirmation that must stay elevated.
    static let sustainedElevatedShare: Float = 0.9
    /// After a confirmed change, another one cannot start for this long, so levels cannot flap.
    static let changeCooldown: TimeInterval = 60
    /// A silence in the observations longer than this is an interruption, never silence in the room.
    static let maxGapSeconds: TimeInterval = 5

    // MARK: State

    /// Current background floor in dBFS (the same scale the pipeline uses), or nil before enough data exists.
    private(set) var floorDB: Float?

    private var history: [(t: TimeInterval, db: Float)] = []
    private var firstObservation: TimeInterval?
    private var lastObservation: TimeInterval?
    /// Time of the first observation after the start of recording or the latest interruption. A sustained-change
    /// stretch may never reach back before this, so it cannot be stitched together across a gap.
    private var segmentStart: TimeInterval = -.infinity
    private var lastFloorUpdate: TimeInterval = -.infinity
    private var lastChangeConfirmed: TimeInterval = -.infinity

    private var aboveCount = 0
    private var belowCount = 0
    private var eventStart: TimeInterval?
    private var eventPeak: Float = 0
    private var eventProvisional = false

    private var pendingStart: TimeInterval?
    private var pendingReference: Float = 0
    private var pendingWindows: [Float] = []
    private var pendingMisses = 0
    private var pendingConsecutiveMisses = 0

    func isProvisional(at t: TimeInterval) -> Bool {
        guard let first = firstObservation else { return true }
        return t - first < Self.provisionalSeconds
    }

    // MARK: Input

    /// Adds one one-second loudness window (dBFS) observed at `t` seconds. A non-finite value is treated as missing.
    mutating func add(db: Float, at t: TimeInterval) -> Output {
        guard db.isFinite else { interrupt(at: t); return Output() }
        if let last = lastObservation, t - last > Self.maxGapSeconds { interrupt(at: t) }
        if firstObservation == nil { firstObservation = t }
        if lastObservation == nil { segmentStart = t }                // first observation, or the first after an interruption
        lastObservation = t

        history.append((t, db))
        while let first = history.first, t - first.t > Self.floorWindow { history.removeFirst() }
        updateFloor(at: t)

        var out = Output()
        guard let floor = floorDB else { return out }
        confirmSustainedChange(db: db, at: t, into: &out)
        detectEvent(db: db, floor: floor, at: t, into: &out)
        return out
    }

    /// Marks an interruption (microphone lost, call, route change). Nothing is invented for the missing time:
    /// open events and any pending confirmation are dropped, and the history keeps only real observations.
    mutating func interrupt(at t: TimeInterval) {
        aboveCount = 0; belowCount = 0
        eventStart = nil
        resetPending()
        lastObservation = nil
        while let first = history.first, t - first.t > Self.floorWindow { history.removeFirst() }
        if history.isEmpty { floorDB = nil; firstObservation = nil; lastFloorUpdate = -.infinity }
    }

    // MARK: Floor

    private mutating func updateFloor(at t: TimeInterval) {
        let enough = (firstObservation.map { t - $0 } ?? 0) >= Self.minimumFloorSeconds
        guard enough else { return }
        guard floorDB == nil || t - lastFloorUpdate >= Self.floorRecalculationInterval else { return }
        floorDB = Self.percentile(history.map(\.db), Self.floorPercentile)
        lastFloorUpdate = t
    }

    static func percentile(_ values: [Float], _ p: Float) -> Float {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return -100 }
        return sorted[Int((Float(sorted.count - 1) * p).rounded())]
    }

    // MARK: Sustained change

    private mutating func resetPending() {
        pendingStart = nil; pendingWindows = []; pendingMisses = 0; pendingConsecutiveMisses = 0
    }

    /// Starts a pending confirmation when the last 10 windows, all of them clearly elevated, have a median more than
    /// `sustainedRiseDB` above the room's typical level before them. The reference is the median of the windows
    /// before those 10 (a representative level), not the 10th-percentile floor, which sits below the typical level.
    private mutating func beginPendingIfRising(at t: TimeInterval) {
        guard t - lastChangeConfirmed >= Self.changeCooldown else { return }
        let n = history.count
        guard n >= 10 + Self.referenceMinimumWindows, let floor = floorDB else { return }
        // Cheap pre-check, run every second: the typical level is never below the 10th-percentile floor, so a rise
        // over the typical level cannot exist unless the recent median is already more than 10 dB above the floor.
        let recentMedian = Self.percentile(history.suffix(10).map(\.db), 0.5)
        guard recentMedian > floor + Self.sustainedRiseDB else { return }
        let reference = Self.percentile(history.dropLast(10).map(\.db), 0.5)
        let threshold = reference + Self.sustainedRiseDB
        let qualifying = threshold - Self.sustainedToleranceDB
        let recent = history.suffix(10)
        guard history[n - 10].t >= segmentStart else { return }       // the last 10 windows must be one continuous stretch
        guard recent.allSatisfy({ $0.db >= qualifying }), Self.percentile(recent.map(\.db), 0.5) > threshold else { return }
        // The stretch begins at its first qualifying window, found by walking back without crossing a recording gap.
        var first = n - 10
        while first > 0, history[first - 1].db >= qualifying, history[first - 1].t >= segmentStart { first -= 1 }
        pendingStart = history[first].t
        pendingReference = reference
        pendingWindows = history[first...].map(\.db)
        pendingMisses = 0
        pendingConsecutiveMisses = 0
    }

    private mutating func confirmSustainedChange(db: Float, at t: TimeInterval, into out: inout Output) {
        guard let start = pendingStart else { beginPendingIfRising(at: t); return }
        pendingWindows.append(db)
        if db >= pendingReference + Self.sustainedRiseDB - Self.sustainedToleranceDB {
            pendingConsecutiveMisses = 0
        } else {
            pendingMisses += 1
            pendingConsecutiveMisses += 1
        }
        let count = pendingWindows.count
        let share = 1 - Float(pendingMisses) / Float(count)
        if pendingConsecutiveMisses >= 5 || (count >= 20 && share < Self.sustainedElevatedShare) {
            resetPending()                       // not sustained: back to normal analysis
            return
        }
        // Confirm only after the required number of real observations, counted window by window. Elapsed time is not
        // used, so a short dropout cannot make a stretch look longer than what was actually heard.
        guard count >= Int(Self.sustainedSeconds / Self.windowSeconds), share >= Self.sustainedElevatedShare else { return }
        let typical = Self.percentile(pendingWindows, 0.5)
        guard typical - pendingReference > Self.sustainedRiseDB else { resetPending(); return }

        // Confirmed: the elevated stretch is the new background. Forget the quiet history so the floor follows it.
        let level = Self.percentile(pendingWindows, Self.floorPercentile)
        out.roomChange = RoomChange(startedAt: start, confirmedAt: t, deltaDB: typical - pendingReference)
        floorDB = level
        history = history.filter { $0.t >= start }
        lastFloorUpdate = t
        lastChangeConfirmed = t
        // The elevated stretch was the environment changing, not an event.
        aboveCount = 0; belowCount = 0; eventStart = nil
        resetPending()
    }

    // MARK: Events (separate from sleep/wake)

    private mutating func detectEvent(db: Float, floor: Float, at t: TimeInterval, into out: inout Output) {
        let over = db - floor
        guard let start = eventStart else {
            if over >= Self.eventOffsetDB {
                aboveCount += 1
                eventPeak = max(aboveCount == 1 ? -.infinity : eventPeak, over)
                if aboveCount >= Self.windowsToStartEvent {
                    eventStart = t - Double(Self.windowsToStartEvent - 1)
                    eventProvisional = isProvisional(at: eventStart ?? t)
                    belowCount = 0
                }
            } else {
                aboveCount = 0
            }
            return
        }
        eventPeak = max(eventPeak, over)
        // A stretch that stays loud for a long time is reported once, as a single grouped event, when it ends (it is
        // dropped instead if it turns out to be a confirmed room change, see `confirmSustainedChange`).
        if over < Self.eventEndOffsetDB {
            belowCount += 1
            if belowCount >= Self.windowsToEndEvent {
                // An over-long stretch that was never confirmed as a room change was still real loud sound: report it
                // once, as a single grouped event, not as a stream of repeats.
                let end = t - Double(Self.windowsToEndEvent)
                out.events.append(Event(start: start, end: end, peakOverFloorDB: eventPeak,
                                        severity: Self.severity(eventPeak), provisional: eventProvisional))
                aboveCount = 0; belowCount = 0; eventStart = nil
            }
        } else {
            belowCount = 0
        }
    }

    static func severity(_ overFloorDB: Float) -> Severity {
        if overFloorDB >= veryLoudOffsetDB { return .veryLoud }
        if overFloorDB >= loudOffsetDB { return .loud }
        return .event
    }
}

extension SleepNoiseTracker.Event {
    /// How much an event counts as evidence that a person moved.
    enum Evidence: Equatable { case none, uncertain, movement }

    /// An event must reach at least this far above the noise floor to count as movement. That keeps the sleep
    /// estimate's meaning close to the earlier detector (jumps of about 10 dB). The 6 dB event threshold only grades
    /// sound events; it is not wake evidence.
    static let movementOverFloorDB: Float = 10

    /// - Snoring at the same time: not movement (snoring is not tossing and turning).
    /// - Below `movementOverFloorDB`: a sound event only.
    /// - Began while the floor was still provisional (first 3 minutes of recording): phone placement and setup
    ///   sounds cannot be attributed to the sleeper, so the event is kept but only as weak, uncertain evidence.
    /// - Otherwise: movement.
    func evidence(snoreNearby: Bool) -> Evidence {
        if snoreNearby || peakOverFloorDB < Self.movementOverFloorDB { return .none }
        return provisional ? .uncertain : .movement
    }
}
