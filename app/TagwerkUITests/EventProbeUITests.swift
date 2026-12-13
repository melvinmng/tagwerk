import XCTest

/// The event probe ("Terminprobe") and the event form it hangs on (plan 2026-12-12-event-probe, strand S3). Every test starts the
/// app on the morning clock (9:30), so the demo data looks the same at every hour of the run.
final class EventProbeUITests: UITestCase {
    override var extraLaunchArguments: [String] { AuditAllowlist.fixedClockArguments }

    /// Opens the form "Neuer Termin" from the plan tab.
    private func openNewEventForm(file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons["Neuer Termin"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: Self.timeout), "The button for a new event is missing", file: file, line: line)
        button.tap()
        XCTAssertTrue(app.textFields["Titel"].waitForExistence(timeout: Self.timeout), "The event form did not open", file: file, line: line)
    }

    private func type(_ text: String, into field: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout), "\(field) is missing", file: file, line: line)
        field.tap()
        field.typeText(text)
    }

    // MARK: Field "Ort" (TP-E12a)

    func testNewEventKeepsItsLocation() {
        let title = "Ortprobe"
        let location = "Praxis Weber"
        openNewEventForm()
        type(title, into: app.textFields["Titel"])
        type(location, into: app.textFields[AccessibilityID.EventEdit.location])
        tapButton("Sichern")
        waitUntilGone(app.textFields["Titel"])
        // The event is in the day; its detail sheet leads to the form.
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: Self.timeout), "The new event is not in the day")
        entry.tap()
        tapButton("Bearbeiten …")
        let field = app.textFields[AccessibilityID.EventEdit.location]
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout), "The field Ort is missing in the form of the saved event")
        XCTAssertEqual(field.value as? String, location, "The location was not kept")
    }
}
