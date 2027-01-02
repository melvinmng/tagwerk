import XCTest

final class HabitUITests: UITestCase {
    override var launchesInSetUp: Bool { false }

    private func stateValue(of row: XCUIElement) -> String { (row.value as? String) ?? "" }

    private func openListWithAllSuggestions() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.habits"])
        tapButton("Gewohnheiten auswählen")
        let suggestions = app.navigationBars["Gewohnheiten auswählen"]
        XCTAssertTrue(suggestions.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Übernehmen")
        waitUntilGone(suggestions)
        XCTAssertTrue(app.staticTexts["10 aktiv"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testNewHabitSurvivesSwipeAndKeepEditingUntilDiscarded() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.habits"])
        tapButton("Gewohnheit anlegen")
        let editor = app.navigationBars["Neue Gewohnheit"]
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: Self.timeout))
        name.tap()
        name.typeText("Dehnen\n")
        waitUntilGone(app.keyboards.firstMatch)
        editor.swipeDown()
        waitUntilScreenIsStable()
        XCTAssertTrue(editor.buttons["Abbrechen"].isHittable)
        editor.buttons["Abbrechen"].tap()
        let alert = app.alerts["Änderungen verwerfen?"]
        XCTAssertTrue(alert.waitForExistence(timeout: Self.timeout))
        alert.buttons["Weiterbearbeiten"].tap()
        waitUntilGone(alert)
        XCTAssertEqual(name.value as? String, "Dehnen")
        editor.buttons["Abbrechen"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: Self.timeout))
        alert.buttons["Verwerfen"].tap()
        waitUntilGone(editor)
        XCTAssertFalse(app.buttons["Dehnen"].exists)
    }

    func testRestoringSourceClosesUnnamedHabitWithoutConfirmation() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.habits"])
        tapButton("Gewohnheit anlegen")
        let editor = app.navigationBars["Neue Gewohnheit"]
        XCTAssertTrue(editor.waitForExistence(timeout: Self.timeout))
        let movement = app.buttons["habit.source.movement"]
        dragUntilClearOfBars(movement, towardsTopWhileAbsent: false, what: "Movement source")
        movement.tap()
        eventually("Movement should be selected") { movement.isSelected }
        XCTAssertFalse(editor.buttons["Fertig"].isEnabled)
        editor.buttons["Abbrechen"].tap()
        let alert = app.alerts["Änderungen verwerfen?"]
        XCTAssertTrue(alert.waitForExistence(timeout: Self.timeout))
        alert.buttons["Weiterbearbeiten"].tap()
        waitUntilGone(alert)
        XCTAssertTrue(movement.isSelected)
        let manual = app.buttons["habit.source.manual"]
        dragUntilClearOfBars(manual, towardsTopWhileAbsent: true, what: "Manual source")
        manual.tap()
        eventually("Manual check should be restored") { manual.isSelected }
        editor.buttons["Abbrechen"].tap()
        waitUntilGone(editor)
        XCTAssertFalse(alert.exists)
    }

    func testDiscardingPauseKeepsHabitActiveAndDeletionStillRequiresConfirmation() {
        openListWithAllSuggestions()
        let row = app.buttons["Tag reflektieren"].firstMatch
        let editor = app.navigationBars["Gewohnheit"]
        let pause = app.switches["habit.pause"].firstMatch
        onScreen(label: "Tag reflektieren").tap()
        XCTAssertTrue(editor.waitForExistence(timeout: Self.timeout))
        dragUntilClearOfBars(pause, towardsTopWhileAbsent: false, what: "Pause switch")
        setSwitchByDragging(pause, to: true)
        editor.buttons["Abbrechen"].tap()
        let alert = app.alerts["Änderungen verwerfen?"]
        XCTAssertTrue(alert.waitForExistence(timeout: Self.timeout))
        alert.buttons["Verwerfen"].tap()
        waitUntilGone(editor)
        eventually("Discarding should leave the habit active") {
            row.exists && row.isHittable && self.stateValue(of: row).hasSuffix("Aktiv")
        }
        row.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: Self.timeout))
        dragUntilClearOfBars(pause, towardsTopWhileAbsent: false, what: "Pause switch")
        setSwitchByDragging(pause, to: true)
        let delete = app.buttons["Gewohnheit löschen"]
        // The tab bar behind the sheet does not obscure the last row of the editor.
        scrollTo(delete)
        delete.tap()
        XCTAssertTrue(app.staticTexts["Gewohnheit löschen?"].waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(alert.exists)
        tapButton("Löschen")
        waitUntilGone(editor)
        waitUntilGone(row)
        XCTAssertTrue(app.staticTexts["9 aktiv"].waitForExistence(timeout: Self.timeout))
    }

    func testSwipePausesAndResumesWithoutOpeningEditor() {
        openListWithAllSuggestions()

        let row = app.buttons["Tag reflektieren"].firstMatch
        eventually("The first habit should be active") {
            row.exists && row.isHittable && self.stateValue(of: row).hasSuffix("Aktiv")
        }
        for (action, status, count) in [("Pausieren", "pausiert", 9), ("Fortsetzen", "Aktiv", 10)] {
            row.swipeLeft()
            tapButton(action)
            XCTAssertTrue(app.staticTexts["\(count) aktiv"].fastWaitForExistence(timeout: Self.timeout))
            eventually("The habit should announce its source and current status") {
                row.exists && row.isHittable && self.stateValue(of: row).hasSuffix("Tagesabschluss erledigt · \(status)")
            }
            XCTAssertFalse(app.navigationBars["Gewohnheit"].exists)
        }
    }

    func testAddPauseAndResumeAfterAdoptingAllSuggestions() {
        openListWithAllSuggestions()
        XCTAssertFalse(app.buttons["Gewohnheiten auswählen"].exists)

        let add = onScreen(label: "Gewohnheit anlegen")
        XCTAssertTrue(add.isEnabled)
        add.tap()
        let name = app.textFields["Name"]
        XCTAssertTrue(name.fastWaitForExistence(timeout: Self.timeout))
        let done = app.navigationBars["Neue Gewohnheit"].buttons["Fertig"]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(done.isEnabled)
        let manual = app.buttons["Von Hand abhaken"]
        XCTAssertTrue(manual.fastWaitForExistence(timeout: Self.timeout) && manual.isEnabled && manual.isSelected)
        let movement = app.buttons["habit.source.movement"]
        XCTAssertTrue(movement.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(movement.isEnabled)
        XCTAssertTrue(stateValue(of: movement).contains("Belegt durch „Bewegung“ (aktiv)"))
        name.tap()
        name.typeText("Dehnen\n")
        eventually("A named habit must be savable") { done.isEnabled }
        done.tap()
        waitUntilGone(app.navigationBars["Neue Gewohnheit"])
        XCTAssertTrue(app.staticTexts["11 aktiv"].fastWaitForExistence(timeout: Self.timeout))

        for (shouldPause, expectedCount) in [(true, 10), (false, 11)] {
            let firstHabit = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Tag reflektieren")).firstMatch
            eventually("The first suggestion is missing from the list") { firstHabit.exists && firstHabit.isHittable }
            XCTAssertEqual(self.stateValue(of: firstHabit).hasSuffix("pausiert"), !shouldPause)
            firstHabit.tap()
            let editor = app.navigationBars["Gewohnheit"]
            XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
            let pause = app.switches["habit.pause"].firstMatch
            dragUntilClearOfBars(pause, towardsTopWhileAbsent: false, what: "Pause switch")
            XCTAssertEqual(pause.label, "Pausieren")
            setSwitchByDragging(pause, to: shouldPause)
            let save = editor.buttons["Fertig"]
            XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout) && save.isEnabled)
            save.tap()
            waitUntilGone(editor)
            XCTAssertTrue(app.staticTexts["\(expectedCount) aktiv"].fastWaitForExistence(timeout: Self.timeout))
            eventually("The saved pause state is missing from the habit row") {
                firstHabit.exists && self.stateValue(of: firstHabit).hasSuffix("pausiert") == shouldPause
            }
        }
    }

    func testSearchingWhileEditingAllowsPausingAndRestoresTheListOrder() {
        openListWithAllSuggestions()
        let first = app.buttons["Tag reflektieren"].firstMatch
        let second = app.buttons["Bett machen"].firstMatch
        let field = adaptiveListSearchField
        XCTAssertTrue(second.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Bearbeiten")
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("abschluss\n")
        waitUntilGone(second)
        eventually("The automatic source should match the first habit") { first.exists && first.isHittable }

        waitUntilScreenIsStable()
        XCTAssertFalse(app.buttons["Bearbeiten"].exists)
        first.swipeLeft()
        tapButton("Pausieren")
        eventually("The paused habit should stay in the results") {
            first.exists && self.stateValue(of: first).hasSuffix("pausiert")
        }
        replaceText(of: field, with: "zzzx")
        waitUntilGone(first)
        let empty = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "zzzx")).firstMatch
        XCTAssertTrue(empty.fastWaitForExistence(timeout: Self.timeout))

        replaceText(of: field, with: "reflekt")
        XCTAssertTrue(first.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(second.exists)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "reflekt".count))
        eventually("Clearing the query should restore both habits in their original order") {
            first.exists && second.exists && first.frame.minY < second.frame.minY
        }
    }

    /// A habit fulfilled by the wrap-up of the day: it is created in the sheet, the wrap-up is closed, then the check is tapped.
    func testTapOnAutomaticHabitShowsHintAndKeepsCheck() throws {
        launchApp()
        tab("Erfassen")
        captureButton("Gewohnheit anlegen").tap()
        let name = app.textFields["Name"]
        XCTAssertTrue(name.fastWaitForExistence(timeout: Self.timeout), "The habit sheet did not open")
        try Self.exportLayout(app, screen: "Gewohnheiten › Anlegen")
        name.tap()
        // The return key closes the keyboard, so it does not cover the rows below.
        name.typeText("Tag abschließen\n")
        let source = app.buttons["Tagesabschluss erledigt"]
        scrollTo(source)
        // The swipe has to come to rest, and the keyboard of the name field has to be gone, before the row is hit.
        waitUntilScreenIsStable()
        source.tap()
        eventually("The source was not selected") { source.isSelected }
        tapButton("Fertig")
        waitUntilGone(app.navigationBars["Neue Gewohnheit"])

        // Before the wrap-up the source is open and ticks the habit by itself.
        let open = captureButton("Tag abschließen")
        XCTAssertTrue(stateValue(of: open).hasPrefix("offen, hakt sich selbst ab"), "The open automatic row names its state: \(stateValue(of: open))")

        // The evening card precedes the habit. A partially visible card can be hittable under the header.
        let evening = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tagesabschluss")).firstMatch
        for _ in 0..<8 {
            waitUntilScreenIsStable()
            if evening.exists, evening.isHittable, evening.frame.minY >= app.navigationBars.firstMatch.frame.maxY { break }
            dragPageSlowly(by: app.frame.height * 0.3)
        }
        XCTAssertTrue(evening.exists && evening.isHittable)
        XCTAssertGreaterThanOrEqual(evening.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        evening.tap()
        XCTAssertTrue(app.navigationBars["Tagesabschluss"].fastWaitForExistence(timeout: Self.timeout), "The evening sheet did not open")
        tapButton("Abschließen")
        waitUntilGone(app.navigationBars["Tagesabschluss"])

        eventually("The row is fulfilled automatically") { self.stateValue(of: self.captureButton("Tag abschließen")).hasPrefix("automatisch erfüllt") }
        // The hint appears under the list: scroll the row up first, so that there is room below it on the screen.
        dragPage(towardsTop: false)
        waitUntilScreenIsStable()
        // The check mark is the button of the row, at its left edge; the middle of the row opens nothing. The mark image is
        // tapped itself: a fixed offset into the row (8 % of its width) landed just left of it.
        captureButton("Tag abschließen").images["checkmark.circle.fill"].tap()
        let hint = app.staticTexts["Automatisch erfüllt durch den Tagesabschluss. Lässt sich nicht abwählen."]
        XCTAssertTrue(hint.fastWaitForExistence(timeout: Self.timeout), "The hint did not show")
        XCTAssertTrue(stateValue(of: captureButton("Tag abschließen")).hasPrefix("automatisch erfüllt"), "The check must stay")
    }

    func testInfoTapTargetAtNormalTextSize() {
        launchApp()
        checkInfoTapTarget()
    }

    func testInfoTapTargetAtLargeTextSize() {
        launchApp(extraArguments: ["-TagwerkUITestTextSize", "accessibility3"])
        checkInfoTapTarget()
    }

    private func checkInfoTapTarget() {
        tab("Erfassen")
        captureButton("Gewohnheit anlegen").tap()
        let name = app.textFields["Name"]
        XCTAssertTrue(name.fastWaitForExistence(timeout: Self.timeout))
        name.tap()
        name.typeText("Lesen\n")
        tapButton("Fertig")
        waitUntilGone(app.navigationBars["Neue Gewohnheit"])

        for offset in [CGVector(dx: -20, dy: -20), CGVector(dx: 20, dy: 20)] {
            let row = captureButton("Lesen")
            let initialState = stateValue(of: row)
            let info = row.buttons["info.circle"]
            XCTAssertTrue(info.exists, "The habit info button is missing")
            dragUntilClearOfBars(info, towardsTopWhileAbsent: false, what: "Habit info button")
            XCTAssertGreaterThanOrEqual(info.frame.width, Self.minimumTapTarget)
            XCTAssertGreaterThanOrEqual(info.frame.height, Self.minimumTapTarget)
            info.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(offset).tap()
            XCTAssertTrue(app.navigationBars["Gewohnheit"].fastWaitForExistence(timeout: Self.timeout),
                          "Tapping inside the info target must open the habit")
            tapButton("Abbrechen")
            waitUntilGone(app.navigationBars["Gewohnheit"])
            XCTAssertEqual(stateValue(of: captureButton("Lesen")), initialState, "Opening the habit must not toggle it")
        }
    }
}
