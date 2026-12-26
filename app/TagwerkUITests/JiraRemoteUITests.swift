import XCTest

/// Each run uses in-memory services and starts with a new account and issue set.
final class JiraRemoteUITests: ProjectBoardUITestCase {
    override var extraLaunchArguments: [String] {
        let jira = name.contains("GitHubOnly") ? [] : ["-TagwerkUITestJiraTasks"]
        let github = name.contains("JiraOnly") ? [] : ["-TagwerkUITestGitHubTasks"]
        return jira + github
    }

    private var jiraRow: XCUIElement { app.buttons[AccessibilityID.Tasks.row("Beispielvorgang")].firstMatch }
    private var githubRow: XCUIElement { app.buttons[AccessibilityID.Tasks.row("Sprachmodell wechseln")].firstMatch }
    private var service: XCUIElement { app.descendants(matching: .any)["remote.service"].firstMatch }

    private func openRemote() {
        tab("Aufgaben")
        selectSegment("Remote")
    }

    func testJiraOnlyOpensAnIssueAndSavesTheTitle() throws {
        openRemote()
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(jiraRow.label.contains("APP-42"), jiraRow.label)
        XCTAssertFalse(service.exists)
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
        XCTAssertTrue(app.navigationBars["Neue Aufgabe"].waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Jira-Vorgang"].firstMatch.isSelected)
        typeIn("Titel", text: "Neue Prüfung")
        let add = app.buttons["Hinzufügen"].firstMatch
        eventually("The project and issue type must be loaded before saving") { add.exists && add.isEnabled }
        try Self.exportLayout(app, screen: "Remote › Jira › Neuer Vorgang")
        add.tap()
        let created = app.buttons[AccessibilityID.Tasks.row("Neue Prüfung")].firstMatch
        XCTAssertTrue(created.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(created.label.contains("APP-43"), created.label)
        XCTAssertTrue(jiraRow.exists)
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

    func testGitHubOnlyKeepsTheIssueEditorAndCompletionSwitch() {
        openRemote()
        XCTAssertTrue(githubRow.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(service.exists)
        XCTAssertFalse(jiraRow.exists)
        githubRow.tap()
        XCTAssertTrue(app.switches["Erledigt"].firstMatch.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.descendants(matching: .any)["jira.workflow"].firstMatch.exists)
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
        service.tap()
        tapButton("GitHub")
        waitUntilGone(jiraRow)
        XCTAssertTrue(githubRow.waitForExistence(timeout: Self.timeout))
        service.tap()
        tapButton("Beide Dienste")
        XCTAssertTrue(jiraRow.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(githubRow.exists)
    }
}
