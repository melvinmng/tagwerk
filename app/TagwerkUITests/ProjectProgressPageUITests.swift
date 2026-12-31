import XCTest

/// The page of one project in the project progress (#332): planned and invested time, the status history with its note and the
/// period of the figures. Split off `ProjectProgressUITests` so the shards of the UI test job can balance the two halves; the steps
/// to reach a project are in `ProjectProgressUITestCase`. Same demo projects as there (`ProjectProgressSources.demo`).
@MainActor
final class ProjectProgressPageUITests: ProjectProgressUITestCase {
    override var extraLaunchArguments: [String] {
        if name.contains("testLongStatusLists") {
            // Keep the one-day phases away from daylight saving changes that alter their length and order.
            return ["-TagwerkUITestManyStatusGroups", "-TagwerkUITestNow", "2026-12-31T09:30"]
        }
        return name.contains("testCompletingAnOpenIssueFromProjectProgress") ? ["-TagwerkUITestGitHubTasks"] : []
    }

    func testCompletingAnOpenIssueFromProjectProgress() {
        openOverview()
        openProject("Beispiel-Projekt")
        let openCount = app.buttons["project.showOpen"].firstMatch
        scrollTo(openCount, what: "The open issue count")
        XCTAssertEqual(openCount.value as? String, "5")
        let title = "Sprachmodell wechseln"
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        scrollTo(row, what: "The open issue")
        row.tap()

        let editorTitle = app.descendants(matching: .any)[AccessibilityID.Tasks.editorTitle].firstMatch
        XCTAssertTrue(editorTitle.waitForExistence(timeout: Self.timeout), "The issue editor did not open")
        XCTAssertEqual(editorTitle.value as? String, title)
        let completed = app.switches["Erledigt"].firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: Self.timeout))
        completed.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        eventually("The issue was not marked as completed") { (completed.value as? String) == "1" }
        app.buttons["Sichern"].firstMatch.tap()

        XCTAssertTrue(editorTitle.waitForNonExistence(timeout: Self.timeout), "The editor did not close")
        XCTAssertTrue(row.waitForNonExistence(timeout: Self.timeout), "The completed issue is still listed as open")
        scrollTo(openCount, position: .above, what: "The refreshed open issue count")
        eventually("The project still counts the completed issue as open") { (openCount.value as? String) == "4" }
    }

    private func timeRow(_ name: String) -> XCUIElement {
        app.descendants(matching: .any)[AccessibilityID.ProjectProgress.timeRow(name)].firstMatch
    }

    /// The demo project has planned blocks, focus sessions and a completion with a cut block (see `ProjectProgressSources.demo`):
    /// planned 7 h, invested 4 h, estimates of three open items 7 h 30 min.
    func testProjectPageShowsPlannedAndInvestedTime() throws {
        openOverview()
        openProject("Beispiel-Projekt")
        scrollTo(timeRow("planned"), what: "The planned time")
        XCTAssertEqual(timeRow("planned").value as? String, "7 h", "planned time")
        XCTAssertEqual(timeRow("invested").value as? String, "4 h", "invested time")
        XCTAssertTrue((timeRow("estimate").value as? String)?.contains("7 h 30 min") ?? false, "open estimates")
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.ProjectProgress.timeChart].firstMatch.exists, "The time chart is missing")
        try Self.exportLayout(app, screen: "Projekte › Zeitverlauf")
        // The demo records lie in the last three weeks: a longer period shows the same time.
        selectThreeMonthsFromLowerSection()
        scrollTo(timeRow("planned"), what: "The planned time after the change of the period")
        XCTAssertEqual(timeRow("planned").value as? String, "7 h")
    }

    private func statusRow(_ name: String) -> XCUIElement {
        app.descendants(matching: .any)[AccessibilityID.ProjectProgress.statusRow(name)].firstMatch
    }

    private func selectThreeMonthsFromLowerSection(file: StaticString = #filePath, line: UInt = #line) {
        dragUntilClearOfBars(app.buttons["3 Monate"].firstMatch, towardsTopWhileAbsent: true, what: "Period picker", file: file, line: line)
        selectSegment("3 Monate", file: file, line: line)
    }

    /// The demo log of "Beispiel-Projekt" (see `ProjectProgressSources.demo`): four status changes (two of them Ready to In progress),
    /// one reopening, one change of the due date and two moves of the planned day; "In progress" 4 days, "Review" 2 days.
    func testProjectPageShowsTheStatusHistoryWithItsNote() throws {
        openOverview()
        openProject("Beispiel-Projekt")
        // A lazy list may expose a single row of this group at a time.
        // Move down the history in order and verify each value while its row is visible.
        let values = [
            ("changes", "4"), ("transition.Ready>In progress", "2×"),
            ("duration.In progress", "4 Tage"), ("duration.Review", "2 Tage"),
            ("reopened", "1"), ("dueDates", "1"), ("planDays", "2")
        ]
        for (name, value) in values {
            let row = statusRow(name)
            dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: "Project status \(name)")
            XCTAssertEqual(row.value as? String, value, "Incorrect status value for \(name)")
        }
        XCTAssertFalse(app.buttons["project.status.showTransitions"].exists)
        XCTAssertFalse(app.buttons["project.status.showDurations"].exists)
        let note = app.descendants(matching: .any)[AccessibilityID.ProjectProgress.statusNote].firstMatch
        dragUntilClearOfBars(note, towardsTopWhileAbsent: false, what: "The note about what the log covers")
        try Self.exportLayout(app, screen: "Projekte › Statusverlauf")
        XCTAssertTrue(note.label.contains("in Tagwerk auf diesem Gerät"), "The note does not say what the log covers: \(note.label)")
    }

    func testLongStatusListsExpandIndependentlyAndResetWhenPeriodChanges() {
        openOverview()
        openProject("Beispiel-Projekt")
        let transitions = app.buttons["project.status.showTransitions"]
        let durations = app.buttons["project.status.showDurations"]
        let extraTransition = statusRow("transition.Extra 7>Phase 7")
        let extraDuration = statusRow("duration.Phase 6")
        scrollTo(transitions, what: "The action for additional transitions")
        XCTAssertFalse(extraTransition.exists)
        transitions.tap()
        scrollTo(extraTransition, what: "A transition beyond the first five")
        XCTAssertEqual(extraTransition.value as? String, "1×")
        scrollTo(durations, what: "The separate action for additional durations")
        XCTAssertFalse(extraDuration.exists)
        durations.tap()
        scrollTo(extraDuration, what: "A duration beyond the initial groups")
        XCTAssertTrue(extraDuration.exists)
        XCTAssertEqual(extraDuration.value as? String, "24 h")
        selectThreeMonthsFromLowerSection()
        scrollTo(transitions, what: "The transitions action after changing the period")
        XCTAssertTrue(transitions.exists)
        XCTAssertFalse(extraTransition.exists)
        scrollTo(durations, what: "The durations action after changing the period")
        XCTAssertTrue(durations.exists)
        XCTAssertFalse(extraDuration.exists)
    }

    func testProjectWithoutLogEntriesSaysSoAndStillShowsTheNote() {
        openOverview()
        openProject("Studium")
        scrollTo(app.descendants(matching: .any)[AccessibilityID.ProjectProgress.statusEmpty].firstMatch, what: "The note about missing log entries")
        let note = app.descendants(matching: .any)[AccessibilityID.ProjectProgress.statusNote].firstMatch
        scrollTo(note, what: "The note about what the log covers")
        XCTAssertFalse(statusRow("changes").exists, "A project without log entries shows no counts")
    }

    func testProjectWithoutRecordedTimeSaysSoInsteadOfZero() throws {
        openOverview()
        openProject("Studium")
        scrollTo(app.descendants(matching: .any)[AccessibilityID.ProjectProgress.timeEmpty].firstMatch, what: "The note about missing time data")
        XCTAssertEqual(timeRow("planned").value as? String, "–")
        XCTAssertEqual(timeRow("invested").value as? String, "–")
        XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.ProjectProgress.timeChart].firstMatch.exists,
                       "A chart of nothing is no information")
        try Self.exportLayout(app, screen: "Projekte › Ohne Zeitdaten")
    }

    func testPeriodPickerChangesThePeriod() {
        openOverview()
        openProject("Beispiel-Projekt")
        waitForText(containing: "in den letzten 4 Wochen")
        selectSegment("3 Monate")
        waitForText(containing: "in den letzten 3 Monaten")
        selectSegment("1 Jahr")
        waitForText(containing: "im letzten Jahr")
    }

    func testFreePeriodOffersTwoDates() throws {
        openOverview()
        openProject("Beispiel-Projekt")
        selectSegment("Frei")
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: Self.timeout), "The free period has no date pickers")
        XCTAssertGreaterThanOrEqual(app.datePickers.count, 2)
        try Self.exportLayout(app, screen: "Projekte › Freier Zeitraum")
    }
}
