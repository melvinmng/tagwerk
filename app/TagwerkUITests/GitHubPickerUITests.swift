import XCTest

/// The picker sheets of a GitHub issue ("Repository wählen", "Projekte"). UI tests have no GitHub catalog, so the app shows the
/// sheets with invented repositories and projects (`-TagwerkUITestScreen github.repositoryPicker` / `github.projectPicker`).
final class GitHubRepositoryPickerUITests: UITestCase {
    override var extraLaunchArguments: [String] { ["-TagwerkUITestScreen", "github.repositoryPicker"] }

    func testRepositoryPicker_findsRepositoryBySearch() throws {
        XCTAssertTrue(app.navigationBars["Repository wählen"].fastWaitForExistence(timeout: Self.timeout), "The picker did not open")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "The picker has no search field")
        field.tap()
        field.typeText("klausuren")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "klausuren")).firstMatch
            .fastWaitForExistence(timeout: Self.timeout), "A search without hits shows no empty state")
        try Self.exportLayout(app, screen: "GitHub › Ohne Treffer")
        replaceText(of: field, with: "repository-17")
        let hit = app.buttons["beispiel/repository-17"].firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout), "The repository is not among the hits")
        try Self.exportLayout(app, screen: "GitHub › Repositorysuche")
        hit.tap()
        XCTAssertTrue(app.navigationBars["Repository wählen"].fastWaitForNonExistence(timeout: Self.timeout), "The sheet stayed open after the choice")
    }

    func testRepositoryPicker_listsRecentRepositoriesFirstAndTheCountOfAll() throws {
        XCTAssertTrue(app.navigationBars["Repository wählen"].fastWaitForExistence(timeout: Self.timeout), "The picker did not open")
        XCTAssertTrue(app.staticTexts["Zuletzt verwendet"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "No section of recent repositories")
        XCTAssertTrue(app.staticTexts["Weitere Repositories (26 von 28)"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The count of all repositories is wrong")
        let current = app.buttons["beispiel/app"].firstMatch
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "beispiel/app")).count, 1)
        XCTAssertTrue(current.isSelected)
        XCTAssertGreaterThanOrEqual(current.frame.height, Self.minimumTapTarget)
        XCTAssertLessThanOrEqual(current.frame.maxY, app.staticTexts["Weitere Repositories (26 von 28)"].firstMatch.frame.minY)
        try Self.exportLayout(app, screen: "GitHub › Zuletzt verwendet")
    }
}

final class GitHubProjectPickerUITests: UITestCase {
    override var extraLaunchArguments: [String] { ["-TagwerkUITestScreen", "github.projectPicker"] }

    func testProjectPicker_choosesSeveralProjectsAndCloses() throws {
        XCTAssertTrue(app.navigationBars["Projekte (1)"].fastWaitForExistence(timeout: Self.timeout), "The picker did not open")
        let project = app.buttons["Studium und Klausuren"].firstMatch
        guard project.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing project") }
        waitUntilScreenIsStable()
        let height = project.frame.height
        XCTAssertFalse(project.isSelected)
        project.tap()
        XCTAssertTrue(app.navigationBars["Projekte (2)"].fastWaitForExistence(timeout: Self.timeout), "The second project was not counted")
        eventually("Both projects must be selected") { project.isSelected && self.app.buttons["App"].firstMatch.isSelected }
        XCTAssertEqual(project.frame.height, height, accuracy: 1)
        try Self.exportLayout(app, screen: "GitHub › Projekte")
        app.buttons["Fertig"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Projekte (2)"].fastWaitForNonExistence(timeout: Self.timeout), "The sheet stayed open after \"Fertig\"")
    }

    func testProjectPicker_noProjectClearsTheChoice() {
        XCTAssertTrue(app.navigationBars["Projekte (1)"].fastWaitForExistence(timeout: Self.timeout), "The picker did not open")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Kein Projekt")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Kein Projekt"].firstMatch.isSelected)
        XCTAssertFalse(app.buttons["App"].firstMatch.isSelected)
        XCTAssertTrue(app.navigationBars["Projekte"].fastWaitForExistence(timeout: Self.timeout), "\"Kein Projekt\" did not clear the choice")
    }
}
