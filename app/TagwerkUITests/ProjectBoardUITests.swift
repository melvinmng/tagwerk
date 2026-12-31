import XCTest

/// Shared steps of the board UI tests: the board of "Beispiel-Projekt" and of a reminder list, its column bar and its cards.
@MainActor
class ProjectBoardUITestCase: ProjectProgressUITestCase {
    // MARK: Steps

    /// The overview, the page of the project and its row "Board", opened.
    func openBoard(_ project: String, file: StaticString = #filePath, line: UInt = #line) {
        openOverview(file: file, line: line)
        openProject(project, file: file, line: line)
        let entry = app.descendants(matching: .any)[AccessibilityID.ProjectBoard.entryRow].firstMatch
        scrollTo(entry, what: "The row Board", file: file, line: line)
        entry.tap()
        XCTAssertTrue(app.navigationBars["Board"].fastWaitForExistence(timeout: Self.timeout), "The board did not open", file: file, line: line)
    }

    /// An entry of the column bar, by the id of its column ("option:O_ready", "open", "done").
    func column(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[AccessibilityID.ProjectBoard.column(id)].firstMatch
    }

    func card(_ title: String) -> XCUIElement {
        app.descendants(matching: .any)[AccessibilityID.ProjectBoard.card(title)].firstMatch
    }

    /// Chooses a column of the bar and waits until it is the chosen one.
    func choose(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        chooseBoardColumn(id, pickerEntry: id, file: file, line: line)
    }

    func count(of id: String) -> String {
        (column(id).value as? String) ?? ""
    }

    let ready = "option:O_ready"
    let progress = "option:O_progress"
    let blocked = "option:O_blocked"
    let done = "option:O_done"
}

/// The board of a project (#355). The UI test mode serves "Beispiel-Projekt" with the board of a GitHub view (column field "Status": Ohne
/// Status, Backlog, Ready, In progress, Blocked, Review, Done; fixed cards, see `ProjectProgressSources.demo`) and the reminder list
/// "Privat & Haushalt" with the two columns Offen and Erledigt. Two moves have fixed outcomes: "Widget-Größen prüfen" cannot be moved to
/// "Blocked" (no connection), and "App-Sperre im Fokus-Modus" cannot be closed (no right in its repository).
final class ProjectBoardUITests: ProjectBoardUITestCase {
    /// Moves a card through its menu "•••": the entry of the column is the item with that name (the entries of the bar have an
    /// identifier, the items of the menu have none).
    private func move(_ title: String, to columnName: String, file: StaticString = #filePath, line: UInt = #line) {
        let menu = app.descendants(matching: .any)[AccessibilityID.ProjectBoard.cardMenu(title)].firstMatch
        XCTAssertTrue(menu.fastWaitForExistence(timeout: Self.timeout), "The card \(title) has no menu", file: file, line: line)
        menu.tap()
        let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND identifier == ''", columnName)).firstMatch
        XCTAssertTrue(item.fastWaitForExistence(timeout: Self.timeout), "The menu has no entry \(columnName)\n\(app.debugDescription)", file: file, line: line)
        item.tap()
    }

    // MARK: Tests

    func testBoardOpensFromTheProjectPageAndListsTheColumns() throws {
        openBoard("Beispiel-Projekt")
        for (id, name) in [("noValue", "Ohne Status"), ("option:O_backlog", "Backlog"), (ready, "Ready"), (progress, "In progress"),
                           (blocked, "Blocked"), ("option:O_review", "Review"), (done, "Done")] {
            XCTAssertTrue(column(id).fastWaitForExistence(timeout: Self.timeout), "The bar has no column \(name)")
            XCTAssertEqual(column(id).label, name)
        }
        XCTAssertTrue(column(ready).isSelected, "The first column with cards is not chosen")
        try Self.exportLayout(app, screen: "Projekte › Board")
        XCTAssertTrue(card("Sprachmodell wechseln").fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(card("Widget-Größen prüfen").exists)
        // One entry is one button: the name is its label and the number its value. There is no second button and no element that reads
        // "Ready, 2" (the `Button` with an outer label made one; the texts inside the entry are children of the one button).
        let buttons = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ready"))
        XCTAssertEqual(buttons.count, 1, "The entry Ready is more than one button: \(buttons.allElementsBoundByIndex.map(\.label))")
        XCTAssertEqual(buttons.firstMatch.identifier, AccessibilityID.ProjectBoard.column(ready))
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Ready, 2")).firstMatch.exists,
                       "A second element reads the name and the number of the entry as one text")
        XCTAssertTrue(count(of: ready).contains("2"), "The entry Ready does not say 2 cards: \(count(of: ready))")
    }

    func testChoosingAColumnShowsItsCards() {
        openBoard("Beispiel-Projekt")
        choose(progress)
        XCTAssertTrue(card("Projektfortschritt").fastWaitForExistence(timeout: Self.timeout))
        waitUntilGone(card("Sprachmodell wechseln"))
        choose("option:O_review")
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.ProjectBoard.emptyColumn].firstMatch
            .fastWaitForExistence(timeout: Self.timeout), "The empty column does not say so")
        waitUntilGone(card("Projektfortschritt"))
    }

    func testCardsShowTheFieldsOfTheView() {
        openBoard("Beispiel-Projekt")
        let label = card("Sprachmodell wechseln")
        XCTAssertTrue(label.fastWaitForExistence(timeout: Self.timeout))
        let summary = label.label
        for part in ["Nummer 301", "melvinmng", "Schätzung 2 h", "Priority: P2", "Spalte Ready"] {
            XCTAssertTrue(summary.contains(part), "The card does not name \(part): \(summary)")
        }
        // The fixture has the repository label "ai". Only the issue detail should expose it.
        XCTAssertFalse(summary.components(separatedBy: CharacterSet.alphanumerics.inverted).contains("ai"),
                       "VoiceOver exposed a repository label on the board: \(summary)")
        XCTAssertFalse(app.staticTexts["ai"].exists, "The board exposes a repository label")
    }

    func testMovingACardChangesBothColumns() {
        openBoard("Beispiel-Projekt")
        XCTAssertTrue(card("Sprachmodell wechseln").fastWaitForExistence(timeout: Self.timeout))
        move("Sprachmodell wechseln", to: "In progress")
        waitUntilGone(card("Sprachmodell wechseln"))
        eventually("The entry Ready does not show 1 card") { self.count(of: self.ready).contains("1") }
        eventually("The entry In progress does not show 2 cards") { self.count(of: self.progress).contains("2") }
        choose(progress)
        XCTAssertTrue(card("Sprachmodell wechseln").fastWaitForExistence(timeout: Self.timeout))
    }

    func testMovingToDoneClosesTheIssue() {
        openBoard("Beispiel-Projekt")
        XCTAssertTrue(card("Sprachmodell wechseln").fastWaitForExistence(timeout: Self.timeout))
        move("Sprachmodell wechseln", to: "Done")
        waitUntilGone(card("Sprachmodell wechseln"))
        choose(done)
        let closed = card("Sprachmodell wechseln")
        XCTAssertTrue(closed.fastWaitForExistence(timeout: Self.timeout), "The card is not in Done")
        XCTAssertTrue(closed.label.contains("erledigt"), "The card of the closed issue does not say so: \(closed.label)")
        // Out of Done again: the issue is open.
        move("Sprachmodell wechseln", to: "Ready")
        waitUntilGone(card("Sprachmodell wechseln"))
        choose(ready)
        let reopened = card("Sprachmodell wechseln")
        XCTAssertTrue(reopened.fastWaitForExistence(timeout: Self.timeout), "The card is not back in Ready")
        XCTAssertFalse(reopened.label.contains("erledigt"), "The reopened issue is still marked as done: \(reopened.label)")
    }

    func testAFailedMoveReturnsTheCardAndSaysWhy() {
        openBoard("Beispiel-Projekt")
        XCTAssertTrue(card("Widget-Größen prüfen").fastWaitForExistence(timeout: Self.timeout))
        move("Widget-Größen prüfen", to: "Blocked")
        let alert = app.alerts["Verschieben nicht möglich"]
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout), "The failed move shows no alert")
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Keine Verbindung")).firstMatch.exists,
                      "The alert does not give the reason")
        alert.buttons["OK"].tap()
        waitUntilGone(alert)
        XCTAssertTrue(card("Widget-Größen prüfen").exists, "The card did not come back to Ready")
        XCTAssertTrue(count(of: ready).contains("2"), "Ready does not show 2 cards again: \(count(of: ready))")
        XCTAssertTrue(count(of: blocked).contains("1"), "Blocked shows another number: \(count(of: blocked))")
    }

    func testMovingToDoneWithoutPermissionIsRefused() {
        openBoard("Beispiel-Projekt")
        choose(blocked)
        XCTAssertTrue(card("App-Sperre im Fokus-Modus").fastWaitForExistence(timeout: Self.timeout))
        move("App-Sperre im Fokus-Modus", to: "Done")
        let alert = app.alerts["Verschieben nicht möglich"]
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout), "The refused move shows no alert")
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "melvinmng/tagwerk-beispiel")).firstMatch.exists,
                      "The alert does not name the repository")
        alert.buttons["OK"].tap()
        waitUntilGone(alert)
        XCTAssertTrue(card("App-Sperre im Fokus-Modus").exists, "The card left Blocked")
        XCTAssertTrue(count(of: done).contains("4"), "Done shows another number: \(count(of: done))")
    }

    func testReminderListHasOpenAndDone() {
        openBoard("Privat & Haushalt")
        XCTAssertTrue(column("open").fastWaitForExistence(timeout: Self.timeout), "The bar has no column Offen")
        XCTAssertEqual(column("open").label, "Offen")
        XCTAssertEqual(column("done").label, "Erledigt")
        XCTAssertTrue(card("Geschenk besorgen").fastWaitForExistence(timeout: Self.timeout))
        move("Geschenk besorgen", to: "Erledigt")
        waitUntilGone(card("Geschenk besorgen"))
        eventually("The entry Erledigt does not show 3 cards") { self.count(of: "done").contains("3") }
        choose("done")
        XCTAssertTrue(card("Geschenk besorgen").fastWaitForExistence(timeout: Self.timeout), "The card is not in Erledigt")
    }

    func testDraggingACardOntoAColumnMovesIt() {
        openBoard("Beispiel-Projekt")
        let source = card("Sprachmodell wechseln")
        XCTAssertTrue(source.fastWaitForExistence(timeout: Self.timeout))
        let target = column(progress)
        XCTAssertTrue(target.fastWaitForExistence(timeout: Self.timeout))
        // The card has a context menu and a drag, and both start from the same long press: after the card has been lifted, the menu
        // "Verschieben nach" opens unless the finger has started to move. When the menu wins, the card stays and the drop never happens:
        // the recording of CI run 48160785056 (hold 1.5 s) shows the menu open while the finger is dragged, and the same happened in
        // the failures of the probe series with other holds. Whether the drag or the menu wins depends on the hold, measured on the CI
        // runners with the same slow drag (passed of runs): 0.35 s 3 of 12, 0.45 s 9 of 12, 0.5 s 19 of 20, 0.55 s 12 of 12,
        // 0.7 s 1 of 8, 1.0 s 4 of 8, 1.5 s 8 of 8 (and one failure under load in run 48160785056). The drag rests on the bar
        // entry, so the entry reports itself as targeted before the finger lifts.
        //
        // The second cause is the load of the runner: in one run of 16 the card was lifted, but the finger events of the slow drag did
        // not reach the bar entry (no outline, no drop; the recording shows the card dropping back where it was). A drop that does
        // not happen changes nothing, so the gesture is made once more, as a user would; the log says when that was needed.
        for attempt in 1...2 {
            source.press(forDuration: 0.55, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 1.0)
            if source.fastWaitForNonExistence(timeout: attempt == 1 ? 6 : Self.timeout) { break }
            print("The drag of the board card did not drop (attempt \(attempt) of 2)")
            // A menu that opened instead of the drag closes with a tap on the title of the page.
            if app.staticTexts["Verschieben nach"].exists { app.navigationBars["Board"].staticTexts["Board"].tap() }
        }
        waitUntilGone(card("Sprachmodell wechseln"))
        eventually("The entry In progress does not show 2 cards") { self.count(of: self.progress).contains("2") }
    }
}
