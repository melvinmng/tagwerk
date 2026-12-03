import XCTest

/// The default reminders in the settings (plan KE3b): the row "Zeitblöcke" opens the selection directly, and both pages run through
/// the accessibility audit. Findings must be fixed or sit on `AuditAllowlist`.
class ReminderDefaultsScreensCase: UITestCase {
    /// Settings › Standard-Erinnerungen, reached over the settings search with a keyword of the page (so the keyword is covered too).
    func openReminderDefaults(file: StaticString = #filePath, line: UInt = #line) {
        tab("Einstellungen", file: file, line: line)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout), "The settings have no search field", file: file, line: line)
        field.tap()
        field.typeText("Zeitblöcke\n")
        let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Standard-Erinnerungen")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: Self.timeout), "The page is not among the hits for \"Zeitblöcke\"", file: file, line: line)
        hit.tap()
        XCTAssertTrue(app.navigationBars["Standard-Erinnerungen"].waitForExistence(timeout: Self.timeout),
                      "The default reminders did not open", file: file, line: line)
    }

    /// The row "Zeitblöcke" of the overview (its label also names the value, e.g. "Zeitblöcke, Keine").
    func timeBlocksRow(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Zeitblöcke")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "The row Zeitblöcke is missing", file: file, line: line)
        scrollTo(row, file: file, line: line)
        return row
    }
}

final class ReminderDefaultsUITests: ReminderDefaultsScreensCase {
    override var extraLaunchArguments: [String] { AuditAllowlist.fixedClockArguments }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    func testTimeBlocksRowOpensTheSelectionDirectly() {
        openReminderDefaults()
        let row = timeBlocksRow()
        XCTAssertTrue(row.label.contains("Keine"), "The default for time blocks does not start at Keine: \(row.label)")
        row.tap()
        // No page with two lists in between: the selection itself opens, with the title of the row.
        XCTAssertTrue(app.navigationBars["Zeitblöcke"].waitForExistence(timeout: Self.timeout), "The selection did not open directly")
        XCTAssertFalse(app.buttons["Mit Uhrzeit"].exists, "A page with two lists opened first")
        let atStart = app.buttons.matching(NSPredicate(format: "label == %@", "Zum Beginn")).firstMatch
        XCTAssertTrue(atStart.waitForExistence(timeout: Self.timeout), "The row \"Zum Beginn\" is missing")
        XCTAssertFalse(atStart.isSelected, "A reminder is selected before the first tap")
        atStart.tap()
        eventually("\"Zum Beginn\" is not marked as selected") { atStart.isSelected }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Standard-Erinnerungen"].waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(timeBlocksRow().label.contains("Zum Beginn"), "The overview does not show the choice")
    }

    func testAuditReminderDefaults() throws {
        openReminderDefaults()
        _ = timeBlocksRow()
        try audit("Einstellungen › Standard-Erinnerungen")
        timeBlocksRow().tap()
        XCTAssertTrue(app.navigationBars["Zeitblöcke"].waitForExistence(timeout: Self.timeout))
        try audit("Einstellungen › Standard-Erinnerungen › Zeitblöcke")
    }
}

/// The same pages in the largest text size (AX5) and dark mode: clipped text and contrast (the Dynamic Type check is left to the
/// default-size audit, see `AccessibilityAuditLargeTextUITests`). Nightly only, like the other AX5 variants of settings pages.
final class ReminderDefaultsLargeTextUITests: ReminderDefaultsScreensCase {
    override var extraLaunchArguments: [String] { ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + AuditAllowlist.fixedClockArguments }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: "AX5/dark " + screen, for: [.textClipped, .contrast])
    }

    func testAuditReminderDefaultsLargestTextAndDark() throws {
        openReminderDefaults()
        _ = timeBlocksRow()
        try audit("Einstellungen › Standard-Erinnerungen")
        timeBlocksRow().tap()
        XCTAssertTrue(app.navigationBars["Zeitblöcke"].waitForExistence(timeout: Self.timeout))
        try audit("Einstellungen › Standard-Erinnerungen › Zeitblöcke")
    }
}
