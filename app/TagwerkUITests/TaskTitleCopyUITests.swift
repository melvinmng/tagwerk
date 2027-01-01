import XCTest

final class TaskTitleCopyUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let fixtures: [String]
        if name.contains("testCopyOfflineGitHubTaskTitle") {
            fixtures = ["-TagwerkUITestGitHubTasks", "-TagwerkUITestGitHubOffline"]
        } else if name.contains("testCopyJiraTaskTitleWithoutIssueMetadata") {
            fixtures = ["-TagwerkUITestJiraTasks"]
        } else {
            fixtures = []
        }
        return Self.morningClockArguments + fixtures
    }

    func testCopyJiraTaskTitleWithoutIssueMetadata() {
        tab("Aufgaben")
        selectSegment("Remote")
        let row = app.buttons[AccessibilityID.Tasks.row("Beispielvorgang")].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(row.label.contains("APP-42"), row.label)
        assertCopiedTitle("Beispielvorgang", from: row)
    }

    func testCopyOfflineGitHubTaskTitle() {
        tab("Aufgaben")
        selectSegment("Remote")
        XCTAssertTrue(app.buttons["GitHub offline"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        let title = "Sprachmodell wechseln"
        let row = app.buttons[AccessibilityID.Tasks.row(title)].firstMatch
        assertCopiedTitle(title, from: row)
    }

    private func assertCopiedTitle(_ title: String, from row: XCUIElement) {
        scrollClearOfTabBar(row).press(forDuration: 1.0)
        onScreen(label: "Titel kopieren").tap()

        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        let field = app.textFields["Titel"].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.press(forDuration: 1.0)
        onScreen(.any, label: "Einsetzen|Einfügen|Paste", matching: true).tap()
        XCTAssertEqual(field.value as? String, title)
    }
}
