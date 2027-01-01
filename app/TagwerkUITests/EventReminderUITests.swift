import XCTest

/// The row "Erinnerungen" in the detail sheet of an event or time block and the page behind it (plan KE1b). The page writes the
/// alarms once when it is left; the row then shows the short form of what the calendar holds.
final class EventReminderUITests: UITestCase {
    // A new time block starts at the next full hour of "now": a fixed morning time keeps the tests independent of the hour of the run.
    override var extraLaunchArguments: [String] {
        let largeText = name.contains("LargestText") ? ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] : []
        // The demo calendar of the appointment "Sprechstunde" is writable; this argument makes the app treat it as read-only.
        let readOnly = name.contains("ReadOnly") ? ["-TagwerkUITestReadOnlyCalendar", "Demo Termine"] : []
        let clock = name.contains("PreviewNamesTheStoredDistance")
            ? ["-TagwerkUITestNow", "2027-01-01T09:30"]
            : AuditAllowlist.fixedClockArguments
        return clock + largeText + readOnly
    }

    /// The row of the detail sheet: the label is "Erinnerungen", the value the short form of the alarms.
    private var reminderRow: XCUIElement {
        app.descendants(matching: .any).matching(identifier: AccessibilityID.EventReminders.row).firstMatch
    }

    /// The short form the row shows ("Keine", "15 Minuten vorher").
    private var rowValue: String { reminderRow.value as? String ?? "" }

    /// The sheet opens half high and the list builds the row only when it comes near the screen: drag the sheet up until the row can be hit.
    private func revealReminderRow(file: StaticString = #filePath, line: UInt = #line) {
        revealEventReminderControl(reminderRow, file: file, line: line)
    }

    /// Opens the detail sheet of the demo appointment "Sprechstunde" from the day view.
    private func openSprechstunde(file: StaticString = #filePath, line: UInt = #line) {
        waitFor("Sprechstunde")
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sprechstunde")).firstMatch
        XCTAssertTrue(entry.fastWaitForExistence(timeout: Self.timeout), "The appointment is not in the day", file: file, line: line)
        entry.tap()
        XCTAssertTrue(app.buttons["Fertig"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The sheet did not open", file: file, line: line)
        revealReminderRow(file: file, line: line)
    }

    private func closeSheet() {
        tapButton("Fertig")
        waitUntilGone(app.buttons["Fertig"].firstMatch)
    }

    /// Back from the page to the detail sheet.
    private func leavePage(file: StaticString = #filePath, line: UInt = #line) {
        let back = app.navigationBars["Erinnerungen"].buttons.firstMatch
        XCTAssertTrue(back.fastWaitForExistence(timeout: Self.timeout), "The page has no back button", file: file, line: line)
        back.tap()
        waitUntilGone(app.navigationBars["Erinnerungen"])
    }

    /// "Eigene …" is the last row of the selection list; with seven presets it lies below the fold of the sheet and the list only
    /// builds it when it comes near the screen.
    private func openOwnReminder(file: StaticString = #filePath, line: UInt = #line) {
        let own = app.buttons["Eigene …"].firstMatch
        scrollTo(own, file: file, line: line)
        own.tap()
    }

    func testEventRowOpensThePageAndStoresAChoice() throws {
        openSprechstunde()
        XCTAssertEqual(rowValue, "Keine", "A new appointment should show no reminder")
        // The native picker and its visible label are siblings in the same form cell.
        let start = app.cells.containing(.staticText, identifier: "Beginn").firstMatch.datePickers.firstMatch
        let end = app.cells.containing(.staticText, identifier: "Ende").firstMatch.datePickers.firstMatch
        guard start.exists, end.exists else { return XCTFail("Missing start or end picker in the event sheet") }
        XCTAssertTrue((start.buttons.firstMatch.value as? String ?? "").contains("15:00"), "Wrong start for Sprechstunde")
        XCTAssertTrue((end.buttons.firstMatch.value as? String ?? "").contains("16:00"), "Wrong end for Sprechstunde")
        XCTAssertLessThanOrEqual(start.frame.maxY, end.frame.minY)
        try Self.exportLayout(app, screen: "Planen › Termindetails")
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].fastWaitForExistence(timeout: Self.timeout), "The page did not open")
        scrollTo(app.buttons["15 Minuten vorher"].firstMatch)
        tapButton("15 Minuten vorher")
        XCTAssertTrue(app.buttons["15 Minuten vorher"].firstMatch.isSelected, "The choice is not marked as selected")
        leavePage()
        eventually("The row does not show the stored choice") { self.rowValue == "15 Minuten vorher" }

        // Closing and opening the sheet again reads the alarm from the calendar.
        closeSheet()
        openSprechstunde()
        eventually("The stored alarm is gone after reopening") { self.rowValue == "15 Minuten vorher" }
    }

    func testOwnDistanceKeepsThePageOpenAndIsStoredOnce() throws {
        openSprechstunde()
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].fastWaitForExistence(timeout: Self.timeout))
        openOwnReminder()
        XCTAssertTrue(app.navigationBars["Eigene Erinnerung"].fastWaitForExistence(timeout: Self.timeout), "The page for an own distance did not open")
        try Self.exportLayout(app, screen: "Erinnerungen › Eigener Abstand")
        // The picker starts at "1 Stunde".
        tapButton("Hinzufügen")
        // Back on the selection page, the row of the new distance is selected; the detail sheet is not yet changed.
        XCTAssertTrue(app.navigationBars["Erinnerungen"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["1 Stunde vorher"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["1 Stunde vorher"].firstMatch.isSelected, "The new distance is not selected")
        leavePage()
        eventually("The row does not show the own distance") { self.rowValue == "1 Stunde vorher" }
    }

    /// The two modes show the actual date and time. The previous evening is 21 hours before this appointment and already past.
    func testPreviewNamesTheStoredDistanceForATimeOfDay() {
        openSprechstunde()
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].fastWaitForExistence(timeout: Self.timeout))
        openOwnReminder()
        XCTAssertTrue(app.navigationBars["Eigene Erinnerung"].fastWaitForExistence(timeout: Self.timeout))
        let preview = app.staticTexts[AccessibilityID.EventReminders.fireDatePreview]
        let pastWarning = app.staticTexts["Der Hinweis liegt in der Vergangenheit."]
        eventually("The one-hour offset should show 1 January at 14:00") {
            preview.exists && preview.label.contains("1. Jan. 2027") && preview.label.contains("14:00")
        }
        XCTAssertFalse(pastWarning.exists, "The same-day time is still in the future")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Der Kalender speichert")).firstMatch.exists,
                       "A distance before has no note")
        selectSegment("Zu einer Uhrzeit")
        eventually("The time-of-day offset should show 31 December at 18:00") {
            preview.exists && preview.label.contains("31. Dez. 2026") && preview.label.contains("18:00")
        }
        XCTAssertTrue(pastWarning.fastWaitForExistence(timeout: Self.timeout), "The previous evening should be marked as past")
        let note = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Der Kalender speichert das als „21 Stunden vorher“")).firstMatch
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout), "The preview does not name the stored distance")
        XCTAssertTrue(app.buttons["Hinzufügen"].firstMatch.isEnabled)
    }

    func testOpeningAndLeavingThePageChangesNothing() {
        openSprechstunde()
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].fastWaitForExistence(timeout: Self.timeout))
        leavePage()
        XCTAssertEqual(rowValue, "Keine", "Leaving the page without a tap changed the row")
        XCTAssertFalse(app.buttons["Nur diesen Termin"].exists, "A question for the reach appeared without a change")
    }

    private func openEventEditor() -> XCUIElement {
        openSprechstunde()
        let edit = app.buttons["Bearbeiten …"].firstMatch
        scrollClearOfNotice(edit, inHalfSheet: true)
        edit.tap()
        let editor = app.navigationBars["Termin bearbeiten"]
        XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
        return editor
    }

    func testEventEditorProtectsOnlyPendingReminderChanges() {
        let editor = openEventEditor()
        let reminder = app.buttons["15 Minuten vorher"].firstMatch
        scrollTo(reminder)
        XCTAssertFalse(reminder.isSelected)
        reminder.tap()
        eventually("The reminder was not selected") { reminder.isSelected }
        tapButton("Abbrechen")
        tapButton("Weiter bearbeiten")
        XCTAssertTrue(reminder.isSelected)
        reminder.tap()
        eventually("The reminder was not removed") { !reminder.isSelected }
        tapButton("Abbrechen")
        waitUntilGone(editor)
        closeSheet()
        openSprechstunde()
        XCTAssertEqual(rowValue, "Keine")
    }

    func testSwitchingEditorsRequiresConsentToDiscardLocalChanges() {
        let editor = openEventEditor()
        let allDay = app.switches[AccessibilityID.EventEdit.allDay].firstMatch
        setSwitchByDragging(allDay, to: true)
        eventually("The event did not switch to all-day") { allDay.value as? String == "1" }
        let systemEditor = app.buttons["Wiederholung und Teilnehmende …"].firstMatch
        scrollTo(systemEditor)
        systemEditor.tap()
        XCTAssertTrue(app.buttons["Verwerfen und Apple-Editor öffnen"].fastWaitForExistence(timeout: Self.timeout))
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(allDay.value as? String, "1")
        tapButton("Abbrechen")
        tapButton("Verwerfen und schließen")
        waitUntilGone(editor)
        XCTAssertTrue(app.navigationBars["Termin"].fastWaitForExistence(timeout: Self.timeout))
    }

    /// Aufgaben › "Literatur sichten" › editor › "Zeitblock hinzufügen" › "Sichern", then back to "Planen" (as in PlanUITests).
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

    func testTimeBlockHasTheSameRow() throws {
        waitFor("Sprechstunde")
        addTimeBlockToTheLiteratureTask()
        let block = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Literatur sichten, ")).firstMatch
        XCTAssertTrue(block.fastWaitForExistence(timeout: Self.timeout), "The time block is not in the day")
        block.tap()
        XCTAssertTrue(app.navigationBars["Zeitblock"].fastWaitForExistence(timeout: Self.timeout), "The sheet is not the sheet of a time block")
        try Self.exportLayout(app, screen: "Planen › Zeitblock")
        revealReminderRow()
        XCTAssertEqual(rowValue, "Keine")
    }

    /// Pulls the half high sheet up to its full height: at half height the day view shows through above it, and the audit would
    /// measure its texts and report them as elements it cannot resolve.
    private func expandSheet(file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.navigationBars["Erinnerungen"]
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout), "The page is not open", file: file, line: line)
        if bar.frame.minY >= 150 {
            bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)))
        }
        eventually("The sheet did not reach its full height", file: file, line: line) { bar.frame.minY < 150 }
    }

    private func auditPage(prefix: String, suffix: String = "", types: XCUIAccessibilityAuditType) throws {
        openSprechstunde()
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].fastWaitForExistence(timeout: Self.timeout))
        expandSheet()
        try AuditAllowlist.audit(app, screen: prefix + "Termin › Erinnerungen" + suffix, for: types)
    }

    func testAuditEventReminderPage() throws {
        try auditPage(prefix: "", types: .all)
    }

    func testAuditEventReminderPageLargestTextAndDark() throws {
        try auditPage(prefix: "AX5/dark ", types: [.textClipped, .contrast])
    }

    // MARK: Read-only calendars and invitations (KE4b)

    /// A read-only appointment has no alarms to set: the page offers the notifications of Tagwerk and shows the calendar alarms
    /// with the reason. The choice is stored in Tagwerk and the row shows it after the page is left.
    func testReadOnlyEventOffersTagwerkNotifications() throws {
        openSprechstunde()
        XCTAssertEqual(rowValue, "Keine", "A read-only appointment starts without a notification")
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].fastWaitForExistence(timeout: Self.timeout), "The page did not open")
        XCTAssertTrue(app.staticTexts["Tagwerk-Mitteilungen"].firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "The section of the notifications of Tagwerk is missing")
        // The choice comes first: after scrolling down to the second section the rows of the first lie under the navigation bar.
        scrollTo(app.buttons["1 Stunde vorher"].firstMatch)
        tapButton("1 Stunde vorher")
        XCTAssertTrue(app.buttons["1 Stunde vorher"].firstMatch.isSelected, "The choice is not marked as selected")
        // The form can expose the section header at the bottom of the sheet before it creates the footer.
        let alarmsHeader = app.staticTexts["Hinweise im Kalender (Apple)"].firstMatch
        let reason = app.staticTexts["Dieser Kalender ist schreibgeschützt."].firstMatch
        scrollTo(reason)
        XCTAssertTrue(alarmsHeader.exists && alarmsHeader.isHittable, "The section of the calendar alarms is missing")
        XCTAssertLessThanOrEqual(alarmsHeader.frame.maxY, reason.frame.minY, "The read-only reason must follow the calendar alarms")
        XCTAssertEqual(app.buttons.matching(identifier: "Eigene …").count, 1, "Only the notifications of Tagwerk can be extended")
        try Self.exportLayout(app, screen: "Erinnerungen › Schreibgeschützter Kalender")
        leavePage()
        eventually("The row does not show the notification") { self.rowValue == "1 Stunde vorher" }
        XCTAssertFalse(app.buttons["Nur diesen Termin"].exists, "A single appointment must not ask for the reach")

        // The list is stored in Tagwerk: a reopened sheet shows it again.
        closeSheet()
        openSprechstunde()
        eventually("The stored notification is gone after reopening") { self.rowValue == "1 Stunde vorher" }
    }

    func testAuditReadOnlyEventReminderPage() throws {
        try auditPage(prefix: "", suffix: " (schreibgeschützt)", types: .all)
    }

    func testAuditReadOnlyEventReminderPageLargestTextAndDark() throws {
        try auditPage(prefix: "AX5/dark ", suffix: " (schreibgeschützt)", types: [.textClipped, .contrast])
    }

    // MARK: Deadline events (plan task A4)

    /// Opens the detail sheet of the demo deadline "Abgabe Kurzbericht" (a deadline calendar event) from the day view.
    private func openDeadline(file: StaticString = #filePath, line: UInt = #line) {
        waitFor("Abgabe Kurzbericht")
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Abgabe Kurzbericht")).firstMatch
        waitUntilScreenIsStable(file: file, line: line)
        guard revealInDayView(entry, file: file, line: line) else { return }
        entry.tap()
        XCTAssertTrue(app.buttons["Fertig"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The sheet did not open", file: file, line: line)
        revealReminderRow(file: file, line: line)
    }

    /// The reminders of a deadline are a page of the navigation stack of the detail sheet, like those of every other event: a back
    /// button instead of "Abbrechen" and "Sichern", one row "Erinnerungen" and both lists on the page.
    func testDeadlineRowOpensAPageNotASheet() throws {
        openDeadline()
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: AccessibilityID.EventReminders.row).count, 1,
                       "The detail sheet of a deadline must have exactly one row \"Erinnerungen\"")
        try Self.exportLayout(app, screen: "Planen › Deadline")
        reminderRow.tap()
        let page = app.navigationBars["Erinnerungen"]
        XCTAssertTrue(page.fastWaitForExistence(timeout: Self.timeout), "The page did not open")
        XCTAssertTrue(page.buttons.firstMatch.exists, "The page has no back button")
        XCTAssertFalse(app.buttons["Sichern"].exists, "The reminders of a deadline still open as a sheet with \"Sichern\"")
        XCTAssertFalse(app.buttons["Abbrechen"].exists, "The reminders of a deadline still open as a sheet with \"Abbrechen\"")
        XCTAssertTrue(app.staticTexts["Tagwerk-Mitteilungen"].firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "The section of the notifications of Tagwerk is missing")
        let alarmsHeader = app.staticTexts["Hinweise im Kalender (Apple)"].firstMatch
        scrollTo(alarmsHeader)
        XCTAssertTrue(alarmsHeader.exists, "The section of the calendar alarms is missing")
        leavePage()
        XCTAssertTrue(app.buttons["Fertig"].firstMatch.exists, "Leaving the page must lead back to the detail sheet")
        XCTAssertFalse(app.buttons["Nur diese Deadline"].exists, "A single deadline must not ask for the reach")
    }

    /// A change of the Tagwerk list on the page is written when the page is left; the row shows the short form of that list.
    func testDeadlinePageStoresTheChangeWhenLeft() {
        openDeadline()
        let before = rowValue
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].fastWaitForExistence(timeout: Self.timeout))
        // The first list of the page is the one of the notifications of Tagwerk; a tap starts an own list from the default.
        scrollTo(app.buttons["1 Tag vorher"].firstMatch)
        tapButton("1 Tag vorher")
        leavePage()
        eventually("The row does not show the changed list") { self.rowValue != before }
        let after = rowValue
        closeSheet()
        openDeadline()
        eventually("The stored list is gone after reopening") { self.rowValue == after }
    }

    private func auditDeadlinePage(prefix: String, types: XCUIAccessibilityAuditType) throws {
        openDeadline()
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].fastWaitForExistence(timeout: Self.timeout))
        expandSheet()
        try AuditAllowlist.audit(app, screen: prefix + "Deadline › Erinnerungen", for: types)
    }

    func testAuditDeadlineReminderPage() throws {
        try auditDeadlinePage(prefix: "", types: .all)
    }

    func testAuditDeadlineReminderPageLargestTextAndDark() throws {
        try auditDeadlinePage(prefix: "AX5/dark ", types: [.textClipped, .contrast])
    }
}

extension UITestCase {
    /// The form cell can report a hit at its bottom-screen sliver while the button is entirely below it.
    func revealEventReminderControl(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        dragUpUntilHittable(row)
        waitUntilScreenIsStable(file: file, line: line)
        // Start inside the form even when the sheet is still at its medium detent.
        if row.exists && row.frame.maxY > app.frame.maxY {
            dragPage(towardsTop: false)
            waitUntilScreenIsStable(file: file, line: line)
        }
        dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: "Event reminders", file: file, line: line)
        XCTAssertTrue(row.exists && row.isHittable, "The reminders row is missing", file: file, line: line)
    }
}
