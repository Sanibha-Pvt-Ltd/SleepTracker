import XCTest

/// Opens a saved night, reanalyses it from its stored measurements, then recomputes the breathing features from the
/// saved audio and reanalyses again. Needs the night and its EvaluationRecordings folder in the app's container.
final class RecomputeBreathingUITests: XCTestCase {
    private func run(prefix: String, label: String) {
        let app = XCUIApplication()
        app.launchArguments += ["-drowse.onboarded", "YES", "-fakeSession", "5", "-debugNightPrefix", prefix]
        app.launch()
        let link = app.buttons["reanalyseLink"]
        XCTAssertTrue(link.waitForExistence(timeout: 20))
        while !link.isHittable { app.swipeUp() }
        link.tap()

        let any = { (id: String) in app.descendants(matching: .any)[id] }
        XCTAssertTrue(any("reanalyseButton").waitForExistence(timeout: 10))
        any("reanalyseButton").tap()
        XCTAssertTrue(any("reanalysisTotals").waitForExistence(timeout: 10))
        print("\(label) BEFORE (stored measurements): \(any("reanalysisTotals").label)")

        let recompute = any("recomputeBreathingButton")
        XCTAssertTrue(recompute.waitForExistence(timeout: 5), "saved audio must be found for \(label)")
        recompute.tap()
        let done = NSPredicate(format: "label BEGINSWITH 'Breathing recomputed'")
        let note = any("reanalysisNote")
        expectation(for: done, evaluatedWith: note)
        waitForExpectations(timeout: 240)
        print("\(label) NOTE: \(note.label)")
        print("\(label) AFTER (recomputed from audio): \(any("reanalysisTotals").label)")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.lifetime = .keepAlways; shot.name = "\(label)-after-top"; add(shot)
        for _ in 0..<4 { app.swipeUp() }
        if any("recomputeSummary").exists { print("\(label) SUMMARY: \(any("recomputeSummary").label)") }
        let shot2 = XCTAttachment(screenshot: app.screenshot()); shot2.lifetime = .keepAlways; shot2.name = "\(label)-after-bottom"; add(shot2)
    }

    func testNight25Oct() { run(prefix: "43C898B1", label: "N25") }
    func testNight24Oct() { run(prefix: "D627FC22", label: "N24") }
}
