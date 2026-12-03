import XCTest

/// The row "Erinnerungen" in the detail sheet of an event or time block and the page behind it (plan KE1b). The page writes the
/// alarms once when it is left; the row then shows the short form of what the calendar holds.
final class EventReminderUITests: UITestCase {
    // A new time block starts at the next full hour of "now": a fixed morning time keeps the tests independent of the hour of the run.
    override var extraLaunchArguments: [String] {
        let largeText = name.contains("LargestText") ? ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] : []
        return AuditAllowlist.fixedClockArguments + largeText
    }

    /// The row of the detail sheet; its label is "Erinnerungen, <short form>".
    private var reminderRow: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Erinnerungen")).firstMatch
    }

    /// Opens the detail sheet of the demo appointment "Sprechstunde" from the day view.
    private func openSprechstunde(file: StaticString = #filePath, line: UInt = #line) {
        waitFor("Sprechstunde")
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sprechstunde")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: Self.timeout), "The appointment is not in the day", file: file, line: line)
        entry.tap()
        XCTAssertTrue(reminderRow.waitForExistence(timeout: Self.timeout), "The row \"Erinnerungen\" is missing", file: file, line: line)
    }

    private func closeSheet() {
        tapButton("Fertig")
        waitUntilGone(app.buttons["Fertig"].firstMatch)
    }

    /// Back from the page to the detail sheet.
    private func leavePage(file: StaticString = #filePath, line: UInt = #line) {
        let back = app.navigationBars["Erinnerungen"].buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: Self.timeout), "The page has no back button", file: file, line: line)
        back.tap()
        waitUntilGone(app.navigationBars["Erinnerungen"])
    }

    func testEventRowOpensThePageAndStoresAChoice() {
        openSprechstunde()
        XCTAssertTrue(reminderRow.label.hasSuffix("Keine"), "A new appointment should show no reminder: \(reminderRow.label)")
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].waitForExistence(timeout: Self.timeout), "The page did not open")
        tapButton("15 Minuten vorher")
        XCTAssertTrue(app.buttons["15 Minuten vorher"].firstMatch.isSelected, "The choice is not marked as selected")
        leavePage()
        eventually("The row does not show the stored choice") { self.reminderRow.label.hasSuffix("15 Minuten vorher") }

        // Closing and opening the sheet again reads the alarm from the calendar.
        closeSheet()
        openSprechstunde()
        eventually("The stored alarm is gone after reopening") { self.reminderRow.label.hasSuffix("15 Minuten vorher") }
    }

    func testOwnDistanceKeepsThePageOpenAndIsStoredOnce() {
        openSprechstunde()
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].waitForExistence(timeout: Self.timeout))
        tapButton("Eigene …")
        XCTAssertTrue(app.navigationBars["Eigene Erinnerung"].waitForExistence(timeout: Self.timeout), "The page for an own distance did not open")
        // The picker starts at "1 Stunde".
        tapButton("Hinzufügen")
        // Back on the selection page, the row of the new distance is selected; the detail sheet is not yet changed.
        XCTAssertTrue(app.navigationBars["Erinnerungen"].waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["1 Stunde vorher"].firstMatch.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["1 Stunde vorher"].firstMatch.isSelected, "The new distance is not selected")
        leavePage()
        eventually("The row does not show the own distance") { self.reminderRow.label.hasSuffix("1 Stunde vorher") }
    }

    /// A reminder at a time of day is stored as a distance to the start (KE6b): "1 Tag vorher um 18:00" for the appointment at 15:00
    /// is 21 hours, and the preview says so in text.
    func testPreviewNamesTheStoredDistanceForATimeOfDay() {
        openSprechstunde()
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].waitForExistence(timeout: Self.timeout))
        tapButton("Eigene …")
        XCTAssertTrue(app.navigationBars["Eigene Erinnerung"].waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Der Kalender speichert")).firstMatch.exists,
                       "A distance before has no note")
        selectSegment("Zu einer Uhrzeit")
        let note = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Der Kalender speichert das als „21 Stunden vorher“")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: Self.timeout), "The preview does not name the stored distance")
        XCTAssertTrue(app.buttons["Hinzufügen"].firstMatch.isEnabled)
    }

    func testOpeningAndLeavingThePageChangesNothing() {
        openSprechstunde()
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].waitForExistence(timeout: Self.timeout))
        leavePage()
        XCTAssertTrue(reminderRow.label.hasSuffix("Keine"), "Leaving the page without a tap changed the row: \(reminderRow.label)")
        XCTAssertFalse(app.buttons["Nur diesen Termin"].exists, "A question for the reach appeared without a change")
    }

    /// Aufgaben › "Literatur sichten" › editor › "Zeitblock hinzufügen" › "Sichern", then back to "Planen" (as in PlanUITests).
    private func addTimeBlockToTheLiteratureTask(file: StaticString = #filePath, line: UInt = #line) {
        tab("Aufgaben", file: file, line: line)
        let task = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Literatur sichten")]
        XCTAssertTrue(task.waitForExistence(timeout: Self.timeout), "The task row is missing", file: file, line: line)
        dragPage(towardsTop: false)
        let save = app.buttons["Sichern"].firstMatch
        var attempts = 0
        while !save.exists && attempts < 3 {
            if !task.isHittable { dragPage(towardsTop: false) }
            if task.isHittable { task.tap() }
            _ = save.waitForExistence(timeout: Self.timeout / 2)
            attempts += 1
        }
        XCTAssertTrue(save.exists, "The task editor did not open", file: file, line: line)
        let addBlock = app.buttons["Zeitblock hinzufügen"].firstMatch
        scrollTo(addBlock, file: file, line: line)
        addBlock.tap()
        tapButton("Sichern", file: file, line: line)
        tab("Planen", file: file, line: line)
    }

    func testTimeBlockHasTheSameRow() {
        waitFor("Sprechstunde")
        addTimeBlockToTheLiteratureTask()
        let block = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Literatur sichten, ")).firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: Self.timeout), "The time block is not in the day")
        block.tap()
        XCTAssertTrue(app.navigationBars["Zeitblock"].waitForExistence(timeout: Self.timeout), "The sheet is not the sheet of a time block")
        XCTAssertTrue(reminderRow.waitForExistence(timeout: Self.timeout), "The time block has no row \"Erinnerungen\"")
        XCTAssertTrue(reminderRow.label.hasSuffix("Keine"))
    }

    private func auditPage(prefix: String, types: XCUIAccessibilityAuditType) throws {
        openSprechstunde()
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].waitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: prefix + "Termin › Erinnerungen", for: types)
    }

    func testAuditEventReminderPage() throws {
        try auditPage(prefix: "", types: .all)
    }

    func testAuditEventReminderPageLargestTextAndDark() throws {
        try auditPage(prefix: "AX5/dark ", types: [.textClipped, .contrast])
    }
}
