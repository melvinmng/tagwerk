import XCTest

/// "Warte auf" in the task list (#453): the sections "Nachfassen" and "Warte auf", the badge under a title, setting a mark from the
/// context menu and answering or moving a follow-up. The people in the demo data (`-TagwerkUITestWaiting`) are invented. The tests
/// check identifiers and the beginning of texts, never a date. Every audit is one test with a fresh start and the fixed clock.
final class WaitingListUITests: WaitingUITestCase {
    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    /// The row's spoken text carries the badge ("wartet auf Anna Weber, nachfassen heute"), because a row is one accessibility element.
    private func label(of title: String) -> String {
        row(title).label
    }

    func testFollowUpSectionListsDueFollowUps() {
        openTasks()
        let offer = row("Angebot Druckerei prüfen")
        XCTAssertTrue(offer.waitForExistence(timeout: Self.timeout), "The due follow-up is missing")
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.Waiting.followUpHeader].firstMatch.exists, "The section \"Nachfassen\" is missing")
        XCTAssertTrue(row("Rückruf Steuerberater").exists, "The second due follow-up is missing")
        XCTAssertTrue(label(of: "Angebot Druckerei prüfen").contains("wartet auf Anna Weber, nachfassen"),
                      "The badge is not part of the row: \(label(of: "Angebot Druckerei prüfen"))")
        XCTAssertTrue(label(of: "Rückruf Steuerberater").contains("wartet auf Hr. Brandt, nachfassen seit"),
                      "The late follow-up does not say since when: \(label(of: "Rückruf Steuerberater"))")
    }

    func testWaitingSectionIsCollapsedAndExpands() {
        openTasks()
        scrollTo(waitingHeader, maxSwipes: 16)
        XCTAssertEqual(waitingHeader.value as? String, "eingeklappt")
        XCTAssertFalse(row("Logo-Varianten").exists, "A resting task is visible although the section is closed")
        expandWaiting()
        XCTAssertEqual(waitingHeader.value as? String, "aufgeklappt")
        scrollTo(row("Logo-Varianten"), maxSwipes: 8)
        XCTAssertTrue(row("Logo-Varianten").exists, "The resting task is missing in the open section")
        // A second tap closes the section again.
        scrollClearOfTabBar(waitingHeader, maxSwipes: 16).tap()
        eventually("The section \"Warte auf\" did not close") { (waitingHeader.value as? String) == "eingeklappt" }
        XCTAssertFalse(row("Logo-Varianten").exists, "The resting task stays visible after closing")
    }

    func testDormantTaskIsInNoDateSection() {
        openTasks()
        expandWaiting()
        let rows = app.descendants(matching: .any).matching(identifier: AccessibilityID.Tasks.row("Kaution zurück?"))
        scrollTo(rows.firstMatch, maxSwipes: 8)
        XCTAssertEqual(rows.count, 1, "A resting task stands exactly once in the list")
        XCTAssertTrue(label(of: "Kaution zurück?").contains("wartet, nachfassen"), "The task without a person says only \"wartet\": \(label(of: "Kaution zurück?"))")
    }

    func testDueTodayStaysInTodayWithBadge() {
        openTasks()
        let contract = row("Vertrag zurückschicken")
        scrollTo(contract, maxSwipes: 8)
        XCTAssertTrue(label(of: "Vertrag zurückschicken").contains("wartet auf Kanzlei Brandt"),
                      "The waiting task due today lost its badge: \(label(of: "Vertrag zurückschicken"))")
        XCTAssertTrue(label(of: "Vertrag zurückschicken").contains("fällig heute"), "The due date is gone: \(label(of: "Vertrag zurückschicken"))")
    }

    func testEmptyWithoutMarksShowsNoExtraSections() {
        openTasks()
        XCTAssertTrue(row("Bericht überarbeiten").waitForExistence(timeout: Self.timeout), "The demo tasks are missing")
        XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.Waiting.followUpHeader].firstMatch.exists)
        // The end of the list: swipe far enough to be sure the head of "Warte auf" would be built if it existed.
        for _ in 0..<10 { dragPage(towardsTop: false) }
        XCTAssertFalse(waitingHeader.exists, "Without marks the list has no section \"Warte auf\"")
    }

    func testWaitingListAudit() throws {
        openTasks()
        XCTAssertTrue(row("Angebot Druckerei prüfen").waitForExistence(timeout: Self.timeout))
        try audit("Aufgaben (Nachfassen)")
    }

    // MARK: - Setting a mark from the menu

    private var undoButtons: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")) }

    /// Opens the long-press menu of a row that lies clear of the tab bar.
    private func openMenu(of title: String) {
        scrollClearOfTabBar(row(title)).press(forDuration: 1.0)
    }

    func testContextMenuSetsMarkWithDefaults() {
        openTasks()
        openMenu(of: "Literatur sichten")
        onScreen(label: "Warte auf …").tap()
        tapButton(AccessibilityID.Waiting.sheetSave)
        eventually("The sheet did not close") { !self.app.buttons[AccessibilityID.Waiting.sheetSave].exists }
        // The task is due today, so it stays in the list for today and carries the badge.
        XCTAssertTrue(row("Literatur sichten").waitForExistence(timeout: Self.timeout), "The task left the list")
        eventually("The row has no badge: \(label(of: "Literatur sichten"))") { self.label(of: "Literatur sichten").contains("wartet") }
        XCTAssertTrue(undoButtons.firstMatch.waitForExistence(timeout: Self.timeout), "No capsule after setting the mark")
    }

    func testSheetWithPersonAndWeekMovesTaskToWaiting() {
        openTasks()
        openMenu(of: "Einkaufen")
        onScreen(label: "Warte auf …").tap()
        tapButton(AccessibilityID.Waiting.suggestion("Lea"))
        tapButton(AccessibilityID.Waiting.followUpChoice("7"))
        tapButton(AccessibilityID.Waiting.sheetSave)
        eventually("The sheet did not close") { !self.app.buttons[AccessibilityID.Waiting.sheetSave].exists }
        // Without a due date the task rests until the follow-up day, so it moves into the closed section.
        eventually("The task still stands in the open list") { !self.row("Einkaufen").exists }
        expandWaiting()
        scrollTo(row("Einkaufen"), maxSwipes: 8)
        XCTAssertTrue(label(of: "Einkaufen").contains("wartet auf Lea, nachfassen"), "Unexpected badge: \(label(of: "Einkaufen"))")
    }

    func testSheetNamesPlannedDayAndUndoRestoresIt() {
        openTasks()
        openMenu(of: "Einkaufen")
        onScreen(label: "Warte auf …").tap()
        tapButton(AccessibilityID.Waiting.followUpChoice("7"))
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.Waiting.sheetPlanning].firstMatch.waitForExistence(timeout: Self.timeout),
                      "The sheet does not name the planned day")
        tapButton(AccessibilityID.Waiting.sheetSave)
        eventually("The task did not move to the closed section") { !self.row("Einkaufen").exists }
        undoButtons.firstMatch.tap()
        XCTAssertTrue(row("Einkaufen").waitForExistence(timeout: Self.timeout), "Undo did not bring the task back")
        XCTAssertFalse(label(of: "Einkaufen").contains("wartet"), "The mark stayed: \(label(of: "Einkaufen"))")
    }

    func testRecurringTaskHasNoWaitEntry() {
        openTasks()
        openMenu(of: "Pflanzen gießen")
        // The menu itself is open (it still offers the planning), but not the entry for a mark.
        _ = onScreen(label: "Morgen")
        XCTAssertFalse(app.buttons["Warte auf …"].exists, "A repeating task offers \"Warte auf …\"")
    }

    func testWaitingSheetAudit() throws {
        openTasks()
        openMenu(of: "Einkaufen")
        onScreen(label: "Warte auf …").tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Waiting.sheetSave].waitForExistence(timeout: Self.timeout))
        try audit("Warte auf … (Sheet)")
    }
}
