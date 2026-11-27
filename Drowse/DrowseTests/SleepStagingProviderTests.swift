import XCTest
@testable import Drowse

/// Provider lifecycle (initialise, fail, finish, reject foreign output) against a fake provider. The fake returns
/// canned predictions; nothing here exercises a real model.
@MainActor
final class SleepStagingProviderTests: XCTestCase {
    private final class FakeProvider: SleepStagingProvider, @unchecked Sendable {
        let identity = StagingProviderIdentity(id: "fake", displayName: "Fake", modelVersion: "0")
        var available: StagingAvailability = .available
        var beginError: Error?
        var finishResult: Result<[SleepStagePrediction], Error> = .success([])
        private(set) var began: (UUID, Date)?
        private(set) var finishedAt: Date?

        func availability() async -> StagingAvailability { available }
        func begin(sessionID: UUID, at start: Date) async throws {
            if let beginError { throw beginError }
            began = (sessionID, start)
        }
        func finish(sessionID: UUID, at end: Date) async throws -> [SleepStagePrediction] {
            finishedAt = end
            return try finishResult.get()
        }
    }

    private struct Boom: Error {}

    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func prediction(from: Double, to: Double, _ stage: SleepStage, provider: String = "fake") -> SleepStagePrediction {
        SleepStagePrediction(start: t0.addingTimeInterval(from), end: t0.addingTimeInterval(to), stage: stage, providerID: provider,
                             modelVersion: "0", probabilities: nil, inputQuality: .notReported, issuedAt: t0.addingTimeInterval(to))
    }

    func testUnavailableProviderNeverStarts() async {
        let p = FakeProvider()
        p.available = .unavailable(.notAuthorized)
        let outcome = await SleepStagingRun.start(p, sessionID: UUID(), at: t0)
        XCTAssertEqual(outcome, .unavailable(.notAuthorized))
        XCTAssertNil(p.began)
    }

    func testStartPassesTheSessionAndStartTime() async {
        let p = FakeProvider()
        let id = UUID()
        let outcome = await SleepStagingRun.start(p, sessionID: id, at: t0)
        XCTAssertEqual(outcome, .running)
        XCTAssertEqual(p.began?.0, id)
        XCTAssertEqual(p.began?.1, t0)
    }

    func testAProviderThatFailsToStartLeavesStagesUnavailable() async {
        let p = FakeProvider()
        p.beginError = Boom()
        let outcome = await SleepStagingRun.start(p, sessionID: UUID(), at: t0)
        XCTAssertEqual(outcome, .unavailable(.providerFailed))
    }

    func testFinishedSessionBecomesARecordWithTheProviderIdentity() async {
        let p = FakeProvider()
        p.finishResult = .success([prediction(from: 0, to: 30, .light), prediction(from: 30, to: 60, .deep)])
        let end = t0.addingTimeInterval(3600)
        let record = await SleepStagingRun.collect(p, sessionID: UUID(), end: end)
        XCTAssertEqual(p.finishedAt, end)
        XCTAssertEqual(record.provider, p.identity)
        XCTAssertEqual(record.predictions.count, 2)
        XCTAssertNil(record.unavailableReason)
    }

    func testAProviderFailureAtTheEndLeavesStagesUnavailableWithAReason() async {
        let p = FakeProvider()
        p.finishResult = .failure(Boom())
        let record = await SleepStagingRun.collect(p, sessionID: UUID(), end: t0)
        XCTAssertFalse(record.hasPredictions)
        XCTAssertEqual(record.unavailableReason, .providerFailed)
    }

    func testOutputTaggedWithAnotherProviderIsRejected() async {
        let p = FakeProvider()
        p.finishResult = .success([prediction(from: 0, to: 30, .deep, provider: "someone.else")])
        let record = await SleepStagingRun.collect(p, sessionID: UUID(), end: t0)
        XCTAssertFalse(record.hasPredictions)
        XCTAssertEqual(record.rejectedPredictions, 1)
    }

    func testTheShippedProviderNeverPredicts() async {
        let p = SleepStagingProviders.current
        let outcome = await SleepStagingRun.start(p, sessionID: UUID(), at: t0)
        XCTAssertEqual(outcome, .unavailable(.noProviderConfigured))
        let record = await SleepStagingRun.collect(p, sessionID: UUID(), end: t0)
        XCTAssertFalse(record.hasPredictions)
    }
}
