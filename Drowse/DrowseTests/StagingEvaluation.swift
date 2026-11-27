import Foundation
@testable import Drowse

/// Agreement between a provider's stage timeline and expert-scored labels for the same night, used by the evaluation
/// plan in docs/sleep-staging.md. Both sides are `SleepStageTimeline`s on the same start time, so epoch length does not
/// matter: everything is counted in seconds.
///
/// Only seconds where the reference has a stage take part. Seconds where the provider gave no stage (unavailable or
/// no data) are reported as lost coverage; they are never counted as a correct or a wrong stage.
struct StagingEvaluation {
    let stages = SleepStage.allCases
    /// `confusion[r][p]`: seconds the reference said `stages[r]` and the provider said `stages[p]`.
    private(set) var confusion: [[Int]]
    private(set) var referenceSeconds: [Int]
    private(set) var predictedSeconds: [Int]
    /// Reference-staged seconds for which the provider gave no stage.
    private(set) var providerUnavailableSeconds = 0
    private(set) var providerNoDataSeconds = 0

    init(reference: SleepStageTimeline, predicted: SleepStageTimeline) {
        let n = SleepStage.allCases.count
        confusion = Array(repeating: Array(repeating: 0, count: n), count: n)
        referenceSeconds = Array(repeating: 0, count: n)
        predictedSeconds = Array(repeating: 0, count: n)
        let total = min(reference.totalSeconds, predicted.totalSeconds)
        func index(_ kind: SleepStageTimeline.Kind) -> Int? {
            if case .stage(let s) = kind { return SleepStage.allCases.firstIndex(of: s) }
            return nil
        }
        func perSecond(_ t: SleepStageTimeline) -> [SleepStageTimeline.Kind] {
            t.segments.flatMap { Array(repeating: $0.kind, count: $0.seconds) }
        }
        let ref = perSecond(reference), pred = perSecond(predicted)
        for s in 0..<total {
            if let p = index(pred[s]) { predictedSeconds[p] += 1 }
            guard let r = index(ref[s]) else { continue }
            referenceSeconds[r] += 1
            if let p = index(pred[s]) {
                confusion[r][p] += 1
            } else if pred[s] == .noData {
                providerNoDataSeconds += 1
            } else {
                providerUnavailableSeconds += 1
            }
        }
    }

    var referenceStagedSeconds: Int { referenceSeconds.reduce(0, +) }
    var agreedSeconds: Int { stages.indices.reduce(0) { $0 + confusion[$1][$1] } }
    var comparedSeconds: Int { confusion.joined().reduce(0, +) }

    /// Share of reference-staged time for which the provider gave a stage.
    var usableCoverage: Double? {
        referenceStagedSeconds == 0 ? nil : Double(comparedSeconds) / Double(referenceStagedSeconds)
    }

    func recall(_ stage: SleepStage) -> Double? {
        guard let r = stages.firstIndex(of: stage) else { return nil }
        let row = confusion[r].reduce(0, +)
        return row == 0 ? nil : Double(confusion[r][r]) / Double(row)
    }

    func precision(_ stage: SleepStage) -> Double? {
        guard let p = stages.firstIndex(of: stage) else { return nil }
        let column = stages.indices.reduce(0) { $0 + confusion[$1][p] }
        return column == 0 ? nil : Double(confusion[p][p]) / Double(column)
    }

    /// Provider minus reference time in the stage, in seconds over the whole night (negative: under-estimates).
    func durationErrorSeconds(_ stage: SleepStage) -> Int {
        guard let i = stages.firstIndex(of: stage) else { return 0 }
        return predictedSeconds[i] - referenceSeconds[i]
    }

    /// Cohen's kappa over the compared seconds.
    var kappa: Double? {
        let n = Double(comparedSeconds)
        guard n > 0 else { return nil }
        let observed = Double(agreedSeconds) / n
        var expected = 0.0
        for i in stages.indices {
            let row = Double(confusion[i].reduce(0, +))
            let column = Double(stages.indices.reduce(0) { $0 + confusion[$1][i] })
            expected += (row / n) * (column / n)
        }
        return expected == 1 ? nil : (observed - expected) / (1 - expected)
    }
}
