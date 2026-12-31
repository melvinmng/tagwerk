import XCTest

/// The default reminders in the settings (plan KE3b): the row "Zeitblöcke" opens the selection directly, and both pages run through
/// the accessibility audit. Findings must be fixed or sit on `AuditAllowlist`.
class ReminderDefaultsScreensCase: UITestCase {
    /// Settings › Standard-Erinnerungen, reached over the settings search with a keyword of the page (so the keyword is covered too).
    func openReminderDefaults(file: StaticString = #filePath, line: UInt = #line) {
        tab("Einstellungen", file: file, line: line)
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "The settings have no search field", file: file, line: line)
        field.tap()
        field.typeText("Zeitblöcke\n")
        let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Standard-Erinnerungen")).firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout), "The page is not among the hits for \"Zeitblöcke\"", file: file, line: line)
        hit.tap()
        XCTAssertTrue(app.navigationBars["Standard-Erinnerungen"].fastWaitForExistence(timeout: Self.timeout),
                      "The default reminders did not open", file: file, line: line)
    }

    /// The row "Zeitblöcke" of the overview (its label also names the value, e.g. "Zeitblöcke, Keine").
    func timeBlocksRow(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Zeitblöcke")).firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "The row Zeitblöcke is missing", file: file, line: line)
        scrollTo(row, file: file, line: line)
        return row
    }

    /// Time blocks go straight to a reminder list. Calendar events also have the timed/all-day choice and a restore section.
    func inspectEventDefaults(prefix: String) throws {
        app.navigationBars["Zeitblöcke"].buttons.firstMatch.tap()
        guard app.navigationBars["Standard-Erinnerungen"].fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("Could not return from the time block reminders")
        }
        onScreen(label: "Kalendertermine.*", matching: true).tap()
        guard app.navigationBars["Kalendertermine"].fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("Missing the event default reminder page")
        }
        _ = onScreen(label: "Mit Uhrzeit.*", matching: true)
        let path = prefix + "Einstellungen › Standard-Erinnerungen › Kalendertermine"
        try AuditAllowlist.audit(app, screen: path, for: [.textClipped, .contrast])
        onScreen(label: "Ganztägig.*", matching: true).tap()
        guard app.navigationBars["Erinnerungen"].fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("Missing the all-day reminder list")
        }
        try AuditAllowlist.audit(app, screen: path + " › Ganztägig", for: [.textClipped, .contrast])
        let custom = app.buttons["Eigene …"].firstMatch
        scrollTo(custom)
        custom.tap()
        guard app.navigationBars["Eigene Erinnerung"].fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("Missing the custom all-day reminder editor")
        }
        XCTAssertTrue(app.navigationBars.buttons["Hinzufügen"].firstMatch.isHittable)
        try AuditAllowlist.audit(app, screen: path + " › Eigene Erinnerung", for: [.textClipped, .contrast])
    }
}

final class ReminderDefaultsUITests: ReminderDefaultsScreensCase {
    // The audit uses the clock of every audit; planning a block needs a plain morning (the next block starts at 10:00 on a working day).
    override var extraLaunchArguments: [String] { name.contains("Audit") ? AuditAllowlist.fixedClockArguments : Self.morningClockArguments }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    func testCustomDefaultShowsARelativePreviewWithoutAnEvent() {
        openReminderDefaults()
        timeBlocksRow().tap()
        let custom = app.buttons["Eigene …"].firstMatch
        scrollTo(custom)
        custom.tap()
        XCTAssertTrue(app.navigationBars["Eigene Erinnerung"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["1 Stunde vorher"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts[AccessibilityID.EventReminders.fireDatePreview].exists)
        XCTAssertFalse(app.staticTexts["Der Hinweis liegt in der Vergangenheit."].exists)
    }

    func testTimeBlocksRowOpensTheSelectionDirectly() {
        openReminderDefaults()
        let row = timeBlocksRow()
        XCTAssertTrue(row.label.contains("Keine"), "The default for time blocks does not start at Keine: \(row.label)")
        row.tap()
        // No page with two lists in between: the selection itself opens, with the title of the row.
        XCTAssertTrue(app.navigationBars["Zeitblöcke"].fastWaitForExistence(timeout: Self.timeout), "The selection did not open directly")
        XCTAssertFalse(app.buttons["Mit Uhrzeit"].exists, "A page with two lists opened first")
        let atStart = app.buttons.matching(NSPredicate(format: "label == %@", "Zum Beginn")).firstMatch
        XCTAssertTrue(atStart.fastWaitForExistence(timeout: Self.timeout), "The row \"Zum Beginn\" is missing")
        XCTAssertFalse(atStart.isSelected, "A reminder is selected before the first tap")
        atStart.tap()
        eventually("\"Zum Beginn\" is not marked as selected") { atStart.isSelected }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Standard-Erinnerungen"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(timeBlocksRow().label.contains("Zum Beginn"), "The overview does not show the choice")
    }

    func testOverviewShowsBothEventDefaultsAfterEditing() {
        openReminderDefaults()
        let eventRow = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Kalendertermine")).firstMatch
        XCTAssertTrue(eventRow.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(eventRow.label.contains("Mit Uhrzeit"))
        XCTAssertTrue(eventRow.label.contains("Ganztägig"))
        eventRow.tap()

        XCTAssertTrue(app.navigationBars["Kalendertermine"].fastWaitForExistence(timeout: Self.timeout))
        onScreen(label: "Mit Uhrzeit.*", matching: true).tap()
        let atStart = app.buttons["Zum Beginn"].firstMatch
        XCTAssertTrue(atStart.fastWaitForExistence(timeout: Self.timeout))
        atStart.tap()
        eventually("The timed default did not become selected") { atStart.isSelected }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Kalendertermine"].fastWaitForExistence(timeout: Self.timeout))
        onScreen(label: "Ganztägig.*", matching: true).tap()
        let sameDay = app.buttons["Am Tag selbst"].firstMatch
        XCTAssertTrue(sameDay.fastWaitForExistence(timeout: Self.timeout))
        sameDay.tap()
        eventually("The all-day default did not become selected") { sameDay.isSelected }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Kalendertermine"].fastWaitForExistence(timeout: Self.timeout))
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(app.navigationBars["Standard-Erinnerungen"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(eventRow.fastWaitForExistence(timeout: Self.timeout))
        let label = eventRow.label
        XCTAssertTrue(label.contains("Mit Uhrzeit"), label)
        XCTAssertTrue(label.contains("Zum Beginn"), label)
        XCTAssertTrue(label.contains("Ganztägig"), label)
        XCTAssertTrue(label.contains("Am Tag selbst"), label)
        let taskRow = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lokale Aufgaben")).firstMatch
        scrollTo(taskRow)
        XCTAssertTrue(taskRow.label.contains("Ohne Uhrzeit"), taskRow.label)
    }

    /// Aufgaben › "Literatur sichten" › editor › "Zeitblock hinzufügen" › "Sichern", then "Planen" (see `PlanUITests`, from which this
    /// is taken: the row lies at the edge of the tab bar, so the tap is retried when the editor did not open).
    private func addTimeBlockToTheLiteratureTask(file: StaticString = #filePath, line: UInt = #line) {
        tab("Aufgaben", file: file, line: line)
        let task = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Literatur sichten")]
        XCTAssertTrue(task.fastWaitForExistence(timeout: Self.timeout), "The task row is missing", file: file, line: line)
        dragPage(towardsTop: false)
        let save = app.buttons["Sichern"].firstMatch
        var attempts = 0
        while !save.exists && attempts < 3 {
            if !task.isHittable { dragPage(towardsTop: false) }
            if task.isHittable { task.tap() }
            _ = save.fastWaitForExistence(timeout: Self.timeout / 2)
            attempts += 1
        }
        XCTAssertTrue(save.exists, "The task editor did not open", file: file, line: line)
        let addBlock = app.buttons["Zeitblock hinzufügen"].firstMatch
        scrollTo(addBlock, file: file, line: line)
        addBlock.tap()
        tapButton("Sichern", file: file, line: line)
        tab("Planen", file: file, line: line)
    }

    /// The default for time blocks is set before the block is planned: the new block carries it. The way over "Bearbeiten …" keeps the
    /// test independent of the row "Erinnerungen" in the sheet of an entry (plan strand A).
    func testNewBlockCarriesTheDefault() {
        openReminderDefaults()
        timeBlocksRow().tap()
        XCTAssertTrue(app.navigationBars["Zeitblöcke"].fastWaitForExistence(timeout: Self.timeout))
        let atStart = app.buttons.matching(NSPredicate(format: "label == %@", "Zum Beginn")).firstMatch
        XCTAssertTrue(atStart.fastWaitForExistence(timeout: Self.timeout), "The row \"Zum Beginn\" is missing")
        atStart.tap()
        eventually("\"Zum Beginn\" is not marked as selected") { atStart.isSelected }
        // No way back to the overview first: the choice is written on the page itself (a covered page does not update, so it was lost
        // when the user left the page by the tab bar).
        addTimeBlockToTheLiteratureTask()
        let block = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Literatur sichten, ")).firstMatch
        XCTAssertTrue(block.fastWaitForExistence(timeout: Self.timeout), "The time block is not in the day")
        block.tap()
        XCTAssertTrue(app.navigationBars["Zeitblock"].fastWaitForExistence(timeout: Self.timeout), "The sheet of the block did not open")
        // The sheet opens at the medium height: the action rows lie below the fold.
        let edit = app.buttons["Bearbeiten …"].firstMatch
        scrollClearOfNotice(edit, inHalfSheet: true)
        edit.tap()
        XCTAssertTrue(app.textFields[AccessibilityID.EventEdit.title].fastWaitForExistence(timeout: Self.timeout))
        scrollTo(app.staticTexts["Hinweise im Kalender"].firstMatch)
        let atStartOfBlock = app.buttons.matching(NSPredicate(format: "label == %@", "Zum Beginn")).firstMatch
        scrollTo(atStartOfBlock)
        XCTAssertTrue(atStartOfBlock.isSelected, "The new block does not carry the default reminder \"Zum Beginn\"")
    }

    func testAuditReminderDefaults() throws {
        openReminderDefaults()
        _ = timeBlocksRow()
        try audit("Einstellungen › Standard-Erinnerungen")
        timeBlocksRow().tap()
        XCTAssertTrue(app.navigationBars["Zeitblöcke"].fastWaitForExistence(timeout: Self.timeout))
        try audit("Einstellungen › Standard-Erinnerungen › Zeitblöcke")
        try inspectEventDefaults(prefix: "")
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
        XCTAssertTrue(app.navigationBars["Zeitblöcke"].fastWaitForExistence(timeout: Self.timeout))
        try audit("Einstellungen › Standard-Erinnerungen › Zeitblöcke")
        try inspectEventDefaults(prefix: "AX5/dark ")
    }
}
