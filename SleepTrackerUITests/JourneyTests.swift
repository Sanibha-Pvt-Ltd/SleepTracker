import XCTest

/// Walks the real UI. Debug launch arguments only choose the starting data; every step after that is a tap.
final class JourneyTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    private func tap(_ app: XCUIApplication, _ label: String, timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) {
        let b = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        if !b.waitForExistence(timeout: timeout) { print("HIERARCHY:\n" + app.debugDescription) }
        XCTAssertTrue(b.exists, "Missing button “\(label)”", file: file, line: line)
        if !b.isHittable { app.swipeUp() }
        b.tap()
    }

    private func see(_ app: XCUIApplication, _ text: String, timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) {
        let p = NSPredicate(format: "label CONTAINS[c] %@", text)
        let found = app.descendants(matching: .any).matching(p).firstMatch.waitForExistence(timeout: timeout)
        if !found { print("HIERARCHY:\n" + app.debugDescription) }
        XCTAssertTrue(found, "Missing text “\(text)”", file: file, line: line)
    }

    func testNewUserOnboardingToBaselineThenPersistence() {
        var app = launch(["-freshStart", "1"])
        tap(app, "Get started")
        // Frustration
        let option = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'fall asleep'")).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 8)); option.tap()
        tap(app, "Continue")
        // Source: manual, no Health or microphone prompts
        tap(app, "Log nights manually")
        // Baseline step must be honest about having no history
        see(app, "Not enough recent nights")
        tap(app, "Continue")
        // Suggestion with reasons, then plan
        see(app, "Why this is suggested")
        tap(app, "Continue with")
        tap(app, "Start baseline collection")
        see(app, "Your first complete experiment is free")
        tap(app, "Continue to Tonight")
        // Tonight now shows baseline collection, not an experiment
        see(app, "baseline")
        // Journal: log a night
        app.buttons["tab-journal"].tap()
        tap(app, "Log a night")
        tap(app, "Save")
        see(app, "Morning of")
        // Relaunch without resetting: the night and onboarding state persist
        app.terminate()
        app = launch()
        XCTAssertFalse(app.buttons["Get started"].waitForExistence(timeout: 3), "Onboarding must not repeat")
        app.buttons["tab-journal"].tap()
        see(app, "Morning of")
    }

    func testActiveExperimentCheckInPauseResumeAndPersistence() {
        var app = launch(["-scenario", "inProgress"])
        see(app, "A small change for tonight")
        see(app, "earlier caffeine cutoff")
        see(app, "Night 3 of 7")
        // One dominant action: check in, answer, done
        tap(app, "Check in")
        tap(app, "Yes")
        tap(app, "Done")
        see(app, "Checked in")
        // Pause keeps history and shows a paused state, resume returns to tonight's action
        tap(app, "Pause experiment")
        see(app, "Paused")
        tap(app, "Resume tonight")
        see(app, "earlier caffeine cutoff")
        // Relaunch without a scenario: the answer is still there
        app.terminate()
        app = launch()
        see(app, "Night 3 of 7")
        see(app, "Checked in")
    }

    func testCompletedExperimentResultDecisionAndNextSuggestion() {
        let app = launch(["-scenario", "completed"])
        tap(app, "See your result")
        // Trustworthy result: sample sizes, caveat, separate restfulness
        see(app, "Other changes could also explain the difference.")
        see(app, "usable night")
        see(app, "Baseline")
        see(app, "rested")
        // Choose what happens next
        tap(app, "Continue this routine")
        see(app, "Your decision")
        see(app, "Why this fits")
        // Insights shows the finished experiments by category with their sample sizes
        app.buttons["tab-insights"].tap()
        see(app, "Promising patterns")
        see(app, "Unclear results")
        see(app, "Before:")
    }

    func testJournalRejectsSecondRecordForSameMorning() {
        let app = launch(["-scenario", "completed"])
        app.buttons["tab-journal"].tap()
        // Today's morning already has a record, so the primary action opens it for correction instead of adding another
        tap(app, "Edit this morning")
        see(app, "Correct")
    }
}
