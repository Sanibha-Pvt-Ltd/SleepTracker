import XCTest

/// On-device verification of the observation prototype (run on the connected iPhone, debug build):
///  1. a short real tracking session that goes to the background for a minute, then the debug observation report;
///  2. the "Record next night's audio for evaluation" toggle, then a second short session that should record audio.
/// The reports are printed between REPORTn-BEGIN/END markers so the measured values can be read from the test log.
/// Real microphone and accelerometer, real room: the content of the decisions is not asserted, only that they exist.
final class ObservationDeviceTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-debugMinimumMinutes", "1", "-drowse.onboarded", "YES"]
    }

    private func allowMicrophoneIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Allow", "OK"] where springboard.buttons[label].waitForExistence(timeout: 2) {
            springboard.buttons[label].tap()
        }
    }

    private func startTracking() {
        app.tabBars.buttons["Sleep"].tap()
        if app.buttons["Decide Later"].waitForExistence(timeout: 2) { app.buttons["Decide Later"].tap() }
        let start = app.buttons["Start Sleep Tracking"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "Start button not found")
        start.tap()
        allowMicrophoneIfAsked()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 15), "Sleep mode did not open")
    }

    private func backgroundFor(_ seconds: UInt32) {
        XCUIDevice.shared.press(.home)
        sleep(seconds)
        app.activate()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 15), "Tracking did not survive the background")
    }

    private func stopAndReadReport() -> String {
        app.buttons["Stop"].tap()
        let link = app.buttons["observationDebugLink"]
        XCTAssertTrue(link.waitForExistence(timeout: 20), "Report or debug link did not appear (night not saved?)")
        link.tap()
        let text = app.staticTexts["observationReportText"]
        XCTAssertTrue(text.waitForExistence(timeout: 15), "Observation report did not render")
        return text.label
    }

    private func setToggle(_ id: String, on: Bool) {
        let toggle = app.switches[id]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if (toggle.value as? String == "1") != on { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        XCTAssertEqual(toggle.value as? String, on ? "1" : "0")
    }

    private func backToSleepRoot() {
        for _ in 0..<2 where app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
    }

    func testObservationPrototypeOnDevice() {
        app.launch()

        // Session 1: 2.5 min foreground, 1 min background, 20 s foreground.
        startTracking()
        sleep(150)
        backgroundFor(60)
        sleep(20)
        let report1 = stopAndReadReport()
        print("REPORT1-BEGIN\n\(report1)\nREPORT1-END")
        XCTAssertTrue(report1.contains("DROWSE OBSERVATION REPORT"))
        XCTAssertTrue(report1.contains("PER MINUTE"))
        XCTAssertTrue(report1.contains("SLEEP STAGES ("))

        // Turn on evaluation recording through the UI, then record a second short session.
        setToggle("recordEvaluationToggle", on: true)
        backToSleepRoot()
        startTracking()
        sleep(120)
        backgroundFor(45)
        sleep(15)
        let report2 = stopAndReadReport()
        print("REPORT2-BEGIN\n\(report2)\nREPORT2-END")
        // leave the phone as it was: evaluation recording off until the user turns it on for the overnight test
        setToggle("recordEvaluationToggle", on: false)
    }
}
