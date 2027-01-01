import XCTest

/// A Monday in the in-memory app. The evening questions work identically for both possible first assignments.
final class PersonalExperimentsUITests: UITestCase {
    override var extraLaunchArguments: [String] { ["-TagwerkUITestNow", "2027-01-11T09:30"] }

    private var setupBar: XCUIElement { app.navigationBars["Experiment anlegen"] }

    private func openSetup() {
        let reviewBar = app.navigationBars["Wochenrückblick"]
        if !reviewBar.exists {
            tab("Erfassen")
            onScreen(label: "Wochenrückblick").tap()
            XCTAssertTrue(reviewBar.fastWaitForExistence(timeout: Self.timeout))
        }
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

    func testSwipeProtectsAnEditedScheduleUntilDiscarded() {
        openSetup()
        let fourWeeks = app.buttons["4 Wochen"].firstMatch
        scrollTo(fourWeeks)
        selectSegment("4 Wochen")

        swipeDownSetup()
        tapButton("Weiterbearbeiten")
        XCTAssertTrue(setupBar.exists)
        scrollTo(fourWeeks)
        XCTAssertTrue(fourWeeks.isSelected)

        swipeDownSetup()
        tapButton("Entwurf verwerfen")
        waitUntilGone(setupBar)
    }

    func testSwipeClosesAfterRestoringTheScheduleAcrossTemplates() {
        openSetup()
        scrollTo(app.buttons["4 Wochen"].firstMatch)
        selectSegment("4 Wochen")
        selectTemplate("custom")
        scrollTo(app.buttons["6 Wochen"].firstMatch)
        XCTAssertTrue(app.buttons["4 Wochen"].firstMatch.isSelected)
        selectSegment("6 Wochen")

        swipeDownSetup()
        waitUntilGone(setupBar)
    }
}
