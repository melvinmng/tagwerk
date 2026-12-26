import XCTest

/// Each run uses in-memory services and starts with a new account and issue set.
final class JiraRemoteUITests: UITestCase {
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
