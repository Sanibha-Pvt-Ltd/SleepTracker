import Foundation

/// A night laid out second by second: no data, stage unavailable, or a predicted stage.
///
/// Aggregation is by timestamp. Every second of the night has exactly one state, so durations always add up to the
/// night's length whatever the providers' epoch length is, and a prediction delivered twice or revised later can
/// never be counted twice.
nonisolated struct SleepStageTimeline: Equatable, Sendable {
    enum Kind: Hashable, Sendable {
        /// Nothing usable was recorded (muted, interrupted, digital silence).
        case noData
        /// Audio was recorded but no provider predicted a stage for it.
        case unavailable
        case stage(SleepStage)

        var phase: SleepPhase {
            switch self {
            case .noData: .unknown
            case .unavailable: .unavailable
            case .stage(let s): s.phase
            }
        }
    }

    struct Segment: Equatable, Sendable {
        var kind: Kind
        /// Seconds since the start of the night; `endSecond` is exclusive.
        var startSecond: Int
        var endSecond: Int
        var seconds: Int { endSecond - startSecond }
    }

    private(set) var segments: [Segment]
    let totalSeconds: Int
    /// Predictions that were ignored because they were malformed.
    let ignoredPredictions: Int

    func seconds(of kind: Kind) -> Int { segments.filter { $0.kind == kind }.reduce(0) { $0 + $1.seconds } }

    var sleepSeconds: Int {
        seconds(of: .stage(.light)) + seconds(of: .stage(.deep)) + seconds(of: .stage(.rem))
    }

    /// Builds the timeline.
    ///
    /// - `minuteCovered[m]` is whether Drowse recorded usable audio in minute `m` since `start`. Minutes beyond the
    ///   array count as not covered. It decides between "no data" and "stage unavailable" where no prediction exists.
    /// - Predictions are placed by timestamp (rounded to whole seconds) and clipped to the night. Where predictions
    ///   overlap, the one with the later `issuedAt` wins (ties: the later `start`, then the later position in the
    ///   input), so a revised prediction replaces rather than adds. A prediction whose input quality reports no audio
    ///   is not placed. Malformed predictions are ignored and counted.
    static func build(start: Date, end: Date, minuteCovered: [Bool], predictions: [SleepStagePrediction]) -> SleepStageTimeline {
        let total = max(0, Int(end.timeIntervalSince(start).rounded()))
        var cells = [UInt8](repeating: 0, count: total)      // 0 no data, 1 unavailable, 2... stage
        for s in 0..<total {
            let m = s / 60
            cells[s] = (m < minuteCovered.count && minuteCovered[m]) ? 1 : 0
        }

        let stages = SleepStage.allCases
        var ignored = 0
        let ordered = predictions.enumerated()
            .filter { _, p in
                if p.isWellFormed { return true }
                ignored += 1
                return false
            }
            .sorted { a, b in
                if a.element.issuedAt != b.element.issuedAt { return a.element.issuedAt < b.element.issuedAt }
                if a.element.start != b.element.start { return a.element.start < b.element.start }
                return a.offset < b.offset
            }
        for (_, p) in ordered where p.inputQuality.hasAudio {
            let lo = max(0, Int(p.start.timeIntervalSince(start).rounded()))
            let hi = min(total, Int(p.end.timeIntervalSince(start).rounded()))
            guard hi > lo, let code = stages.firstIndex(of: p.stage) else { continue }
            for s in lo..<hi { cells[s] = UInt8(2 + code) }
        }

        func kind(_ code: UInt8) -> Kind {
            switch code {
            case 0: .noData
            case 1: .unavailable
            default: .stage(stages[Int(code) - 2])
            }
        }
        var segments: [Segment] = []
        var s = 0
        while s < total {
            var e = s
            while e < total, cells[e] == cells[s] { e += 1 }
            segments.append(Segment(kind: kind(cells[s]), startSecond: s, endSecond: e))
            s = e
        }
        return SleepStageTimeline(segments: segments, totalSeconds: total, ignoredPredictions: ignored)
    }

    /// One state per whole minute for charts and totals: the state that covers most of the minute's seconds; on a tie,
    /// the one at the end of the minute. The last minute may be partial.
    func minuteKinds() -> [Kind] {
        let minutes = (totalSeconds + 59) / 60
        guard minutes > 0 else { return [] }
        var out: [Kind] = []
        out.reserveCapacity(minutes)
        var seg = 0
        for m in 0..<minutes {
            let lo = m * 60, hi = min(totalSeconds, lo + 60)
            while seg > 0, segments[seg].startSecond > lo { seg -= 1 }
            while segments[seg].endSecond <= lo { seg += 1 }
            var tally: [(kind: Kind, seconds: Int)] = []
            var i = seg
            while i < segments.count, segments[i].startSecond < hi {
                let overlap = min(hi, segments[i].endSecond) - max(lo, segments[i].startSecond)
                tally.append((segments[i].kind, overlap))
                i += 1
            }
            // `>=` so a later kind wins a tie.
            out.append(tally.reduce(tally[0]) { $1.seconds >= $0.seconds ? $1 : $0 }.kind)
        }
        return out
    }
}
