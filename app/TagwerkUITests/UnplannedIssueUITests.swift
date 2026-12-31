import XCTest

final class UnplannedIssueUITests: UITestCase {
    override var launchesInSetUp: Bool { false }

    func testDrawerShowsExactGitHubNumberAndRepository() {
        launchApp(extraArguments: Self.morningClockArguments + ["-TagwerkUITestGitHubTasks", "-TagwerkUITestRoute", "plan/unplanned"])
        let field = app.textFields["Ungeplante suchen"].firstMatch
        eventually("The drawer did not open") { field.exists && field.isHittable }
        field.tap()
        field.typeText("#30")
        waitFor("Keine Treffer für „#30“.")
        field.typeText("1")
        waitFor("#301 Sprachmodell wechseln")
        waitFor("melvinmng/tagwerk-beispiel")
    }

    func testMonthPickerShowsJiraKeyAndProject() {
        launchApp(extraArguments: Self.morningClockArguments + ["-TagwerkUITestJiraTasks", "-TagwerkUITestScreen", "layout.monthTasks"])
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("app-42")
        let issue = app.buttons["APP-42 Beispielvorgang"].firstMatch
        XCTAssertTrue(issue.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue((issue.value as? String)?.contains("Jira · Entwicklung") == true)
        XCTAssertFalse(app.buttons["Literatur sichten"].firstMatch.exists)
    }
}
