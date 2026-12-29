import XCTest

/// Each run uses in-memory services and starts with a new account and issue set.
final class JiraRemoteUITests: ProjectBoardUITestCase {
    override var extraLaunchArguments: [String] {
        let jira = name.contains("GitHubOnly") ? [] : ["-TagwerkUITestJiraTasks"]
        let github = name.contains("JiraOnly") ? [] : ["-TagwerkUITestGitHubTasks"]
        let clock = name.contains("TimeBlock") || name.contains("AvailableProjectAndType") ? Self.morningClockArguments : []
        let noDueField = name.contains("NoDueField") ? ["-TagwerkUITestJiraNoDueField"] : []
        return jira + github + clock + noDueField
    }

    private var jiraRow: XCUIElement { app.buttons[AccessibilityID.Tasks.row("Beispielvorgang")].firstMatch }
    private var githubRow: XCUIElement { app.buttons[AccessibilityID.Tasks.row("Sprachmodell wechseln")].firstMatch }
    private var service: XCUIElement { app.descendants(matching: .any)["remote.service"].firstMatch }

    private func openRemote() {
        tab("Aufgaben")
        selectSegment("Remote")
    }

    func testGitHubOnlyTaskMenuOffersGitHubAndCopyLink() {
        openRemote()
        checkIssueMenu(of: githubRow, openTitle: "Auf GitHub öffnen", excludedTitle: "In Jira öffnen")
    }

    func testJiraOnlyTaskMenuOffersJiraAndCopyLink() {
        openRemote()
        checkIssueMenu(of: jiraRow, openTitle: "In Jira öffnen", excludedTitle: "Auf GitHub öffnen")
    }

    private func checkIssueMenu(of row: XCUIElement, openTitle: String, excludedTitle: String) {
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout))
        scrollClearOfTabBar(row).press(forDuration: 1.0)
        XCTAssertTrue(onScreen(label: openTitle).isEnabled)
        XCTAssertFalse(app.buttons[excludedTitle].firstMatch.exists)
        // Exercise copy without opening a browser or reading another process's pasteboard.
        let copy = onScreen(label: "Link kopieren")
        copy.tap()
        waitUntilGone(copy)
        XCTAssertTrue(row.exists)
    }

    func testJiraOnlyOpensAnIssueAndSavesTheTitle() throws {
        openRemote()
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(jiraRow.label.contains("APP-42"), jiraRow.label)
        XCTAssertFalse(service.exists)
        XCTAssertFalse(app.buttons["github.inbox"].exists)
        try Self.exportLayout(app, screen: "Remote › Jira")
        jiraRow.tap()
        let title = app.descendants(matching: .any)[AccessibilityID.Tasks.editorTitle].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "Remote › Jira › Aufgabe")
        replaceText(of: title, with: "Prüfung abgeschlossen")
        tapButton("Sichern")
        waitUntilGone(title)
        XCTAssertTrue(app.buttons[AccessibilityID.Tasks.row("Prüfung abgeschlossen")].firstMatch.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(jiraRow.exists)
    }

    func testJiraOnlyCompletesAndReopensTheIssueThroughTheWorkflow() {
        openRemote()
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        tapButton(AccessibilityID.Tasks.completion("Beispielvorgang"))
        waitUntilGone(jiraRow)
        tapButton("Rückgängig")
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
    }

    func testJiraOnlyCreatesAnIssueWithTheAvailableProjectAndType() throws {
        openRemote()
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        tapButton("Neue Aufgabe")
        let sheet = app.navigationBars["Neue Aufgabe"]
        XCTAssertTrue(sheet.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Jira-Vorgang"].firstMatch.isSelected)
        typeIn("Titel", text: "Neue Prüfung")
        let add = app.buttons["Hinzufügen"].firstMatch
        eventually("The project and issue type must be loaded before saving") { add.exists && add.isEnabled }
        try Self.exportLayout(app, screen: "Remote › Jira › Neuer Vorgang")
        sheet.staticTexts["Neue Aufgabe"].firstMatch.tap()
        let tomorrow = app.buttons[AccessibilityID.Tasks.dueTomorrow].firstMatch
        scrollTo(tomorrow)
        tomorrow.tap()
        let due = app.switches["Fällig"].firstMatch
        eventually("Tomorrow did not enable the Jira due date") { due.value as? String == "1" }
        XCTAssertFalse(app.switches["Uhrzeit"].firstMatch.exists)
        add.tap()
        waitUntilGone(sheet)
        let created = app.buttons[AccessibilityID.Tasks.row("Neue Prüfung")].firstMatch
        scrollTo(created)
        XCTAssertTrue(created.label.contains("APP-43"), created.label)
        XCTAssertTrue(created.label.contains("fällig morgen"), created.label)
        XCTAssertTrue(jiraRow.exists)
    }

    func testJiraOnlyHidesDueShortcutsWhenTheCreateFormHasNoDueField() {
        openRemote()
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        tapButton("Neue Aufgabe")
        typeIn("Titel", text: "Vorgang ohne Fälligkeit")
        let add = app.buttons["Hinzufügen"].firstMatch
        eventually("The project and issue type must be loaded before inspecting the form") { add.exists && add.isEnabled }
        app.navigationBars["Neue Aufgabe"].staticTexts["Neue Aufgabe"].firstMatch.tap()

        // Inspect the end of the form too: the due controls would follow the Jira fields.
        scrollTo(app.descendants(matching: .any)["Wiederholen"].firstMatch)
        for id in [AccessibilityID.Tasks.dueToday, AccessibilityID.Tasks.dueTomorrow, AccessibilityID.Tasks.dueNextMonday] {
            XCTAssertFalse(app.buttons[id].firstMatch.exists, id)
        }
        XCTAssertFalse(app.switches["Fällig"].firstMatch.exists)
    }

    func testJiraOnlyProjectBoardOpensTheSameIssue() throws {
        openRemote()
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        openOverview()
        selectSegment("Remote")
        openProject("APP · Entwicklung")
        let entry = app.descendants(matching: .any)[AccessibilityID.ProjectBoard.entryRow].firstMatch
        scrollTo(entry, what: "Jira board entry")
        entry.tap()
        XCTAssertTrue(app.navigationBars["Board"].waitForExistence(timeout: Self.timeout))
        let issue = card("APP-42 Beispielvorgang")
        XCTAssertTrue(issue.waitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Remote › Jira › Board")
        issue.tap()
        let title = app.descendants(matching: .any)[AccessibilityID.Tasks.editorTitle].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(title.value as? String, "Beispielvorgang")
    }

    func testJiraOnlyTimeBlockCarriesTheIssueKeyIntoTheDayPlan() throws {
        openRemote()
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        jiraRow.tap()
        let addBlock = app.buttons["Zeitblock hinzufügen"].firstMatch
        scrollTo(addBlock)
        addBlock.tap()
        tapButton("Sichern")
        tab("Planen")
        let block = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "APP-42 Beispielvorgang")).firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: Self.timeout), "The day plan is missing the Jira block or its issue key")
        try Self.exportLayout(app, screen: "Remote › Jira › Zeitblock")
    }

    func testJiraOnlyWorkflowPickerClosesTheIssueAndKeepsUndoAvailable() throws {
        openRemote()
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        jiraRow.tap()
        let workflow = app.descendants(matching: .any)["jira.workflow"].firstMatch
        scrollTo(workflow)
        workflow.tap()
        tapButton("Fertig")
        try Self.exportLayout(app, screen: "Remote › Jira › Statuswechsel")
        tapButton("Sichern")
        waitUntilGone(app.navigationBars["Aufgabe"].firstMatch)
        waitUntilGone(jiraRow)
        tapButton("Rückgängig")
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
    }

    func testGitHubOnlyKeepsTheIssueEditorAndCompletionSwitch() {
        openRemote()
        XCTAssertTrue(githubRow.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(service.exists)
        XCTAssertFalse(jiraRow.exists)
        githubRow.tap()
        XCTAssertTrue(app.switches["Erledigt"].firstMatch.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.descendants(matching: .any)["jira.workflow"].firstMatch.exists)
    }

    func testMixedCreationFollowsTheFilterAndCanSwitchService() throws {
        openRemote()
        XCTAssertTrue(service.waitForExistence(timeout: Self.timeout))
        service.tap()
        tapButton("Jira")
        waitUntilGone(githubRow)
        tapButton("Neue Aufgabe")
        XCTAssertTrue(app.navigationBars["Neue Aufgabe"].waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Jira"].firstMatch.isSelected)
        try Self.exportLayout(app, screen: "Remote › Beide Dienste › Neue Aufgabe")
        selectSegment("GitHub")
        selectSegment("Jira")
        tapButton("Abbrechen")
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(githubRow.exists)
    }

    func testMixedSourcesCanBeFilteredSeparately() throws {
        openRemote()
        XCTAssertTrue(service.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(githubRow.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Remote › Beide Dienste")
        service.tap()
        tapButton("Jira")
        waitUntilGone(githubRow)
        XCTAssertTrue(jiraRow.exists)
        XCTAssertTrue(app.buttons["github.inbox"].firstMatch.exists)
        service.tap()
        tapButton("GitHub")
        waitUntilGone(jiraRow)
        XCTAssertTrue(githubRow.waitForExistence(timeout: Self.timeout))
        service.tap()
        tapButton("Beide Dienste")
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(githubRow.exists)
    }

    func testMixedBulkDueMenuShowsEligibleCountBeforeChoosingADate() {
        openRemote()
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(githubRow.waitForExistence(timeout: Self.timeout))
        tapButton("Auswählen")
        let summary = app.staticTexts[AccessibilityID.Tasks.selectionSummary].firstMatch
        scrollClearOfTabBar(jiraRow, above: summary).tap()
        eventually("Jira issue should be selected") { summary.label.hasPrefix("1 ausgewählt") }
        scrollClearOfTabBar(githubRow, above: summary).tap()
        eventually("Both issues should be selected") { summary.label.hasPrefix("2 ausgewählt") }

        tapButton("Aktionen")
        tapButton("Fälligkeit verschieben · 2 Aufgaben")
        tapButton("Datum wählen …")
        let dateSheet = app.navigationBars["Fällig am"].firstMatch
        XCTAssertTrue(dateSheet.waitForExistence(timeout: Self.timeout))
        tapButton("Abbrechen")
        waitUntilGone(dateSheet)
        XCTAssertTrue(summary.label.hasPrefix("2 ausgewählt"))
    }
}
