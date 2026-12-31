import XCTest

final class BooksUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let modules = name.contains("ReadingHabit") ? "books,capture" : "books"
        var arguments = Self.morningClockArguments + ["-TagwerkUITestModules", modules]
        if name.contains("English") { arguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"] }
        if name.contains("testMinuteGoal") { arguments.append("-TagwerkUITestBookGoal") }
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

    func testParallelGlobalBookSearchOpensPlannedRange() {
        openSearch(typing: "Alpenlicht\n")
        let hit = app.buttons["search.book"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(hit.label, "Buch, Alpenlicht, Seiten 1 bis 4")
        hit.tap()
        let target = app.descendants(matching: .any)["search.book.target"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(target.label, "Buch, Alpenlicht, Seiten 1 bis 4")
        XCTAssertTrue(app.staticTexts["Aktiv"].exists)
        _ = action("open", book: "Alpenlicht")
        tapButton("Schließen")
        waitUntilGone(target)
        XCTAssertTrue(hit.exists)
    }

    func testParallelGlobalChapterSearchEnglishAX5() throws {
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["Search"]
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("ruckweg\n")
        waitUntilGone(app.keyboards.firstMatch)
        let predicate = NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "search.chapter", "Blaue See")
        let hit = app.buttons.matching(predicate).firstMatch
        scrollTo(hit)
        XCTAssertGreaterThanOrEqual(hit.frame.height, Self.minimumTapTarget)
        XCTAssertEqual(hit.label, "Chapter · Blaue See, Rückweg, Pages 3 to 4")
        try AuditAllowlist.audit(app, screen: "AX5 Books · Search", for: [.textClipped])
        hit.tap()
        let target = app.descendants(matching: .any)["search.book.target"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(target.label, "Chapter · Blaue See, Rückweg, Pages 3 to 4")
        scrollTo(app.buttons["Summarize a chapter"].firstMatch)
        try AuditAllowlist.audit(app, screen: "AX5 Books · Chapter", for: [.textClipped])
    }

    func testParallelReadingHabitFollowsSkipReadAndUndo() {
        tab("Erfassen")
        captureButton("Gewohnheit anlegen").tap()
        let field = app.textFields["Name"]
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("Lesepause\n")
        waitUntilGone(app.keyboards.firstMatch)
        let source = app.buttons["habit.source.reading"]
        scrollTo(source)
        XCTAssertEqual(source.label, "Mindestens eine Buchseite gelesen")
        source.tap()
        eventually("Reading source must be selected") { source.isSelected }
        tapButton("Fertig")
        waitUntilGone(app.navigationBars["Neue Gewohnheit"])
        func checkState(_ expected: String) {
            tab("Erfassen")
            let row = captureButton("Lesepause")
            eventually("Expected reading state: \(expected)") {
                (row.value as? String)?.hasPrefix(expected) == true
            }
        }
        openBooks()
        action("skip", book: "Alpenlicht").tap()
        checkState("offen, hakt sich selbst ab")
        tab("Plugins")
        action("read", book: "Blaue See").tap()
        checkState("automatisch erfüllt")
        tab("Plugins")
        action("undo", book: "Blaue See").tap()
        checkState("offen, hakt sich selbst ab")
    }

    func testPluginOpensImporter() {
        openBooks()
        XCTAssertTrue(app.buttons["books.import"].waitForExistence(timeout: Self.timeout))
    }

    func testMinuteGoalPreservesPagesAndSavesTheTypedBudget() {
        openBooks()
        action("redistribute", book: "Island").tap()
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
        action("redistribute", book: "Island").tap()
        let pages = app.descendants(matching: .any)["books.dailyPages"].firstMatch
        XCTAssertTrue(pages.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(pages.value as? String, "6")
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
