import XCTest

/// The bell of an event or time block with a reminder of its own, in the hour grid and in the day list (plan KE, strand D). The
/// reminder is set through the row "Erinnerungen" of the detail sheet (`EventReminderUITests` covers the row itself); these tests
/// look at what the grid and the list say about it, by the name of the card, which VoiceOver reads as well.
final class EventReminderMarkUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let largeText = name.contains("LargestText") ? ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] : []
        // The demo calendar of "Sprechstunde" is writable; this argument makes the app treat it as read-only.
        let readOnly = name.contains("ReadOnly") ? ["-TagwerkUITestReadOnlyCalendar", "Demo Termine"] : []
        return AuditAllowlist.fixedClockArguments + largeText + readOnly
    }

    private var reminderRow: XCUIElement {
        app.descendants(matching: .any).matching(identifier: AccessibilityID.EventReminders.row).firstMatch
    }

    /// The card of an entry in the grid or the row in the list: a button whose name starts or contains the title.
    private func entry(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    private func entryName(_ title: String) -> String { entry(title).label }

    /// Opens the entry, reveals the row "Erinnerungen" and returns with the page open.
    private func openReminderPage(of title: String, file: StaticString = #filePath, line: UInt = #line) {
        let card = entry(title)
        XCTAssertTrue(card.waitForExistence(timeout: Self.timeout), "\(title) is not in the day", file: file, line: line)
        card.tap()
        XCTAssertTrue(app.buttons["Fertig"].firstMatch.waitForExistence(timeout: Self.timeout), "The sheet did not open", file: file, line: line)
        dragUpUntilHittable(reminderRow)
        XCTAssertTrue(reminderRow.exists && reminderRow.isHittable, "The row \"Erinnerungen\" is missing", file: file, line: line)
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].waitForExistence(timeout: Self.timeout), "The page did not open", file: file, line: line)
    }

    /// Taps a choice on the page (sets or removes it), goes back to the sheet and closes it.
    private func toggleChoiceAndClose(_ choice: String, file: StaticString = #filePath, line: UInt = #line) {
        tapButton(choice, file: file, line: line)
        let back = app.navigationBars["Erinnerungen"].buttons.firstMatch
        back.tap()
        waitUntilGone(app.navigationBars["Erinnerungen"])
        tapButton("Fertig", file: file, line: line)
        waitUntilGone(app.buttons["Fertig"].firstMatch)
    }

    private func setAlert(on title: String, choice: String = "15 Minuten vorher", file: StaticString = #filePath, line: UInt = #line) {
        openReminderPage(of: title, file: file, line: line)
        toggleChoiceAndClose(choice, file: file, line: line)
    }

    /// Taps the button of the shown day: the neighbouring pages of the day view hold buttons with the same name outside the screen.
    private func tapShownButton(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let buttons = app.buttons.matching(NSPredicate(format: "label == %@", title))
        eventually("The button \(title) of the shown day is not on screen", file: file, line: line) {
            buttons.allElementsBoundByIndex.contains { $0.exists && $0.isHittable }
        }
        buttons.allElementsBoundByIndex.first { $0.exists && $0.isHittable }?.tap()
    }

    private func showList(file: StaticString = #filePath, line: UInt = #line) {
        tapShownButton("Als Liste zeigen", file: file, line: line)
    }

    func testEventWithAnAlertCarriesTheBellInGridAndList() {
        waitFor("Sprechstunde")
        // The button "Als Liste zeigen" lies in the head of the day, which is on screen once the grid is aligned to the clock. With the demo
        // data arriving late (seeding delayed by 6 s) the page keeps another offset and the button is not on screen (4 of 4 runs failed).
        alignDayGridToNow()
        XCTAssertFalse(entryName("Sprechstunde").contains("Erinnerung"), "An appointment without an alert must not carry a bell")

        setAlert(on: "Sprechstunde")
        eventually("The card does not say that the appointment reminds") { self.entryName("Sprechstunde").contains("1 Erinnerung") }

        showList()
        eventually("The row of the list does not say that the appointment reminds") { self.entryName("Sprechstunde").contains("1 Erinnerung") }

        // Taking the alert away takes the bell away again.
        setAlert(on: "Sprechstunde")
        eventually("The bell stays after the alert was removed") { !self.entryName("Sprechstunde").contains("Erinnerung") }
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

    /// With the default "Keine" for time blocks, a block without an alert has no mark; one with an alert carries the bell.
    func testTimeBlockWithAnAlertCarriesTheBell() {
        waitFor("Sprechstunde")
        addTimeBlockToTheLiteratureTask()
        let block = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Literatur sichten, ")).firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: Self.timeout), "The time block is not in the day")
        XCTAssertFalse(block.label.contains("Erinnerung"), "A block without an alert must not carry a bell")

        block.tap()
        XCTAssertTrue(app.navigationBars["Zeitblock"].waitForExistence(timeout: Self.timeout), "The sheet is not the sheet of a time block")
        dragUpUntilHittable(reminderRow)
        reminderRow.tap()
        XCTAssertTrue(app.navigationBars["Erinnerungen"].waitForExistence(timeout: Self.timeout))
        toggleChoiceAndClose("15 Minuten vorher")
        eventually("The block does not say that it reminds") {
            self.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Literatur sichten, ", "1 Erinnerung"))
                .firstMatch.exists
        }
    }

    /// An appointment of a read-only calendar reminds through a notification of Tagwerk; that list counts for the bell as well.
    func testReadOnlyEventWithATagwerkListCarriesTheBell() {
        waitFor("Sprechstunde")
        XCTAssertFalse(entryName("Sprechstunde").contains("Erinnerung"))
        setAlert(on: "Sprechstunde", choice: "1 Stunde vorher")
        eventually("The card does not say that the read-only appointment reminds") { self.entryName("Sprechstunde").contains("1 Erinnerung") }
    }

    // MARK: Audit

    /// The appointment with an alert, so the audit sees the bell; the grid is aligned to the clock first, as in the audit of "Planen".
    private func prepareMarkedDay() {
        waitFor("Sprechstunde")
        setAlert(on: "Sprechstunde")
        eventually("The bell is not drawn") { self.entryName("Sprechstunde").contains("1 Erinnerung") }
        alignDayGridToNow()
    }

    func testAuditDayGridWithTheBell() throws {
        prepareMarkedDay()
        try AuditAllowlist.audit(app, screen: "Planen (Tag, Erinnerung)", for: .all)
    }

    func testAuditDayGridWithTheBellLargestTextAndDark() throws {
        prepareMarkedDay()
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Tag, Erinnerung)", for: [.textClipped, .contrast])
    }
}
