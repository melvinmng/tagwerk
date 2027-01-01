import XCTest

/// A Monday in the in-memory app. The evening questions work identically for both possible first assignments.
final class PersonalExperimentsUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let large = name.contains("LargestText") ? ["-TagwerkUITestTextSize", "accessibility5"] : []
        return ["-TagwerkUITestNow", "2027-01-11T09:30"] + large
    }

    private var setupBar: XCUIElement { app.navigationBars["Experiment anlegen"] }

    private func openSetup() {
        let reviewBar = app.navigationBars["Wochenrückblick"]
        if !reviewBar.exists {
            tab("Erfassen")
            onScreen(label: "Wochenrückblick").tap()
            XCTAssertTrue(reviewBar.fastWaitForExistence(timeout: Self.timeout))
        }
        waitUntilScreenIsStable()
        let create = app.buttons["experiment.create"].firstMatch
        dragUntilClearOfBars(create, towardsTopWhileAbsent: false, what: "Create experiment")
        create.tap()
        XCTAssertTrue(setupBar.fastWaitForExistence(timeout: Self.timeout))
    }

    private func tapRow(_ identifier: String) {
        let row = app.buttons[identifier].firstMatch
        scrollTo(row, maxSwipes: 15)
        waitUntilScreenIsStable()
        row.tap()
    }

    private func selectTemplate(_ kind: String) {
        let item = app.buttons["experiment.template.\(kind)"].firstMatch
        dragUntilClearOfBars(item, towardsTopWhileAbsent: true, what: "Experiment template \(kind)")
        item.tap()
        eventually("Template not selected: \(kind)") { item.isSelected }
    }

    private func swipeDownSetup() {
        let start = setupBar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 600)))
    }

    func testBufferFromSetupThroughPlanningEveningReviewAndDeletion() throws {
        openSetup()
        try Self.exportLayout(app, screen: "Experiment › Anlegen")
        tapRow("experiment.start")
        tapButton("Intern frei halten und starten")
        waitUntilGone(app.navigationBars["Experiment anlegen"])
        tab("Planen")
        waitForDayCaption("Heute")
        let evening = app.buttons["experiment.evening"].firstMatch
        guard revealInDayView(evening) else { return }
        try Self.exportLayout(app, screen: "Experiment › Tag")
        evening.tap()
        XCTAssertTrue(app.navigationBars["Tagesabschluss"].fastWaitForExistence(timeout: Self.timeout))
        let plannedMatches = app.descendants(matching: .any).matching(identifier: "experiment.planned")
        let planned = plannedMatches.firstMatch
        scrollTo(planned)
        XCTAssertEqual(plannedMatches.count, 1, "Planned variant row should appear once in evening wrap-up")
        let expectedPlanned = [
            "Geplante Variante: A, 30 Min. freihalten",
            "Geplante Variante: B, Wie üblich planen",
        ]
        XCTAssertTrue(expectedPlanned.contains(planned.label),
                      "Unexpected planned variant in evening wrap-up: \(planned.label)")
        let rating = app.buttons["experiment.rating.4"].firstMatch
        scrollTo(rating)
        XCTAssertFalse(rating.isSelected)
        rating.tap()
        eventually("Rating was not selected") { rating.isSelected }
        let actual = app.buttons["experiment.actual.b"].firstMatch
        scrollTo(actual)
        XCTAssertFalse(actual.isSelected)
        actual.tap()
        eventually("Actual break was not recorded") { actual.isSelected }
        try Self.exportLayout(app, screen: "Experiment › Tagesabschluss")
        tapButton("Abschließen")
        waitUntilGone(app.navigationBars["Tagesabschluss"])

        tab("Erfassen")
        if !app.navigationBars["Wochenrückblick"].fastWaitForExistence(timeout: 2) {
            onScreen(label: "Wochenrückblick").tap()
        }
        let report = app.buttons["experiment.open"].firstMatch
        dragUntilClearOfBars(report, towardsTopWhileAbsent: false, what: "Open experiment")
        report.tap()
        XCTAssertTrue(app.navigationBars["Experiment"].fastWaitForExistence(timeout: Self.timeout))
        let coverage = app.staticTexts["experiment.coverage"].firstMatch
        scrollTo(coverage)
        XCTAssertEqual(coverage.label, "1 von 12 Tagen bewertet")
        try Self.exportLayout(app, screen: "Experiment › Auswertung")
        tapRow("experiment.stop")
        tapButton("Experiment beenden")
        waitUntilGone(app.buttons["experiment.stop"].firstMatch)
        tapRow("experiment.delete")
        tapButton("Endgültig löschen")
        waitUntilGone(app.navigationBars["Experiment"])
        XCTAssertTrue(app.buttons["experiment.create"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testTemplatesAreSelectableAndAnEmptyCustomQuestionCannotStart() {
        openSetup()
        for kind in ["studyTime", "focusLength", "custom"] {
            selectTemplate(kind)
        }
        let start = app.buttons["experiment.start"].firstMatch
        scrollTo(start, maxSwipes: 15)
        XCTAssertFalse(start.isEnabled)
        tapButton("Abbrechen")
        waitUntilGone(app.navigationBars["Experiment anlegen"])
        XCTAssertTrue(app.buttons["experiment.create"].firstMatch.exists)
    }

    func testCancelProtectsEditsInAnInactiveTemplate() {
        openSetup()
        selectTemplate("custom")
        let edits = [("experiment.question", "Testfrage"),
                     ("experiment.variant.a", "Lesen"),
                     ("experiment.variant.b", "Schreiben")]
        for (identifier, value) in edits {
            let field = app.descendants(matching: .any)[identifier].firstMatch
            dragUntilClearOfBars(field, towardsTopWhileAbsent: false, what: identifier)
            typeIn(identifier, text: value)
            eventually("The field did not retain the edit") { field.value as? String == value }
            // Dismiss by tapping outside the input before scrolling to the next field.
            setupBar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            waitUntilGone(app.keyboards.firstMatch)
        }

        selectTemplate("buffer")
        tapButton("Abbrechen")
        tapButton("Weiterbearbeiten")
        selectTemplate("custom")
        for (identifier, value) in edits {
            let field = app.descendants(matching: .any)[identifier].firstMatch
            scrollTo(field)
            XCTAssertEqual(field.value as? String, value)
        }

        tapButton("Abbrechen")
        tapButton("Entwurf verwerfen")
        waitUntilGone(setupBar)
        openSetup()
        selectTemplate("custom")
        let question = app.descendants(matching: .any)["experiment.question"].firstMatch
        scrollTo(question)
        XCTAssertNotEqual(question.value as? String, "Testfrage")
    }

    private var weeks: XCUIElement { app.textFields["experiment.weeks"].firstMatch }

    private func enterWeeks(_ value: String) {
        scrollTo(weeks, maxSwipes: 15)
        replaceText(of: weeks, with: value)
        eventually("The week count did not change") { self.weeks.value as? String == value }
        setupBar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitUntilGone(app.keyboards.firstMatch)
    }

    func testTwoWeeksWithAllWeekdaysStartAndReportSevenPairs() {
        openSetup()
        selectTemplate("focusLength")
        enterWeeks("2")
        for day in [3, 4, 6, 7, 1] {
            tapRow("experiment.weekday.\(day)")
            XCTAssertTrue(app.buttons["experiment.weekday.\(day)"].firstMatch.isSelected)
        }
        scrollTo(app.staticTexts["14 Tage · 7 Paare"].firstMatch)
        tapRow("experiment.start")
        waitUntilGone(setupBar)
        tapRow("experiment.open")
        let coverage = app.staticTexts["experiment.coverage"].firstMatch
        scrollTo(coverage)
        XCTAssertEqual(coverage.label, "0 von 14 Tagen bewertet")
    }

    func testFocusSuggestionCanBeOverriddenWithoutStartingTheTimer() {
        openSetup()
        selectTemplate("focusLength")
        tapRow("experiment.start")
        waitUntilGone(setupBar)
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        typeIn("Titel", text: "Experiment Fokus")
        tapButton("Hinzufügen")
        let task = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Experiment Fokus")]
        scrollClearOfTabBar(task).press(forDuration: 1.0)
        onScreen(label: "Fokus starten · 25 min").tap()
        let suggestion = app.staticTexts["experiment.focusSuggestion"].firstMatch
        XCTAssertTrue(suggestion.fastWaitForExistence(timeout: Self.timeout))
        let isA = suggestion.label.contains("Variante A")
        XCTAssertTrue(suggestion.label.contains(isA ? "25 Minuten" : "50 Minuten"))
        let selected = isA ? AccessibilityID.Focus.presetDuration(25) : AccessibilityID.Focus.customDuration
        XCTAssertTrue(app.buttons[selected].firstMatch.isSelected)
        let override = app.buttons[AccessibilityID.Focus.presetDuration(15)].firstMatch
        scrollTo(override)
        override.tap()
        eventually("The manual duration did not replace the suggestion") { override.isSelected }
        XCTAssertFalse(app.buttons[selected].firstMatch.isSelected)
        XCTAssertTrue(app.buttons[AccessibilityID.Focus.startSheetStart].isEnabled)

        tapButton("focus.profile.choose")
        tapButton("focus.profile.new")
        XCTAssertTrue(app.descendants(matching: .any)["focus.profile.name"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        typeIn("focus.profile.name", text: "Runden")
        tapButton("focus.profile.save")
        let mode = app.switches[AccessibilityID.Focus.pomodoro].firstMatch
        eventually("The experiment replaced the explicit Pomodoro profile") {
            mode.exists && mode.value as? String == "1" && !suggestion.exists && !override.exists
        }
    }

    func testScheduleAtLargestTextKeepsWeekdayLabelsAndSelection() throws {
        openSetup()
        dragUntilClearOfBars(weeks, towardsTopWhileAbsent: false, what: "Duration in weeks")
        XCTAssertEqual(weeks.label, "Dauer in Wochen")
        let monday = app.buttons["experiment.weekday.2"].firstMatch
        dragUntilClearOfBars(monday, towardsTopWhileAbsent: false, what: "Monday")
        XCTAssertEqual(monday.label, "Montag")
        XCTAssertTrue(monday.isSelected)
        let thursday = app.buttons["experiment.weekday.5"].firstMatch
        dragUntilClearOfBars(thursday, towardsTopWhileAbsent: false, what: "Thursday")
        thursday.tap()
        eventually("The last selected day must remain selected") { monday.isSelected && !monday.isEnabled }
        try Self.exportLayout(app, screen: "Experiment › Wochentage AX5")
    }

    func testOddDurationCannotStart() {
        openSetup()
        enterWeeks("3")
        let start = app.buttons["experiment.start"].firstMatch
        scrollTo(start, maxSwipes: 15)
        XCTAssertFalse(start.isEnabled)
    }

    func testSwipeProtectsAnEditedScheduleUntilDiscarded() {
        openSetup()
        enterWeeks("4")
        swipeDownSetup()
        tapButton("Weiterbearbeiten")
        XCTAssertTrue(setupBar.exists)
        scrollTo(weeks)
        XCTAssertEqual(weeks.value as? String, "4")

        swipeDownSetup()
        tapButton("Entwurf verwerfen")
        waitUntilGone(setupBar)
    }

    func testSwipeClosesAfterRestoringTheScheduleAcrossTemplates() {
        openSetup()
        enterWeeks("4")
        selectTemplate("custom")
        scrollTo(weeks, maxSwipes: 15)
        XCTAssertEqual(weeks.value as? String, "4")
        enterWeeks("6")

        swipeDownSetup()
        waitUntilGone(setupBar)
    }
}
