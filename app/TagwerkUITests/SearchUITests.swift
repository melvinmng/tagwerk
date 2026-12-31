import XCTest

final class SearchUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        if name.contains("Shopping") { return ["-TagwerkUITestFailFirstSearchCheckOff"] }
        if name.contains("FutureBlock") {
            // The probe seeds tomorrow's block with the reminder's committed ID.
            let readOnly = name.contains("ReadOnly") ? ["-TagwerkUITestReadOnlyCalendar", "Demo Tagwerk"] : []
            return Self.morningClockArguments + ["-TagwerkUITestProbe", "displaced"] + readOnly
        }
        return name.contains("LargeText") ? ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] : []
    }

    func testShoppingCircleRetriesAndUndoRestoresTheHit() {
        exerciseShoppingRetry(usingMenu: false)
    }

    func testShoppingMenuCanCancelThenCheckOffWithoutOpeningTheList() {
        exerciseShoppingRetry(usingMenu: true)
    }

    private func exerciseShoppingRetry(usingMenu: Bool) {
        openShoppingList()
        let input = app.textFields["Artikel hinzufügen"].firstMatch
        input.tap()
        input.typeText("Testmilch\n")
        waitFor("Testmilch, nicht erledigt")
        app.navigationBars["Einkaufsliste"].buttons.element(boundBy: 0).tap()
        waitUntilGone(input)
        tab("Planen")
        openSearch(typing: "Testmilch\n")
        waitUntilGone(app.keyboards.firstMatch)
        let hit = app.buttons[AccessibilityID.Search.shoppingHit("Testmilch")].firstMatch
        let circle = app.buttons[AccessibilityID.Search.shoppingCheck("Testmilch")].firstMatch
        let query = app.textFields["Suchen"].firstMatch
        let undo = app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")).firstMatch
        guard hit.waitForExistence(timeout: Self.timeout), circle.waitForExistence(timeout: Self.timeout) else {
            return XCTFail("Missing shopping result or completion control")
        }
        XCTAssertFalse(hit.frame.intersects(circle.frame))
        XCTAssertGreaterThanOrEqual(circle.frame.width, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(circle.frame.height, Self.minimumTapTarget)
        func checkOff() {
            if usingMenu {
                hit.press(forDuration: 1)
                let action = app.buttons["Abhaken"].firstMatch
                guard action.waitForExistence(timeout: Self.timeout) else { return XCTFail("Missing menu action") }
                action.tap()
            } else {
                circle.tap()
            }
        }
        checkOff()
        let alert = app.alerts["Einkaufsliste"].firstMatch
        guard alert.waitForExistence(timeout: Self.timeout) else { return XCTFail("Missing write failure") }
        XCTAssertTrue(alert.staticTexts["„Testmilch“ konnte nicht abgehakt werden."].exists)
        XCTAssertTrue(alert.buttons["Erneut versuchen"].exists)
        if usingMenu {
            alert.buttons["Abbrechen"].tap()
            waitUntilGone(alert)
            XCTAssertTrue(hit.isHittable)
            XCTAssertEqual(query.value as? String, "Testmilch")
            XCTAssertFalse(input.exists)
            XCTAssertFalse(undo.exists)
            checkOff()
        } else {
            alert.buttons["Erneut versuchen"].tap()
        }
        guard undo.waitForExistence(timeout: Self.timeout) else { return XCTFail("No shopping undo after retry") }
        waitUntilGone(hit)
        XCTAssertFalse(input.exists)
        XCTAssertEqual(query.value as? String, "Testmilch")
        undo.tap()
        XCTAssertTrue(hit.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(query.value as? String, "Testmilch")
        hit.tap()
        XCTAssertTrue(input.waitForExistence(timeout: Self.timeout), "The title must still open the shopping list")
        waitFor("Testmilch, nicht erledigt")
    }

    private func openLargeTextTaskResult(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        openSearch(typing: "Karteikarten\n")
        let hit = app.buttons[AccessibilityID.Tasks.row("Karteikarten")].firstMatch
        let filter = app.buttons["Alle"].firstMatch
        // Return dismisses the keyboard while the list lays out the matching rows. XCTest can
        // fail outright if asked for an activation point before the row has settled.
        waitUntilGone(app.keyboards.firstMatch, file: file, line: line)
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout), "Missing task result", file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
        eventually("No result fits below the large filters", file: file, line: line) {
            guard hit.exists, filter.exists else { return false }
            let frame = hit.frame
            return !frame.isEmpty && frame.midY > filter.frame.maxY
                && self.app.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) && hit.isHittable
        }
        return hit
    }

    func testLargeTextKeepsTheFirstHitVisibleBelowFilters() throws {
        let hit = openLargeTextTaskResult()
        let query = app.textFields["Suchen"].firstMatch
        XCTAssertEqual(query.value as? String, "Karteikarten")
        XCTAssertGreaterThan(query.frame.width, app.frame.width / 2, "The cancel button squeezed out the query")
        let cancel = app.buttons["Abbrechen"].firstMatch
        XCTAssertTrue(cancel.isHittable)
        XCTAssertLessThanOrEqual(query.frame.maxX, cancel.frame.minX)
        let filter = app.buttons["Alle"].firstMatch
        XCTAssertTrue(filter.isHittable)
        XCTAssertGreaterThanOrEqual(filter.frame.height, 43.5)
        XCTAssertLessThan(filter.frame.height, app.frame.height / 8)
        let last = app.buttons["Aufgaben"].firstMatch
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThanOrEqual(last.frame.maxX, app.frame.maxX - 8, "The last search filter runs off the screen")
        XCTAssertGreaterThan(hit.frame.midY, filter.frame.maxY)
        try Self.exportLayout(app, screen: "AX3-dark-Suche-Treffer")
        hit.tap()
        let editor = app.textFields[AccessibilityID.Tasks.editorTitle].firstMatch
        guard editor.fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("Activating a task result must open the editor without completing the task")
        }
        XCTAssertEqual(editor.value as? String, "Karteikarten")
        XCTAssertFalse(app.buttons["Rückgängig"].firstMatch.exists)
        try Self.exportLayout(app, screen: "AX3-dark-Suche-Aufgabe geöffnet")
    }

    func testLargeTextCircleCompletesOnlyTheTaskAndUndoRestoresIt() throws {
        let row = openLargeTextTaskResult()
        let circle = app.buttons[AccessibilityID.Tasks.completion("Karteikarten")].firstMatch
        guard circle.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing completion control") }
        XCTAssertFalse(row.frame.intersects(circle.frame), "Opening and completing share an activation point")
        XCTAssertGreaterThanOrEqual(circle.frame.height, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(circle.frame.width, Self.minimumTapTarget)
        circle.tap()
        let undo = app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")).firstMatch
        guard undo.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("No undo after tapping the circle") }
        XCTAssertFalse(app.textFields[AccessibilityID.Tasks.editorTitle].firstMatch.exists)
        undo.tap()
        eventually("The task did not return to today") {
            row.exists && row.label.contains("heute") && !undo.exists
        }
        try Self.exportLayout(app, screen: "AX3/dark Suche › Kreis und Rückgängig")
    }

    func testSearchFindsTaskAndOpensIt() throws {
        // The magnifier of "Planen"; "Karteikarten" is a task of the demo data.
        openSearch(typing: "Karteikarten")
        let hit = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Karteikarten")].firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: 20), "The task is not among the hits")
        let keyboard = app.keyboards.firstMatch
        eventually("The filter bar or the keyboard hides the first search result") {
            hit.isHittable && (!keyboard.exists || hit.frame.midY < keyboard.frame.minY)
        }
        try Self.exportLayout(app, screen: "Suche › Treffer")
        hit.tap()
        // The editor sheet opens with the title of the task.
        let title = app.textFields[AccessibilityID.Tasks.editorTitle].firstMatch
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout), "The task sheet did not open")
        XCTAssertEqual(title.value as? String, "Karteikarten")
    }

    func testPlanFromSearchHit() {
        openSearch(typing: "Karteikarten")
        let hit = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Karteikarten")].firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: 20), "The task is not among the hits")
        hit.press(forDuration: 1.0)
        let tomorrow = app.buttons["Morgen"].firstMatch
        XCTAssertTrue(tomorrow.fastWaitForExistence(timeout: Self.timeout), "The menu has no entry \"Morgen\"")
        tomorrow.tap()
        // The sheet stays open; the menu now offers to show the planned task in the plan.
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout), "The search sheet closed after planning")
        hit.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Im Plan zeigen"].firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "The menu does not offer \"Im Plan zeigen\" after planning")
    }

    private func openFutureBlockDecision() -> XCUIElement {
        tapButton(AccessibilityID.EventProbe.discard)
        waitUntilGone(app.navigationBars["Terminprobe"])
        openSearch(typing: "Pretest\n")
        let hit = app.buttons[AccessibilityID.Tasks.row("Pretest vorbereiten")].firstMatch
        // Submitting the query dismisses the keyboard while the list lays out the new row.
        // Asking for an activation point during that transition can fail inside XCTest.
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        eventually("Missing task with tomorrow's block") {
            guard let frame = try? hit.snapshot().frame, !frame.isEmpty,
                  app.frame.contains(frame) else { return false }
            return hit.isHittable
        }
        hit.press(forDuration: 1.0)
        onScreen(label: "Heute").tap()
        return hit
    }

    func testReadOnlyFutureBlockShowsErrorInSearch() {
        let hit = openFutureBlockDecision()
        onScreen(label: "Mitverschieben").tap()
        let unchangedDay = NSPredicate(format: "label CONTAINS %@", "Der geplante Tag bleibt unverändert.")
        let message = app.alerts.firstMatch.staticTexts.matching(unchangedDay).firstMatch
        XCTAssertTrue(message.fastWaitForExistence(timeout: Self.timeout), "Search did not report the failed move")
        tapButton("OK")
        waitUntilGone(message)
        // The probe seeds the event without assigning a day. A failed move must leave the task unplanned.
        eventually("The search hit did not return after the error") { hit.exists && hit.isHittable }
        hit.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["In Aufgaben zeigen"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["Im Plan zeigen"].firstMatch.exists)
    }

    func testDeleteFutureBlockFromSearchHit() {
        let hit = openFutureBlockDecision()
        let delete = onScreen(label: "Blöcke löschen")
        delete.tap()
        waitUntilGone(delete)

        eventually("The search hit did not return after confirmation") { hit.exists && hit.isHittable }
        hit.press(forDuration: 1.0)
        onScreen(label: "Im Plan zeigen").tap()
        waitUntilGone(app.textFields["Suchen"])
        waitForDayCaption("Heute")
    }

    func testStartFocusFromSearchHit() {
        openFocusFromSearch(largeText: false)
    }

    func testLargeTextFocusControlsRemainDistinctAfterPausing() throws {
        openFocusFromSearch(largeText: true)
        let stop = app.buttons[AccessibilityID.Focus.stop].firstMatch
        let pause = app.buttons[AccessibilityID.Focus.pause].firstMatch
        let done = app.buttons[AccessibilityID.Focus.done].firstMatch
        scrollTo(pause)
        XCTAssertEqual(pause.label, "Pausieren")
        pause.tap()
        eventually("The paused timer did not expose Resume") { pause.label == "Fortsetzen" }
        scrollTo(done)
        XCTAssertTrue(stop.exists && pause.exists && done.exists)
        XCTAssertLessThanOrEqual(stop.frame.maxY, pause.frame.minY)
        XCTAssertLessThanOrEqual(pause.frame.maxY, done.frame.minY)
        XCTAssertGreaterThanOrEqual(pause.frame.height, Self.minimumTapTarget)
        try AuditAllowlist.audit(app, screen: "AX3/dark Fokus › Pause", for: [.textClipped])
    }

    private func openFocusFromSearch(largeText: Bool) {
        openSearch(typing: largeText ? "Karteikarten\n" : "Karteikarten")
        let hit = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Karteikarten")].firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: 20), "The task is not among the hits")
        hit.press(forDuration: 1.0)
        // The menu entry names the planned minutes (FO3b); the start sheet follows it.
        onScreen(label: "Fokus starten · 25 min").tap()
        // The search sheet closes, the start sheet opens after it and starts the focus timer.
        // Found by identifier: in the morning the day start card behind the sheet has its own "Starten".
        let start = app.buttons[AccessibilityID.Focus.startSheetStart]
        XCTAssertTrue(start.fastWaitForExistence(timeout: Self.timeout), "The focus start sheet did not open")
        start.tap()
        XCTAssertTrue(app.navigationBars["Fokus-Timer"].fastWaitForExistence(timeout: Self.timeout), "The focus timer did not open")
        XCTAssertFalse(app.textFields["Suchen"].exists, "The search sheet is still open")
    }

    func testSearchOpensSettingsPage() {
        // "Pomodoro" is the setting "Pomodoro (Runden mit Pausen)" on the page "Fokus-Timer".
        openSearch(typing: "Pomodoro")
        let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Pomodoro (Runden")).firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout), "The setting is not among the hits")
        hit.tap()
        // The search sheet closes and the tab "Einstellungen" shows the page.
        XCTAssertTrue(app.navigationBars["Fokus-Timer"].fastWaitForExistence(timeout: Self.timeout), "The settings page did not open")
        XCTAssertFalse(app.textFields["Suchen"].exists, "The search sheet is still open")
        let timer = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Pomodoro")).firstMatch
        XCTAssertTrue(timer.fastWaitForExistence(timeout: Self.timeout))
        let initial = timer.value as? String
        tapSettingsSwitch(timer)
        eventually("Timer setting did not change") { timer.value as? String != initial }
    }
}
