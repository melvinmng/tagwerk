import XCTest

final class TaskFlowUITests: UITestCase {
    /// Pinned to the morning (09:30), so the morning card, the hour grid and the wrap-up give the same result at every hour of the day,
    /// also shortly before midnight.
    override var extraLaunchArguments: [String] {
        if name.contains("GroupedTaskRowsDark") { return Self.morningClockArguments + ["-TagwerkUITestDark"] }
        if name.contains("DueShortcutKeepsTime") { return ["-TagwerkUITestNow", "2026-12-28T09:30"] }
        let largeText = name.contains("DueShortcutsAtLargestText") ? ["-TagwerkUITestTextSize", "accessibility5"] : []
        // The probe seeds tomorrow's block with the committed reminder ID before the first task reload.
        let probe = name.contains("TodaySwipe") ? ["-TagwerkUITestProbe", "displaced"] : []
        return Self.morningClockArguments + largeText + probe
    }

    func testTodaySwipeAsksBeforeRemovingFutureBlocks() {
        tapButton(AccessibilityID.EventProbe.discard)
        waitUntilGone(app.navigationBars["Terminprobe"])
        tab("Aufgaben")
        let title = "Pretest vorbereiten"
        let row = app.descendants(matching: .any)[AccessibilityID.Tasks.row(title)].firstMatch
        _ = scrollClearOfTabBar(row)
        row.swipeRight()
        onScreen(label: "Heute").tap()

        let move = onScreen(label: "Mitverschieben")
        onScreen(label: "Blöcke löschen").tap()
        waitUntilGone(move)

        // The task is due tomorrow. Only today's new assignment puts it in today's untimed list.
        tab("Planen")
        showDayListFromControls()
        waitForDayCaption("Heute")
        revealPlannedTitle(title)
    }

    func testGroupedTaskRowsDark() throws {
        tab("Aufgaben")
        let rows = app.descendants(matching: .any)
        let first = rows[AccessibilityID.Tasks.row("Karteikarten")].firstMatch
        let second = rows[AccessibilityID.Tasks.row("Bericht überarbeiten")].firstMatch
        scrollTo(first)
        waitUntilScreenIsStable()
        XCTAssertTrue(first.isHittable)
        try Self.exportLayout(app, screen: "task-groups-dark")
        scrollTo(second)
        XCTAssertTrue(second.isHittable)
        try Self.exportLayout(app, screen: "task-groups-dark-scrolled")
    }

    func testCompletionInSelectionModeKeepsOtherSelectionAndOffersUndo() throws {
        tab("Aufgaben")
        tapButton("Auswählen")
        let all = app.descendants(matching: .any)
        let selected = all[AccessibilityID.Tasks.row("Karteikarten")].firstMatch
        let title = "Bericht überarbeiten"
        let complete = all[AccessibilityID.Tasks.completion(title)].firstMatch
        let row = all[AccessibilityID.Tasks.row(title)].firstMatch
        let count = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "1 ausgewählt")).firstMatch
        XCTAssertTrue(selected.fastWaitForExistence(timeout: Self.timeout))
        selected.tap()
        eventually("The first selection was not recorded") { count.exists && complete.exists && complete.isHittable }
        complete.tap()
        let undo = app.buttons["Rückgängig"].firstMatch
        eventually("The trailing action should complete just its own task") {
            !row.exists && undo.exists && undo.isHittable && selected.exists && count.exists
        }
        let actions = app.buttons["Aktionen"].firstMatch
        eventually("Undo must stay above the selection and leave its actions reachable") {
            actions.exists && actions.isHittable && undo.frame.maxY <= min(count.frame.minY, actions.frame.minY)
        }
        try Self.exportLayout(app, screen: "Aufgaben › Auswahl und Rückgängig")
        undo.tap()
        eventually("Undo should restore the task without discarding the selection") {
            row.exists && count.exists && selected.exists && !undo.exists
        }
    }

    func testNewTaskProtectsTextFromSwipeAndKeepsBothFieldsWhenEditingContinues() {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        typeIn("Titel", text: "Picknick")
        typeIn("Notiz", text: "Obst mitbringen")
        tapButton("Tastatur ausblenden")
        waitUntilGone(app.keyboards.firstMatch)

        let bar = app.navigationBars["Neue Aufgabe"].firstMatch
        let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        let cancel = bar.buttons["Abbrechen"].firstMatch
        eventually("The swipe dismissed the draft") { cancel.exists && cancel.isHittable }
        cancel.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout))
        alert.buttons["Weiterbearbeiten"].tap()
        waitUntilGone(alert)
        XCTAssertEqual(app.textFields["Titel"].firstMatch.value as? String, "Picknick")
        let note = app.descendants(matching: .any).matching(NSPredicate(format: "value == %@", "Obst mitbringen")).firstMatch
        XCTAssertTrue(note.exists, "The note was lost")
        XCTAssertTrue(app.buttons["Lokal"].firstMatch.isSelected)

        cancel.tap()
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout))
        alert.buttons["Verwerfen"].tap()
        waitUntilGone(bar)
    }

    func testCreateEditCompleteUndo() throws {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")

        // A local task: no calendar or reminder write, so the list of the demo data stays as it is.
        onScreen(label: "Lokal").tap()
        typeIn("Titel", text: "UI-Test Aufgabe")
        try Self.exportLayout(app, screen: "Aufgaben › Erstellen")
        tapButton("Hinzufügen")
        let created = app.descendants(matching: .any)[AccessibilityID.Tasks.row("UI-Test Aufgabe")]
        // A task without a due date sits at the end of the list, which builds its rows only when scrolled to. The row must lie clear of
        // the tab bar and is tapped at its centre: at the bottom edge a plain tap hit the completion circle and completed the task.
        scrollClearOfTabBar(created).tap()

        // Edit: change the title in the editor.
        replaceText(of: app.textFields[AccessibilityID.Tasks.editorTitle].firstMatch, with: "UI-Test Aufgabe geändert")
        try Self.exportLayout(app, screen: "Aufgaben › Bearbeiten")
        tapButton("Sichern")
        let edited = app.descendants(matching: .any)[AccessibilityID.Tasks.row("UI-Test Aufgabe geändert")]
        scrollTo(edited)
        waitUntilGone(created)

        // Complete with the swipe action; the capsule offers "Rückgängig".
        edited.swipeRight()
        tapButton("Erledigt")
        waitUntilGone(edited)
        tapButton("Rückgängig")
        scrollTo(edited)
    }

    /// A task that was planned for a day: "Erledigt" in the plan takes it off the day, and "Rückgängig" brings it back to that day
    /// (the plan forgot the day with the completion before). The task is a local one planned for tomorrow without a time and without
    /// a due date, so the plan shows it on that day only because of its planned day. The UI test mode keeps the capsule on screen,
    /// so the tap does not race the five seconds.
    func testUndoOfACompletedPlannedTaskBringsItBackToItsDay() {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        typeIn("Titel", text: "UI-Test Geplant")
        tapButton("Hinzufügen")
        let created = app.descendants(matching: .any)[AccessibilityID.Tasks.row("UI-Test Geplant")]
        // The menu of the row plans it for tomorrow; the source stays unchanged.
        scrollClearOfTabBar(created).press(forDuration: 1.0)
        onScreen(label: "Morgen").tap()

        tab("Planen")
        waitFor("Sprechstunde")
        showTomorrowInThePlan()
        revealPlannedTitle("UI-Test Geplant")

        // Complete it in the list with the swipe action; the plan forgets the day with the completion.
        tab("Aufgaben")
        let row = app.descendants(matching: .any)[AccessibilityID.Tasks.row("UI-Test Geplant")]
        scrollTo(row)
        row.swipeRight()
        tapButton("Erledigt")
        waitUntilGone(row)
        tab("Planen")
        waitForDayCaption("Morgen")
        waitUntilScreenIsStable()
        XCTAssertTrue(plannedTitle("UI-Test Geplant").fastWaitForNonExistence(timeout: Self.timeout),
                      "The completed task is still on the day")

        // The capsule of the list stays on screen in the UI test mode; undoing brings the task back to its day.
        tab("Aufgaben")
        tapButton("Rückgängig")
        showTomorrowInThePlan()
        revealPlannedTitle("UI-Test Geplant")
    }

    /// The plan of tomorrow as a list (the grid hides tasks without a time).
    private func showTomorrowInThePlan() {
        tab("Planen")
        showDayListFromControls()
        if !app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH[c] 'Morgen'")).allElementsBoundByIndex.contains(where: \.isHittable) {
            tapButton("Nächster Tag")
        }
        waitForDayCaption("Morgen")
    }

    /// Match only titles inside the day's list. The completion notice repeats the task name.
    private func plannedTitle(_ title: String) -> XCUIElement {
        app.cells.staticTexts.matching(NSPredicate(format: "label == %@", title)).firstMatch
    }

    private func revealPlannedTitle(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        waitUntilScreenIsStable(file: file, line: line)
        let entry = plannedTitle(title)
        dragUntilClearOfBars(entry, towardsTopWhileAbsent: false, what: title, file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
        XCTAssertTrue(isClearOfBars(entry), "The planned task is covered by a bar", file: file, line: line)
    }

    /// The row "Erinnerungen" appears in the sheet once a due date is set, shows the default and opens the selection page.
    func testNewTaskOffersRemindersOnceDueIsSet() {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        let reminders = app.descendants(matching: .any)[AccessibilityID.Tasks.newReminders].firstMatch
        XCTAssertFalse(reminders.exists, "The reminders row must not show before a due date is set")

        let due = app.switches["Fällig"].firstMatch
        XCTAssertTrue(due.fastWaitForExistence(timeout: Self.timeout), "The due switch is missing")
        // The switch sits at the right end of its row; a tap in the middle of the row does not reach it.
        // A tap that arrives while the sheet is still settling can be lost on a loaded runner (CI run 48571956977: the switch stayed off);
        // a tap that changed nothing is made once more, as a user would, and the log says so.
        for attempt in 1...3 {
            due.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            let deadline = Date().addingTimeInterval(attempt == 3 ? Self.timeout : 3)
            while Date() < deadline, (due.value as? String) != "1" { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
            if (due.value as? String) == "1" { break }
            print("The tap on the switch Fällig changed nothing (attempt \(attempt) of 3)")
        }
        XCTAssertEqual(due.value as? String, "1", "The due switch did not turn on")
        // The row says "Standard" while the default applies.
        scrollTo(reminders)
        XCTAssertTrue(reminders.label.contains("Standard"), reminders.label)
        reminders.tap()
        waitFor("Antippen setzt oder entfernt eine Erinnerung.")
        XCTAssertTrue(app.buttons["Eigene …"].firstMatch.exists, "The page does not offer an own reminder")
    }

    func testNewTaskDueShortcutKeepsTimeAndSkipsTheCurrentMonday() {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        let title = "Ein Termin am Montag"
        typeIn("Titel", text: title)
        let sheet = app.navigationBars["Neue Aufgabe"]
        sheet.staticTexts["Neue Aufgabe"].firstMatch.tap()

        let due = app.switches["Fällig"].firstMatch
        XCTAssertEqual(due.value as? String, "0")
        tapButton(AccessibilityID.Tasks.dueToday)
        eventually("Today did not enable the due date") { due.value as? String == "1" }

        let time = app.switches["Uhrzeit"].firstMatch
        scrollTo(time)
        tapSettingsSwitch(time)
        eventually("The time did not turn on") { time.value as? String == "1" }
        tapButton(AccessibilityID.Tasks.dueNextMonday)
        tapButton("Hinzufügen")
        waitUntilGone(sheet)

        let row = app.buttons[AccessibilityID.Tasks.row(title)].firstMatch
        scrollTo(row)
        XCTAssertTrue(row.label.contains("fällig 04.01.2027, 09:30"), row.label)
    }

    func testNewTaskDueShortcutsAtLargestTextKeepTheDatePickerAndOffSwitch() {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()

        let due = app.switches["Fällig"].firstMatch
        scrollTo(due)
        XCTAssertEqual(due.value as? String, "0")
        let labels = [(AccessibilityID.Tasks.dueToday, "Heute"), (AccessibilityID.Tasks.dueTomorrow, "Morgen"),
                      (AccessibilityID.Tasks.dueNextMonday, "Nächster Montag")]
        for (id, label) in labels {
            let button = app.buttons[id].firstMatch
            scrollTo(button)
            XCTAssertEqual(button.label, label)
            XCTAssertGreaterThanOrEqual(button.frame.height, Self.minimumTapTarget)
            XCTAssertGreaterThanOrEqual(button.frame.width, Self.minimumTapTarget)
            XCTAssertGreaterThanOrEqual(button.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX)
        }
        tapButton(AccessibilityID.Tasks.dueNextMonday)

        let date = app.datePickers.firstMatch
        scrollTo(date)
        dragUntilClearOfBars(due, towardsTopWhileAbsent: true, what: "Due switch")
        XCTAssertEqual(due.value as? String, "1")
        tapSettingsSwitch(due)
        waitUntilGone(date)
        XCTAssertEqual(due.value as? String, "0")
    }

    /// The focus sheet of a task offers "Erledigt" while the timer runs (FO1b). Ending within the first minute needs no
    /// question and leaves nothing behind, so the confirmation "Fokus beenden?" is covered by the model tests, not here.
    func testFocusSheetOffersDoneWhileRunning() throws {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        typeIn("Titel", text: "UI-Test Fokus")
        tapButton("Hinzufügen")
        let created = app.descendants(matching: .any)[AccessibilityID.Tasks.row("UI-Test Fokus")]
        scrollClearOfTabBar(created).press(forDuration: 1.0)
        // The menu entry names the planned minutes; the start sheet follows.
        onScreen(label: "Fokus starten · 25 min").tap()
        // Found by identifier: in the morning the day start card behind the sheet has its own "Starten".
        let start = app.buttons[AccessibilityID.Focus.startSheetStart]
        XCTAssertTrue(start.fastWaitForExistence(timeout: Self.timeout), "The focus start sheet did not open")
        let preview = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Geplantes Ende")).firstMatch
        XCTAssertTrue(preview.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertLessThanOrEqual(preview.frame.maxY, start.frame.minY)
        let pomodoroEnd = preview.label
        let mode = app.switches[AccessibilityID.Focus.pomodoro].firstMatch
        let custom = app.buttons[AccessibilityID.Focus.customDuration].firstMatch
        XCTAssertTrue(mode.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(custom.exists)
        try Self.exportLayout(app, screen: "Fokus › Starten")
        tapSettingsSwitch(mode)
        XCTAssertTrue(custom.fastWaitForExistence(timeout: Self.timeout) && custom.isEnabled)
        let first = app.buttons[AccessibilityID.Focus.presetDuration(15)].firstMatch
        let last = app.buttons[AccessibilityID.Focus.presetDuration(60)].firstMatch
        XCTAssertTrue(first.fastWaitForExistence(timeout: Self.timeout) && last.exists)
        XCTAssertEqual(first.frame.minX, custom.frame.minX, accuracy: 1)
        XCTAssertEqual(last.frame.maxX, custom.frame.maxX, accuracy: 1)
        XCTAssertLessThanOrEqual(last.frame.maxY, custom.frame.minY)
        last.tap()
        eventually("The last preset is not selected") { last.isSelected && !first.isSelected }
        eventually("The end time should reflect the selected duration") { preview.exists && preview.label != pomodoroEnd }
        try Self.exportLayout(app, screen: "Fokus › Dauer")
        tapSettingsSwitch(mode)
        waitUntilGone(custom)
        start.tap()

        // The task list behind the sheet has its own "Erledigt" buttons, so the sheet's buttons are found by identifier.
        let done = app.buttons[AccessibilityID.Focus.done]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout), "Erledigt is offered while the timer runs")
        XCTAssertEqual(done.label, "Erledigt")
        XCTAssertTrue(app.buttons[AccessibilityID.Focus.pause].exists)
        XCTAssertTrue(app.buttons[AccessibilityID.Focus.stop].exists)
        XCTAssertTrue(onScreen(.staticText, label: "UI-Test Fokus").exists)

        // "Erledigt" completes the task during the phase and closes the sheet.
        try Self.exportLayout(app, screen: "Fokus › Timer")
        done.tap()
        waitUntilGone(app.buttons[AccessibilityID.Focus.pause])
    }

    /// The running session stays visible above the tabs; a tap on the bar brings the sheet back (FO5b).
    func testFocusBarReturnsToTheSheet() {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        typeIn("Titel", text: "UI-Test Leiste")
        tapButton("Hinzufügen")
        let created = app.descendants(matching: .any)[AccessibilityID.Tasks.row("UI-Test Leiste")]
        scrollTo(created)
        created.press(forDuration: 1.0)
        onScreen(label: "Fokus starten · 25 min").tap()
        // Found by identifier: in the morning the day start card behind the sheet has its own "Starten".
        let start = app.buttons[AccessibilityID.Focus.startSheetStart]
        XCTAssertTrue(start.fastWaitForExistence(timeout: Self.timeout), "The focus start sheet did not open")
        start.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Focus.pause].fastWaitForExistence(timeout: Self.timeout))
        onScreen(label: "Schließen").tap()

        // The bar is there in another tab, too, and opens the sheet again.
        tab("Planen")
        let bar = app.buttons[AccessibilityID.Focus.bar]
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout), "The focus bar is shown above the tabs")
        XCTAssertEqual(bar.label, "UI-Test Leiste")
        XCTAssertTrue((bar.value as? String)?.hasPrefix("Fokus, noch ") == true)
        tab("Aufgaben")
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout))
        bar.tap()
        let toggle = app.buttons[AccessibilityID.Focus.pause]
        XCTAssertTrue(toggle.fastWaitForExistence(timeout: Self.timeout))
        toggle.tap()
        eventually("The timer should offer resume") { toggle.label == "Fortsetzen" }
        onScreen(label: "Schließen").tap()
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue((bar.value as? String)?.hasPrefix("Fokus, Pausiert, noch ") == true)
        bar.tap()
        XCTAssertTrue(toggle.fastWaitForExistence(timeout: Self.timeout))
        toggle.tap()
        eventually("The timer should offer pause again") { toggle.label == "Pausieren" }
        onScreen(label: "Schließen").tap()
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue((bar.value as? String)?.hasPrefix("Fokus, noch ") == true)
        bar.tap()
        XCTAssertTrue(toggle.fastWaitForExistence(timeout: Self.timeout))
        // "Erledigt" ends the session at once, however long the test took. "Beenden" asks for confirmation after the first
        // minute, so using it here would make the test depend on the speed of the run.
        app.buttons[AccessibilityID.Focus.done].tap()
        waitUntilGone(bar)
    }

    /// The keyboard of the task sheet, in one launch: the Return key of single-line fields reads "Fertig" (the root view sets it, also
    /// inside sheets, #188 TA1a), a multi-line field keeps "return", the button above the keyboard is a symbol ("Tastatur ausblenden"),
    /// there is no second "Fertig", and the sheet stays open when the keyboard closes.
    func testKeyboardReturnKeyAndHideButton() {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        typeIn("Titel", text: "UI-Test")
        XCTAssertTrue(app.keyboards.buttons["Fertig"].fastWaitForExistence(timeout: Self.timeout),
                      "The Return key of the title field does not read \"Fertig\"")
        typeIn("Notiz", text: "UI-Test")
        // Neither the Return key of the multi-line field nor the button above the keyboard may read "Fertig".
        XCTAssertTrue(app.buttons["Fertig"].fastWaitForNonExistence(timeout: Self.timeout),
                      "The Return key of the multi-line field or the keyboard button reads \"Fertig\"")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard did not stay up for the note")
        tapButton("Tastatur ausblenden")
        waitUntilGone(app.keyboards.firstMatch)
        XCTAssertTrue(app.textFields["Titel"].exists, "The sheet closed with the keyboard")
    }
}
