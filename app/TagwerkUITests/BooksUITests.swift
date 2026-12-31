import XCTest

final class BooksUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        Self.morningClockArguments + ["-TagwerkUITestModules", "books"]
            + (name.contains("testMinuteGoal") ? ["-TagwerkUITestBookGoal"] : [])
    }

    func testPluginOpensImporter() {
        tab("Plugins")
        let tile = app.buttons["plugins.books"]
        scrollTo(tile)
        tile.tap()
        XCTAssertTrue(app.navigationBars["Bücher"].waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["books.import"].waitForExistence(timeout: Self.timeout))
    }

    func testMinuteGoalPreservesPagesAndSavesTheTypedBudget() {
        tab("Plugins")
        let tile = app.buttons["plugins.books"]
        scrollTo(tile)
        tile.tap()
        let edit = app.buttons["Neu verteilen"].firstMatch
        scrollTo(edit)
        edit.tap()
        let picker = app.buttons["books.goal"].firstMatch
        XCTAssertTrue(picker.fastWaitForExistence(timeout: Self.timeout))
        picker.tap()
        tapButton("Minuten pro Tag")
        let minutes = app.descendants(matching: .any)["books.dailyMinutes"].firstMatch
        XCTAssertTrue(minutes.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue((minutes.value as? String)?.contains("16") == true)
        replaceStepperValue(minutes, text: "1")
        XCTAssertTrue(app.staticTexts["Für eine Seite brauchst du mindestens 2 Min. pro Tag."]
            .fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["Offene Seiten neu verteilen"].exists)
        replaceStepperValue(minutes, text: "12")
        let save = app.buttons["Offene Seiten neu verteilen"]
        scrollTo(save)
        save.tap()
        waitUntilGone(save)
        scrollTo(edit)
        edit.tap()
        let pages = app.descendants(matching: .any)["books.dailyPages"].firstMatch
        XCTAssertTrue(pages.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(pages.value as? String, "6")
    }
}
