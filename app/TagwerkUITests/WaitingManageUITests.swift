import XCTest

/// Managing "Warte auf" marks beyond the list (#453): the task editor, the selection menu, the hint rows of vanished tasks and the
/// search. The people in the demo data (`-TagwerkUITestWaiting`) are invented. The tests check identifiers and the beginning of
/// texts, never a date. Every audit is one test with a fresh start and the fixed clock.
final class WaitingManageUITests: WaitingUITestCase {
    /// The hint row of a handed-over issue only shows while the in-memory GitHub source is registered.
    override var waitingArguments: [String] {
        super.waitingArguments + (name.contains("HandedOver") ? ["-TagwerkUITestGitHubTasks"] : [])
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
        XCTAssertTrue(app.textFields[AccessibilityID.Tasks.editorTitle].firstMatch.waitForExistence(timeout: Self.timeout),
                      "The editor of \(title) did not open")
    }

    /// Brings the switch of "Warte auf" on screen; the editor is a form, so it scrolls.
    private func revealWaitingToggle() {
        for _ in 0..<10 where !(waitingToggle.exists && waitingToggle.isHittable) { dragPage(towardsTop: false) }
        XCTAssertTrue(waitingToggle.exists && waitingToggle.isHittable, "The switch \"Wartet\" is not reachable")
    }

    func testEditorSetsMarkOnlyOnSave() {
        openTasks()
        openEditor(of: "Bericht überarbeiten")
        revealWaitingToggle()
        waitingToggle.tap()
        tapButton("Abbrechen")
        XCTAssertTrue(row("Bericht überarbeiten").waitForExistence(timeout: Self.timeout), "The task is gone after cancelling")
        XCTAssertFalse(label(of: "Bericht überarbeiten").contains("wartet"), "Cancelling set the mark: \(label(of: "Bericht überarbeiten"))")
        XCTAssertFalse(undoButtons.firstMatch.exists, "Cancelling showed a capsule")

        openEditor(of: "Bericht überarbeiten")
        revealWaitingToggle()
        waitingToggle.tap()
        tapButton("Sichern")
        XCTAssertTrue(undoButtons.firstMatch.waitForExistence(timeout: Self.timeout), "Saving did not set the mark")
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

    func testBulkWaitForSeveralTasks() {
        openTasks()
        tapButton("Auswählen")
        scrollClearOfTabBar(row("Einkaufen")).tap()
        scrollClearOfTabBar(row("Bericht überarbeiten")).tap()
        tapButton("Aktionen")
        onScreen(label: "Warte auf …").tap()
        tapButton(AccessibilityID.Waiting.sheetSave)
        eventually("The sheet did not close") { !self.app.buttons[AccessibilityID.Waiting.sheetSave].exists }
        XCTAssertTrue(undoButtons.firstMatch.waitForExistence(timeout: Self.timeout), "No capsule after the mark for two tasks")
        expandWaiting()
        scrollTo(row("Einkaufen"), maxSwipes: 8)
        XCTAssertTrue(label(of: "Einkaufen").contains("wartet"), "Unexpected row: \(label(of: "Einkaufen"))")
    }

    private func selectedCount() -> Int? {
        let texts = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "\\d+ ausgewählt.*"))
        guard texts.firstMatch.waitForExistence(timeout: Self.timeout) else { return nil }
        return Int(texts.firstMatch.label.prefix { $0.isNumber })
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

    func testEditorWaitingSectionAudit() throws {
        openTasks()
        openEditor(of: "Bericht überarbeiten")
        revealWaitingToggle()
        waitingToggle.tap()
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
        XCTAssertTrue(undoButtons.firstMatch.waitForExistence(timeout: Self.timeout), "No capsule after removing the mark")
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
        XCTAssertTrue(hit.waitForExistence(timeout: Self.timeout), "The resting task is not found")
        XCTAssertTrue(hit.label.contains("wartet auf Mira"), "The hit has no badge: \(hit.label)")
        hit.press(forDuration: 1.0)
        onScreen(label: "Vermerk bearbeiten …").tap()
        // The search closes first, then the sheet of the mark opens.
        XCTAssertTrue(app.navigationBars["Warte auf …"].waitForExistence(timeout: Self.timeout + 5), "The sheet \"Warte auf …\" did not open")
    }

    func testDetachedRowsAudit() throws {
        openTasks()
        expandWaiting()
        scrollTo(detached("Steuerbescheid abwarten"), maxSwipes: 12)
        try audit("Aufgaben (Hinweiszeilen)")
    }
}
