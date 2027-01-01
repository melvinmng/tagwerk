import XCTest

/// "Warte auf" in the task list (#453): the sections "Nachfassen" and "Warte auf", the badge under a title, setting a mark from the
/// context menu and answering or moving a follow-up. The people in the demo data (`-TagwerkUITestWaiting`) are invented. The tests
/// use a fixed clock for date assertions. Every audit is one test with a fresh start and the fixed clock.
final class WaitingListUITests: WaitingUITestCase {
    override var extraLaunchArguments: [String] {
        if name.contains("FollowUpDates") {
            return super.extraLaunchArguments + ["-TagwerkUITestNow", "2026-12-30T10:00"]
        }
        if name.contains("LargestTextAndDark") {
            return super.extraLaunchArguments + ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"]
        }
        return super.extraLaunchArguments + (name.contains("UnplannedAgain") ? ["-TagwerkUITestRoute", "plan/unplanned"] : [])
    }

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
        XCTAssertTrue(offer.fastWaitForExistence(timeout: Self.timeout), "The due follow-up is missing")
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
        XCTAssertTrue(row("Bericht überarbeiten").fastWaitForExistence(timeout: Self.timeout), "The demo tasks are missing")
        XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.Waiting.followUpHeader].firstMatch.exists)
        // The end of the list: swipe far enough to be sure the head of "Warte auf" would be built if it existed.
        for _ in 0..<10 { dragPage(towardsTop: false) }
        XCTAssertFalse(waitingHeader.exists, "Without marks the list has no section \"Warte auf\"")
    }

    func testWaitingListAudit() throws {
        openTasks()
        XCTAssertTrue(row("Angebot Druckerei prüfen").fastWaitForExistence(timeout: Self.timeout))
        dragUntilClearOfBars(row("Rückruf Steuerberater"), towardsTopWhileAbsent: false, what: "The due follow-up")
        // This is the existing Tasks screen with follow-ups visible. Reuse its exceptions for unchanged controls.
        try audit("Aufgaben")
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
        menuButton("Warte auf …").tap()
        tapButton(AccessibilityID.Waiting.sheetSave)
        eventually("The sheet did not close") { !self.app.buttons[AccessibilityID.Waiting.sheetSave].exists }
        // The task is due today, so it stays in the list for today and carries the badge.
        XCTAssertTrue(row("Literatur sichten").fastWaitForExistence(timeout: Self.timeout), "The task left the list")
        eventually("The row has no badge: \(label(of: "Literatur sichten"))") { self.label(of: "Literatur sichten").contains("wartet") }
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "No capsule after setting the mark")
    }

    func testSheetWithPersonAndWeekMovesTaskToWaiting() {
        openTasks()
        openMenu(of: "Einkaufen")
        menuButton("Warte auf …").tap()
        tapButton(AccessibilityID.Waiting.suggestion("Lea"))
        tapButton(AccessibilityID.Waiting.followUpChoice("7"))
        tapButton(AccessibilityID.Waiting.sheetSave)
        eventually("The sheet did not close") { !self.app.buttons[AccessibilityID.Waiting.sheetSave].exists }
        // Without a due date the task rests until the follow-up day, so it moves into the closed section.
        eventually("The task still stands in the open list") { !self.row("Einkaufen").exists }
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "No undo capsule after marking the task")
        expandWaiting()
        scrollTo(row("Einkaufen"), maxSwipes: 8)
        XCTAssertTrue(label(of: "Einkaufen").contains("wartet auf Lea, nachfassen"), "Unexpected badge: \(label(of: "Einkaufen"))")
    }

    func testSheetNamesPlannedDayAndUndoRestoresIt() {
        openTasks()
        openMenu(of: "Einkaufen")
        onScreen(label: "Morgen").tap()
        waitUntilGone(app.buttons["Morgen"].firstMatch)
        openMenu(of: "Einkaufen")
        menuButton("Warte auf …").tap()
        tapButton(AccessibilityID.Waiting.followUpChoice("7"))
        let plannedDay = app.descendants(matching: .any)[AccessibilityID.Waiting.sheetPlanning].firstMatch
        scrollTo(plannedDay)
        XCTAssertTrue(plannedDay.exists && plannedDay.label.contains("Geplant für morgen"), "The sheet does not name tomorrow as the planned day")
        tapButton(AccessibilityID.Waiting.sheetSave)
        waitUntilGone(app.buttons[AccessibilityID.Waiting.sheetSave].firstMatch)
        eventually("The task did not move to the closed section") { !self.row("Einkaufen").exists }
        eventually("The undo button for the waiting mark is not reachable") { self.undoButtons.firstMatch.isHittable }
        waitUntilScreenIsStable()
        undoButtons.firstMatch.tap()
        waitUntilGone(undoButtons.firstMatch)
        eventually("Undo did not restore the task without the waiting mark") {
            let task = self.row("Einkaufen")
            return task.exists && !task.label.contains("wartet")
        }
        openMenu(of: "Einkaufen")
        menuButton("Warte auf …").tap()
        scrollTo(plannedDay)
        XCTAssertTrue(plannedDay.exists && plannedDay.label.contains("Geplant für morgen"), "Undo did not restore the planned day")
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
        menuButton("Warte auf …").tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Waiting.sheetSave].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.navigationBars["Warte auf …"].firstMatch.exists)
        XCTAssertEqual(app.textFields[AccessibilityID.Waiting.sheetPerson].firstMatch.label, "Name")
        try audit("Warte auf … (Sheet)")
    }

    // MARK: - Ending, moving and answering

    /// The dialog "Antwort erhalten" hangs on a row; its buttons share labels with the row's own ("Erledigt"), so the one on top counts.
    private func dialogButton(_ label: String) -> XCUIElement {
        let query = app.buttons.matching(NSPredicate(format: "label == %@", label))
        eventually("The dialog button \(label) is not on screen") { query.allElementsBoundByIndex.contains { $0.isHittable } }
        return query.allElementsBoundByIndex.last { $0.isHittable } ?? query.firstMatch
    }

    private func askAnswer(for title: String) {
        openMenu(of: title)
        menuButton("Antwort erhalten").tap()
    }

    func testBackToFlowReturnsTaskAndUndoRestoresMark() {
        openTasks()
        expandWaiting()
        scrollTo(row("Logo-Varianten"), maxSwipes: 8)
        XCTAssertTrue(label(of: "Logo-Varianten").contains("wartet auf Mira"), "Unexpected start: \(label(of: "Logo-Varianten"))")
        scrollClearOfTabBar(row("Logo-Varianten")).press(forDuration: 1.0)
        menuButton("Zurück in den Ablauf").tap()
        eventually("The badge stayed on the task: \(label(of: "Logo-Varianten"))") { !self.label(of: "Logo-Varianten").contains("wartet") }
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "No capsule after the task went back")
        undoButtons.firstMatch.tap()
        eventually("Undo did not restore the mark: \(label(of: "Logo-Varianten"))") {
            self.label(of: "Logo-Varianten").contains("wartet auf Mira")
        }
    }

    func testAnswerReceivedAsksNextStepAndPlansToday() {
        openTasks()
        askAnswer(for: "Angebot Druckerei prüfen")
        _ = dialogButton("Morgen einplanen")
        _ = dialogButton("Ohne Einplanung")
        dialogButton("Heute einplanen").tap()
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "No capsule after the answer")
        let offer = row("Angebot Druckerei prüfen")
        scrollTo(offer)
        XCTAssertTrue(offer.exists && !offer.label.contains("wartet"), "The badge stayed on the task")
        undoButtons.firstMatch.tap()
        let followUpHeader = app.descendants(matching: .any)[AccessibilityID.Waiting.followUpHeader].firstMatch
        for _ in 0..<12 where !(followUpHeader.exists && followUpHeader.isHittable) {
            dragPage(towardsTop: true)
        }
        eventually("Undo did not bring the task back to \"Nachfassen\"") {
            offer.exists && offer.label.contains("wartet auf Anna Weber")
        }
    }

    func testAnswerUndoKeepsNewPlanFromTaskMenu() {
        let title = "Angebot Druckerei prüfen"
        openTasks()
        askAnswer(for: title)
        dialogButton("Heute einplanen").tap()
        XCTAssertTrue(undoButtons.firstMatch.waitForExistence(timeout: Self.timeout))
        scrollClearOfTabBar(row(title), above: undoButtons.firstMatch).press(forDuration: 1.0)
        onScreen(label: "Morgen").tap()
        waitUntilGone(app.buttons["Morgen"].firstMatch)
        eventually("The answer capsule should still be available") { self.undoButtons.firstMatch.isHittable }
        undoButtons.firstMatch.tap()

        let conflict = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "Rückgängig nicht möglich", "1 geänderte Aufgabe übersprungen"
        )).firstMatch
        XCTAssertTrue(conflict.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(undoButtons.firstMatch.exists)
        let task = scrollClearOfTabBar(row(title), above: conflict)
        XCTAssertFalse(label(of: title).contains("wartet"))
        task.press(forDuration: 1.0)
        menuButton("Warte auf …").tap()
        tapButton(AccessibilityID.Waiting.followUpChoice("7"))
        let plannedDay = app.descendants(matching: .any)[AccessibilityID.Waiting.sheetPlanning].firstMatch
        scrollTo(plannedDay)
        XCTAssertTrue(plannedDay.label.contains("Geplant für morgen"), plannedDay.label)
    }

    func testBackToFlowMakesTaskUnplannedAgain() {
        let search = app.textFields["Ungeplante suchen"].firstMatch
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout), "The unplanned drawer did not open")
        openTasks()
        expandWaiting()
        openMenu(of: "Logo-Varianten")
        menuButton("Zurück in den Ablauf").tap()
        let undo = undoButtons.firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout), "The waiting mark was not removed")
        tab("Planen")
        if !search.isHittable {
            let drawer = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ungeplant")).firstMatch
            XCTAssertTrue(drawer.fastWaitForExistence(timeout: Self.timeout), "The unplanned drawer is missing")
            drawer.tap()
        }
        eventually("The unplanned drawer stayed collapsed") { search.isHittable }
        search.tap()
        search.typeText("Logo")
        XCTAssertTrue(app.staticTexts["Logo-Varianten"].firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "The task did not return to the unplanned drawer")
    }

    func testAnswerReceivedDoneCompletesAndUndoRestoresTaskAndMark() {
        openTasks()
        askAnswer(for: "Rückruf Steuerberater")
        dialogButton("Erledigt").tap()
        waitUntilGone(row("Rückruf Steuerberater"))
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "No capsule after completing")
        undoButtons.firstMatch.tap()
        XCTAssertTrue(row("Rückruf Steuerberater").fastWaitForExistence(timeout: Self.timeout), "Undo did not bring the task back")
        eventually("Undo did not restore the mark: \(label(of: "Rückruf Steuerberater"))") {
            self.label(of: "Rückruf Steuerberater").contains("wartet auf Hr. Brandt")
        }
    }

    // The offer is due four days after the fixed clock, on January 3.
    func testFollowUpDatesInContextMenu() {
        openTasks()
        let title = "Angebot Druckerei prüfen"
        openMenu(of: title)
        menuButton("Nachfassen verschieben").tap()
        _ = onScreen(label: "1 Tag vorher · 02.01.2027")
        _ = onScreen(label: "7 Tage vorher · 27.12. · überfällig")
        onScreen(label: "3 Tage vorher · 31.12.").tap()
        eventually("Tomorrow's follow-up should rest in the collapsed waiting section") { !self.row(title).exists }
    }

    func testFollowUpDatesInSwipeDialog() {
        openTasks()
        let title = "Angebot Druckerei prüfen"
        _ = scrollClearOfTabBar(row(title))
        row(title).swipeLeft()
        onScreen(label: "Nachfassen").tap()
        _ = onScreen(label: "3 Tage vorher · 31.12.")
        onScreen(label: "7 Tage vorher · 27.12. · überfällig").tap()
        eventually("The overdue follow-up should remain visible") {
            self.row(title).exists && self.label(of: title).contains("nachfassen seit")
        }
    }

    func testRemoveFollowUpDateFromMenuAndUndo() {
        let title = "Rückruf Steuerberater"
        openTasks()
        openMenu(of: title)
        menuButton("Nachfassen verschieben").tap()
        onScreen(label: "Nachfassdatum entfernen").tap()

        waitUntilGone(row(title))
        let undo = undoButtons.firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout))
        eventually("The undo button is not reachable") { undo.isHittable }
        waitUntilScreenIsStable()
        undo.tap()
        waitUntilGone(undo)
        XCTAssertFalse(app.textFields["tasks.editorTitle"].exists, "Undo opened a task editor instead")

        eventually("Undo did not restore the follow-up") {
            let task = self.row(title)
            return task.exists && task.label.contains("wartet auf Hr. Brandt, nachfassen seit")
        }
    }

    func testMoveFollowUpMovesTaskFromFollowUpToWaiting() {
        openTasks()
        openMenu(of: "Rückruf Steuerberater")
        menuButton("Nachfassen verschieben").tap()
        onScreen(label: "In 1 Woche").tap()
        // The follow-up is a week away now, so the task rests in the closed section.
        eventually("The task still stands in the open list") { !self.row("Rückruf Steuerberater").exists }
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "No undo capsule after moving the follow-up")
        expandWaiting()
        scrollTo(row("Rückruf Steuerberater"), maxSwipes: 8)
        XCTAssertTrue(label(of: "Rückruf Steuerberater").contains("wartet auf Hr. Brandt, nachfassen"),
                      "Unexpected badge: \(label(of: "Rückruf Steuerberater"))")
    }

    func testCancellingOrConfirmingCurrentFollowUpDateLeavesTaskUnchanged() {
        openTasks()
        let title = "Vertrag zurückschicken"
        let task = row(title)
        _ = scrollClearOfTabBar(task)
        let originalLabel = task.label
        let sheet = app.navigationBars["Nachfassen am"].firstMatch
        for action in ["Abbrechen", "Übernehmen"] {
            openMenu(of: title)
            menuButton("Nachfassen verschieben").tap()
            onScreen(label: "Datum wählen …").tap()
            XCTAssertTrue(sheet.fastWaitForExistence(timeout: Self.timeout))
            XCTAssertTrue(app.datePickers.firstMatch.buttons.firstMatch.isHittable)
            tapButton(action)
            waitUntilGone(sheet)
            XCTAssertEqual(task.label, originalLabel)
            XCTAssertFalse(undoButtons.firstMatch.exists)
        }
    }

    func testAuditFollowUpDatePickerLargestTextAndDark() throws {
        openTasks()
        openMenu(of: "Rückruf Steuerberater")
        menuButton("Nachfassen verschieben").tap()
        onScreen(label: "Datum wählen …").tap()
        let sheet = app.navigationBars["Nachfassen am"].firstMatch
        XCTAssertTrue(sheet.fastWaitForExistence(timeout: Self.timeout))
        let date = app.datePickers.firstMatch.buttons.firstMatch
        XCTAssertTrue(date.isHittable)
        XCTAssertFalse(date.label.isEmpty)
        XCTAssertTrue(app.buttons["Abbrechen"].firstMatch.isHittable)
        XCTAssertTrue(app.buttons["Übernehmen"].firstMatch.isHittable)
        try AuditAllowlist.audit(app, screen: "AX5/dark Nachfassen am", for: [.textClipped, .contrast])
    }

    func testSwipeBackAndSwipeFollowUp() {
        openTasks()
        _ = scrollClearOfTabBar(row("Angebot Druckerei prüfen"))
        row("Angebot Druckerei prüfen").swipeRight()
        XCTAssertTrue(app.buttons["Zurück"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The swipe offers no \"Zurück\"")
        XCTAssertFalse(app.buttons["Heute"].firstMatch.exists, "A waiting row still offers \"Heute\"")
        // Swiping another row closes the first one.
        _ = scrollClearOfTabBar(row("Rückruf Steuerberater"))
        row("Rückruf Steuerberater").swipeLeft()
        XCTAssertTrue(app.buttons["Nachfassen"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The swipe offers no \"Nachfassen\"")
        XCTAssertFalse(app.buttons["Verschieben"].firstMatch.exists, "A waiting row still offers \"Verschieben\"")
    }

    func testAnswerDialogAudit() throws {
        openTasks()
        askAnswer(for: "Angebot Druckerei prüfen")
        _ = dialogButton("Heute einplanen")
        let question = app.staticTexts["Wie geht es weiter?"].firstMatch
        XCTAssertTrue(question.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Angebot Druckerei prüfen"].firstMatch.exists)
        let person = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Anna Weber")).firstMatch
        XCTAssertTrue(person.exists && person.isHittable, "The reply must identify the person we are waiting for")
        try audit("Antwort erhalten (Dialog)")
        app.navigationBars["Antwort erhalten"].buttons["Abbrechen"].firstMatch.tap()
        waitUntilGone(question)
        XCTAssertTrue(label(of: "Angebot Druckerei prüfen").contains("wartet auf Anna Weber"),
                      "Cancel must preserve the waiting mark")
    }
}
