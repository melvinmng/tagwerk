import XCTest

/// A Monday in the in-memory app. The evening questions work identically for both possible first assignments.
final class PersonalExperimentsUITests: UITestCase {
    override var extraLaunchArguments: [String] { ["-TagwerkUITestNow", "2027-01-11T09:30"] }

    private func openSetup() {
        tab("Erfassen")
        onScreen(label: "Wochenrückblick").tap()
        XCTAssertTrue(app.navigationBars["Wochenrückblick"].waitForExistence(timeout: Self.timeout))
        let create = app.buttons["experiment.create"].firstMatch
        dragUntilClearOfBars(create, towardsTopWhileAbsent: false, what: "Create experiment")
        create.tap()
        XCTAssertTrue(app.navigationBars["Experiment anlegen"].waitForExistence(timeout: Self.timeout))
    }

    private func tapRow(_ identifier: String) {
        let row = app.buttons[identifier].firstMatch
        scrollTo(row, maxSwipes: 15)
        waitUntilScreenIsStable()
        row.tap()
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
        XCTAssertTrue(app.navigationBars["Tagesabschluss"].waitForExistence(timeout: Self.timeout))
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
        if !app.navigationBars["Wochenrückblick"].waitForExistence(timeout: 2) {
            onScreen(label: "Wochenrückblick").tap()
        }
        let report = app.buttons["experiment.open"].firstMatch
        dragUntilClearOfBars(report, towardsTopWhileAbsent: false, what: "Open experiment")
        report.tap()
        XCTAssertTrue(app.navigationBars["Experiment"].waitForExistence(timeout: Self.timeout))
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
        XCTAssertTrue(app.buttons["experiment.create"].firstMatch.waitForExistence(timeout: Self.timeout))
    }

    func testTemplatesAreSelectableAndAnEmptyCustomQuestionCannotStart() {
        openSetup()
        for kind in ["studyTime", "focusLength", "custom"] {
            let item = app.buttons["experiment.template.\(kind)"].firstMatch
            scrollTo(item)
            item.tap()
            eventually("Template not selected: \(kind)") { item.isSelected }
        }
        let start = app.buttons["experiment.start"].firstMatch
        scrollTo(start, maxSwipes: 15)
        XCTAssertFalse(start.isEnabled)
        tapButton("Abbrechen")
        waitUntilGone(app.navigationBars["Experiment anlegen"])
        XCTAssertTrue(app.buttons["experiment.create"].firstMatch.exists)
    }
}
