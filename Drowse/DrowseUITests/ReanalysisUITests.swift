import XCTest

/// Opens the latest saved night from the history, runs "Reanalyse saved night" twice and reads the result. The saved
/// nights must already exist in the app's container (the test does not create them).
final class ReanalysisUITests: XCTestCase {
    func testSavedNightReanalysisOpensAndRepeatsWithoutDuplicating() {
        let app = XCUIApplication()
        app.launchArguments += ["-drowse.onboarded", "YES", "-fakeSession", "5"]
        app.launch()

        let link = app.buttons["reanalyseLink"]
        XCTAssertTrue(link.waitForExistence(timeout: 15), "report with the reanalysis link must open")
        while !link.isHittable { app.swipeUp() }
        link.tap()

        XCTAssertTrue(app.staticTexts["reanalysisBadge"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["reanalysisBadge"].label, "Experimental — unvalidated")
        let button = app.buttons["reanalyseButton"]
        XCTAssertTrue(button.exists)
        button.tap()
        XCTAssertTrue(app.descendants(matching: .any)["reanalysisNote"].waitForExistence(timeout: 5))
        let first = app.descendants(matching: .any)["reanalysisNote"].label
        XCTAssertTrue(first.hasPrefix("Saved as version"), first)
        XCTAssertTrue(app.descendants(matching: .any)["reanalysisTotals"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.lifetime = .keepAlways; shot.name = "reanalysis-top"; add(shot)
        print("TOTALS: \(app.descendants(matching: .any)["reanalysisTotals"].label)")

        button.tap()
        let again = app.descendants(matching: .any)["reanalysisNote"].label
        XCTAssertTrue(again.hasPrefix("Same result as version"), again)
        print("NOTES: \(first) | \(again)")
        for _ in 0..<3 { app.swipeUp() }
        let shot2 = XCTAttachment(screenshot: app.screenshot()); shot2.lifetime = .keepAlways; shot2.name = "reanalysis-bottom"; add(shot2)
        XCTAssertTrue(app.staticTexts["Experimental — unvalidated"].exists || app.staticTexts["reanalysisBadge"].exists)
    }
}
