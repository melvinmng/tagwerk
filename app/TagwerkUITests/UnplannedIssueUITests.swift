import XCTest

final class UnplannedIssueUITests: UITestCase {
    override var launchesInSetUp: Bool { false }

    func testDrawerSearchesSubprojectAndRestoresReminderListWhenCleared() {
        launchApp(extraArguments: Self.morningClockArguments + [
            "-TagwerkUITestGitHubTasks", "-TagwerkUITestUnplannedPath", "-TagwerkUITestRoute", "plan/unplanned"
        ])
        let field = onScreen(.textField, label: "Ungeplante suchen")
        field.tap()
        let query = "beispiel-projekt"
        field.typeText(query)
        waitFor("melvinmng/tagwerk-beispiel · Beispiel-Projekt")
        waitFor("#301 Sprachmodell wechseln")
        XCTAssertFalse(app.staticTexts["Literatur sichten"].exists)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: query.count))
        waitFor("Literatur sichten")
        waitFor("Demo Aufgaben")
    }

    func testMonthPickerSearchesBySubproject() {
        launchApp(extraArguments: Self.morningClockArguments + [
            "-TagwerkUITestGitHubTasks", "-TagwerkUITestUnplannedPath", "-TagwerkUITestScreen", "layout.monthTasks"
        ])
        let field = adaptiveListSearchField
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("wechseln beispiel-projekt")
        let issue = app.buttons["#301 Sprachmodell wechseln"].firstMatch
        XCTAssertTrue(issue.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(issue.value as? String, "melvinmng/tagwerk-beispiel · Beispiel-Projekt")
        XCTAssertFalse(app.buttons["Literatur sichten"].exists)
    }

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
