import XCTest

/// Managing "Warte auf" marks beyond the list (#453): the task editor, the selection menu, the hint rows of vanished tasks and the
/// search. The people in the demo data (`-TagwerkUITestWaiting`) are invented. The tests check identifiers and the beginning of
/// texts. Date assertions and audits use a fixed clock.
final class WaitingManageUITests: WaitingUITestCase {
    /// The hint row of a handed-over issue only shows while the in-memory GitHub source is registered.
    override var waitingArguments: [String] {
        // The demo report is due two days before the simulated clock, on December 25.
        if name.contains("OverdueOffsets") { return ["-TagwerkUITestNow", "2026-12-27T10:00"] }
        if name.contains("JiraDependency") { return ["-TagwerkUITestJiraTasks", "-TagwerkUITestJiraWaiting"] }
        if name.contains("JiraManual") { return ["-TagwerkUITestJiraTasks"] }
        if name.contains("GitHubContact") { return ["-TagwerkUITestGitHubTasks", "-TagwerkUITestGitHubWaiting"] }
        return super.waitingArguments + (name.contains("HandedOver") ? ["-TagwerkUITestGitHubTasks"] : [])
    }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    private func label(of title: String) -> String { row(title).label }

    private var undoButtons: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")) }

    private var waitingToggle: XCUIElement { app.switches[AccessibilityID.Waiting.editorToggle].firstMatch }

    /// Opens the editor of a task of the list.
    private func openEditor(of title: String) {
        scrollClearOfTabBar(row(title)).tap()
        XCTAssertTrue(app.textFields[AccessibilityID.Tasks.editorTitle].firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "The editor of \(title) did not open")
    }

    func testJiraDependencyShowsThePersonAndRetainsALocalFollowUp() throws {
        openTasks()
        selectSegment("Remote")
        let title = "Beispielvorgang"
        _ = scrollClearOfTabBar(row(title))
        XCTAssertTrue(label(of: title).contains("APP-42"))
        XCTAssertTrue(label(of: title).contains("Kim Berger"), label(of: title))
        XCTAssertFalse(label(of: title).contains("@Kim"))
        openEditor(of: title)
        let person = app.staticTexts[AccessibilityID.Waiting.sheetPerson].firstMatch
        scrollTo(person)
        XCTAssertEqual(person.label, "Kim Berger")
        XCTAssertFalse(app.textFields[AccessibilityID.Waiting.sheetPerson].firstMatch.exists)
        let week = app.buttons[AccessibilityID.Waiting.followUpChoice("7")].firstMatch
        scrollTo(week)
        week.tap()
        XCTAssertTrue(week.isSelected)
        try Self.exportLayout(app, screen: "Remote › Jira › Warte auf")
        tapButton("Sichern")
        waitUntilGone(week)
        openEditor(of: title)
        scrollTo(week)
        XCTAssertTrue(week.isSelected)
    }

    func testJiraManualWaitingMarkMovesToWaitingAndCanReturnToTheList() {
        openTasks()
        selectSegment("Remote")
        let title = "Beispielvorgang"
        scrollClearOfTabBar(row(title)).press(forDuration: 1.0)
        menuButton("Warte auf …").tap()
        let person = app.textFields[AccessibilityID.Waiting.sheetPerson].firstMatch
        XCTAssertTrue(person.fastWaitForExistence(timeout: Self.timeout))
        person.tap()
        person.typeText("Sam")
        tapButton(AccessibilityID.Waiting.sheetSave)
        waitUntilGone(person)
        expandWaiting()
        // The confirmation capsule covers the only waiting row in the Remote segment.
        waitUntilGone(app.buttons["Rückgängig"].firstMatch, timeout: 2 * Self.timeout)
        _ = scrollClearOfTabBar(row(title))
        XCTAssertTrue(label(of: title).contains("Sam"), label(of: title))
        row(title).press(forDuration: 1.0)
        menuButton("Zurück in den Ablauf").tap()
        eventually("The Jira issue must return without the local waiting mark") {
            self.row(title).exists && !self.label(of: title).contains("Sam") && self.label(of: title).contains("APP-42")
        }
    }

    func testGitHubContactAndDefaultFollowUpInEditor() {
        openTasks()
        let title = "Sprachmodell wechseln"
        _ = scrollClearOfTabBar(row(title))
        XCTAssertTrue(label(of: title).contains("Alex Weber"))
        openEditor(of: title)
        XCTAssertTrue(waitingToggle.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(waitingToggle.value as? String, "1")
        let person = app.staticTexts[AccessibilityID.Waiting.sheetPerson].firstMatch
        scrollTo(person)
        XCTAssertEqual(person.label, "Alex Weber")
        let standard = app.buttons[AccessibilityID.Waiting.followUpChoice("before-3")].firstMatch
        scrollTo(standard)
        XCTAssertTrue(standard.isSelected)
        XCTAssertEqual(standard.label, "3 Tage vorher")
        let before = app.buttons[AccessibilityID.Waiting.followUpChoice("before-1")].firstMatch
        scrollTo(before)
        before.tap()
        XCTAssertTrue(before.isSelected)
        let week = app.buttons[AccessibilityID.Waiting.followUpChoice("7")].firstMatch
        scrollTo(week)
        week.tap()
        XCTAssertTrue(week.isSelected)
        tapButton("Sichern")
        waitUntilGone(waitingToggle)
        openEditor(of: title)
        scrollTo(week)
        XCTAssertTrue(week.isSelected)
    }

    func testEditorOverdueOffsetsShowDistinctFollowUpDays() {
        openTasks()
        openEditor(of: "Bericht überarbeiten")
        turnWaitingSwitchOn()
        let preview = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "überfällig seit ")).firstMatch
        for (lead, expected) in [(1, "24"), (3, "22")] {
            let choice = app.buttons[AccessibilityID.Waiting.followUpChoice("before-\(lead)")].firstMatch
            dragUntilClearOfBars(choice, towardsTopWhileAbsent: lead == 3, what: "The deadline offset")
            choice.tap()
            eventually("The offset should be selected") { choice.isSelected }
            scrollTo(preview)
            eventually("Expected the overdue follow-up on December \(expected)") { preview.label.contains(expected) }
        }
        tapButton("Abbrechen")
    }

    func testEditorSetsMarkOnlyOnSave() {
        openTasks()
        openEditor(of: "Bericht überarbeiten")
        turnWaitingSwitchOn()
        tapButton("Abbrechen")
        XCTAssertTrue(row("Bericht überarbeiten").fastWaitForExistence(timeout: Self.timeout), "The task is gone after cancelling")
        XCTAssertFalse(label(of: "Bericht überarbeiten").contains("wartet"), "Cancelling set the mark: \(label(of: "Bericht überarbeiten"))")
        XCTAssertFalse(undoButtons.firstMatch.exists, "Cancelling showed a capsule")

        openEditor(of: "Bericht überarbeiten")
        turnWaitingSwitchOn()
        tapButton("Sichern")
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "Saving did not set the mark")
    }

    func testEditorOfDormantTaskHidesPlanning() {
        openTasks()
        expandWaiting()
        scrollTo(row("Logo-Varianten"), maxSwipes: 8)
        openEditor(of: "Logo-Varianten")
        let hint = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Wartet. Einplanen")).firstMatch
        for _ in 0..<10 where !hint.exists { dragPage(towardsTop: false) }
        XCTAssertTrue(hint.exists, "A resting task still shows its plan in the editor")
    }

    func testEditorOfRecurringTaskHasNoWaitingSection() {
        openTasks()
        openEditor(of: "Pflanzen gießen")
        for _ in 0..<6 { dragPage(towardsTop: false) }
        XCTAssertFalse(waitingToggle.exists, "A repeating task offers the mark in the editor")
    }

    func testBulkWaitForSeveralTasks() throws {
        openTasks()
        tapButton("Auswählen")
        let summary = app.staticTexts[AccessibilityID.Tasks.selectionSummary].firstMatch
        // The task of the top section first: scrolling to the end of the list cannot go back up.
        scrollClearOfTabBar(row("Bericht überarbeiten"), above: summary).tap()
        eventually("The first task should be selected") { summary.label.hasPrefix("1 ausgewählt") }
        scrollClearOfTabBar(row("Einkaufen"), above: summary).tap()
        eventually("Both tasks should be selected before opening the menu") { summary.label.hasPrefix("2 ausgewählt") }
        try Self.exportLayout(app, screen: "Aufgaben › Zwei Aufgaben vor Warte auf")
        tapButton("Aktionen")
        menuButton("Warte auf …").tap()
        tapButton(AccessibilityID.Waiting.sheetSave)
        eventually("The sheet did not close") { !self.app.buttons[AccessibilityID.Waiting.sheetSave].exists }
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "No capsule after the mark for two tasks")
        expandWaiting()
        scrollTo(row("Einkaufen"), maxSwipes: 8)
        XCTAssertTrue(label(of: "Einkaufen").contains("wartet"), "Unexpected row: \(label(of: "Einkaufen"))")
    }

    private func selectedCount() -> Int? {
        let summary = app.staticTexts[AccessibilityID.Tasks.selectionSummary].firstMatch
        guard summary.fastWaitForExistence(timeout: Self.timeout) else { return nil }
        return Int(summary.label.prefix { $0.isNumber })
    }

    func testSelectAllSkipsCollapsedWaiting() {
        openTasks()
        tapButton("Auswählen")
        tapButton("Alle")
        let closed = selectedCount()
        XCTAssertNotNil(closed, "The selection bar shows no count")
        tapButton("Fertig")
        expandWaiting()
        tapButton("Auswählen")
        tapButton("Alle")
        let open = selectedCount()
        // The demo data has three resting tasks (Logo-Varianten, Kaution zurück?, Folien einsammeln).
        XCTAssertEqual(open, (closed ?? 0) + 3, "\"Alle\" must count the resting tasks only while their section is open")
    }

    func testCollapsingWaitingDropsSelectionEvenAfterReopening() throws {
        openTasks()
        expandWaiting()
        tapButton("Auswählen")
        tapButton("Alle")
        let summary = app.staticTexts[AccessibilityID.Tasks.selectionSummary].firstMatch
        eventually("Select all should include the three resting tasks") { (self.selectedCount() ?? 0) > 3 }
        let open = try XCTUnwrap(selectedCount())
        scrollClearOfTabBar(waitingHeader, above: summary, maxSwipes: 16).tap()
        eventually("Closing the section should drop all three resting tasks") {
            (self.waitingHeader.value as? String) == "eingeklappt" && self.selectedCount() == open - 3
        }
        scrollClearOfTabBar(waitingHeader, above: summary).tap()
        eventually("Reopening should leave the resting tasks unselected") {
            (self.waitingHeader.value as? String) == "aufgeklappt" && self.app.navigationBars.buttons["Alle"].exists
        }
        XCTAssertEqual(selectedCount(), open - 3)
    }

    func testEditorWaitingSectionAudit() throws {
        openTasks()
        openEditor(of: "Bericht überarbeiten")
        turnWaitingSwitchOn()
        positionWaitingEditorForAudit()
        XCTAssertTrue(app.navigationBars["Aufgabe"].firstMatch.exists)
        XCTAssertEqual(waitingToggle.label, "Wartet")
        XCTAssertEqual(app.textFields[AccessibilityID.Waiting.sheetPerson].firstMatch.label, "Name")
        try audit("Aufgabe bearbeiten (Warte auf)")
    }

    // MARK: - Hint rows of vanished tasks

    private func detached(_ title: String) -> XCUIElement {
        app.descendants(matching: .any)[AccessibilityID.Waiting.detached(title)].firstMatch
    }

    func testDetachedReminderRowOffersRemove() {
        openTasks()
        expandWaiting()
        // The hint row stands in the section "Nachfassen" or "Warte auf"; here the follow-up lies ahead, so it is the second.
        scrollTo(detached("Steuerbescheid abwarten"), maxSwipes: 12)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Nicht mehr in Erinnerungen")).firstMatch.exists,
                      "The row does not say that the reminder is gone")
        let remove = app.buttons[AccessibilityID.Waiting.removeDetached("Steuerbescheid abwarten")].firstMatch
        _ = scrollClearOfTabBar(remove)
        remove.tap()
        waitUntilGone(detached("Steuerbescheid abwarten"))
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "No capsule after removing the mark")
        undoButtons.firstMatch.tap()
        eventually("The hint row did not come back") { self.detached("Steuerbescheid abwarten").exists }
    }

    func testHandedOverRowOffersGitHubLink() {
        openTasks()
        expandWaiting()
        scrollTo(detached("Logo abstimmen"), maxSwipes: 12)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Vergeben an @mira")).firstMatch.exists,
                      "The row does not name who got the issue")
        XCTAssertTrue(app.buttons["Auf GitHub öffnen"].firstMatch.exists, "The row has no link to GitHub")
    }

    // MARK: - Search

    func testSearchHitShowsBadgeAndOpensTheSheet() {
        openTasks()
        openSearch(typing: "Logo-Varianten")
        let hit = row("Logo-Varianten")
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout), "The resting task is not found")
        XCTAssertTrue(hit.label.contains("wartet auf Mira"), "The hit has no badge: \(hit.label)")
        hit.press(forDuration: 1.0)
        let edit = onScreen(label: "Vermerk bearbeiten …")
        for label in ["Heute", "Morgen", "Anderer Tag …"] {
            let actions = app.buttons.matching(NSPredicate(format: "label == %@", label))
            XCTAssertFalse(actions.allElementsBoundByIndex.contains { $0.isHittable },
                           "The resting task still offers \(label)")
        }
        edit.tap()
        // The search closes first, then the sheet of the mark opens.
        XCTAssertTrue(app.buttons[AccessibilityID.Waiting.sheetSave].fastWaitForExistence(timeout: Self.timeout + 5),
                      "The waiting sheet did not open")
    }

    func testDetachedRowsAudit() throws {
        openTasks()
        expandWaiting()
        let reminder = detached("Steuerbescheid abwarten")
        dragUntilClearOfBars(reminder, towardsTopWhileAbsent: false, what: "The detached reminder")
        waitUntilScreenIsStable()
        scrollPageClearOfBarEdges(keepingVisible: reminder)
        XCTAssertTrue(isClearOfBars(reminder))
        try audit("Aufgaben")
        waitUntilScreenIsStable()
        XCTAssertTrue(isClearOfBars(reminder), "The font change scrolled away from the detached reminder")
        XCTAssertTrue(isClearOfBars(app.buttons[AccessibilityID.Waiting.removeDetached("Steuerbescheid abwarten")].firstMatch))
    }
}
