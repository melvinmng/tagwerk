import XCTest

final class BooksUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        Self.morningClockArguments + ["-TagwerkUITestModules", "books"]
    }

    func testPluginOpensImporter() {
        tab("Plugins")
        let tile = app.buttons["plugins.books"]
        scrollTo(tile)
        tile.tap()
        XCTAssertTrue(app.navigationBars["Bücher"].waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["books.import"].waitForExistence(timeout: Self.timeout))
    }
}
