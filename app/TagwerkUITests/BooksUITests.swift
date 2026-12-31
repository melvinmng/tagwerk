import XCTest

final class BooksUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        var arguments = Self.morningClockArguments + ["-TagwerkUITestModules", "books"]
        if name.contains("Parallel") { arguments.append("-TagwerkUITestParallelBooks") }
        if name.contains("AX5") { arguments += ["-TagwerkUITestTextSize", "accessibility5"] }
        return arguments
    }

    private func openBooks() {
        tab("Plugins")
        let tile = app.buttons["plugins.books"]
        scrollTo(tile)
        tile.tap()
        XCTAssertTrue(app.navigationBars["Bücher"].waitForExistence(timeout: Self.timeout))
    }

    private func openEvening() {
        captureButton("Tagesabschluss").tap()
        XCTAssertTrue(app.navigationBars["Tagesabschluss"].waitForExistence(timeout: Self.timeout))
    }

    /// The value is also what identifies the book when navigating between buttons with VoiceOver.
    private func action(_ action: String, book: String) -> XCUIElement {
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@ AND value == %@", "books.\(action).", book)
        let button = app.buttons.matching(predicate).firstMatch
        scrollTo(button, maxSwipes: 24)
        XCTAssertGreaterThanOrEqual(button.frame.height, Self.minimumTapTarget)
        return button
    }

    func testPluginOpensImporter() {
        openBooks()
        XCTAssertTrue(app.buttons["books.import"].waitForExistence(timeout: Self.timeout))
    }

    func testParallelPauseAndResumeKeepBothEveningSessions() {
        openBooks()
        XCTAssertTrue(app.switches["books.evening"].firstMatch.waitForExistence(timeout: Self.timeout))
        action("pause", book: "Alpenlicht").tap()
        action("resume", book: "Alpenlicht").tap()
        app.navigationBars["Bücher"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Plugins"].waitForExistence(timeout: Self.timeout))
        openEvening()
        let first = action("read", book: "Alpenlicht")
        let id = first.identifier
        first.tap()
        scrollTo(app.staticTexts["Bis Seite 1 gelesen"].firstMatch)
        let second = action("read", book: "Blaue See")
        XCTAssertNotEqual(second.identifier, id)
        action("skip", book: "Blaue See").tap()
        scrollTo(app.staticTexts["Heute übersprungen"].firstMatch)
    }

    func testParallelBookActionsAX5() throws {
        openBooks()
        let read = action("read", book: "Alpenlicht")
        XCTAssertEqual(read.label, "Als gelesen markieren")
        try AuditAllowlist.audit(app, screen: "AX5 Bücher", for: [.textClipped])
        read.tap()
        scrollTo(app.staticTexts["Bis Seite 1 gelesen"].firstMatch)
        _ = action("summary", book: "Alpenlicht")
        _ = action("read", book: "Blaue See")
        try AuditAllowlist.audit(app, screen: "AX5 Bücher · Zweiter Leseplan", for: [.textClipped])
    }
}
