import XCTest

final class BooksUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let reader = name.contains("testReader")
        var arguments = Self.morningClockArguments + ["-TagwerkUITestModules", reader ? "books,notes" : "books"]
        if reader { arguments += ["-TagwerkUITestParallelBooks", "-TagwerkUITestBookReader"] }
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
        let title = name.contains("English") ? "Books" : "Bücher"
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: Self.timeout))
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

    private func readerPage(_ page: Int) {
        let label = app.staticTexts["books.reader.page"].firstMatch
        let expected = name.contains("English") ? "Page \(page) of 4" : "Seite \(page) von 4"
        eventually("The reader should be on page \(page)") {
            label.exists && label.label == expected
        }
    }

    private func selectPageAndChoose(_ action: String) {
        tapButton("books.reader.menu")
        let select = tapButton("Seitentext auswählen")
        waitUntilGone(select)
        tapButton("books.reader.menu")
        tapButton(action)
    }

    func testReaderResumesTheDisplayedPageWithoutCheckingOffAX5() throws {
        openBooks()
        action("reader", book: "Alpenlicht").tap()
        readerPage(2)
        let next = tapButton("books.reader.next")
        readerPage(3)
        XCTAssertEqual(next.label, "Nächste Seite")
        XCTAssertGreaterThanOrEqual(next.frame.height, Self.minimumTapTarget)
        try AuditAllowlist.audit(app, screen: "AX5 Buch lesen", for: [.textClipped])
        waitUntilGone(tapButton("books.reader.close"))
        action("reader", book: "Alpenlicht").tap()
        readerPage(3)
        // Check the PDF itself, not just the page counter restored by SwiftUI.
        selectPageAndChoose("Auswahl zusammenfassen")
        let preview = app.staticTexts["books.summary.selection"].firstMatch
        XCTAssertTrue(preview.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(preview.label, "Wege über den Pass 3")
        tapButton("Schließen")
        waitUntilGone(preview)
        waitUntilGone(tapButton("books.reader.close"))
        _ = action("read", book: "Alpenlicht")
    }

    func testReaderEveningQuoteAndEditableTaskUseTheSelectedPage() {
        tab("Plugins")
        openEvening()
        action("reader", book: "Alpenlicht").tap()
        readerPage(2)
        selectPageAndChoose("In Buchnotiz zitieren")
        for label in ["Seite 2", "Wege über den Pass 2"] {
            let line = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
            XCTAssertTrue(line.fastWaitForExistence(timeout: 3 * Self.timeout))
        }
        tapButton("Fertig")
        waitUntilGone(app.webViews.firstMatch)
        selectPageAndChoose("Als Aufgabe anlegen")
        let title = app.descendants(matching: .any)[AccessibilityID.Tasks.sharedTitle].firstMatch
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(title.value as? String, "Wege über den Pass 2")
        tapButton("Hinzufügen")
        waitUntilGone(title)
        readerPage(2)
    }

    func testReaderAllowsImageOnlyPagesAndExplainsMissingFilesInEnglish() {
        openBooks()
        action("reader", book: "Alpenlicht").tap()
        readerPage(2)
        tapButton("books.reader.next")
        readerPage(3)
        tapButton("books.reader.next")
        readerPage(4)
        waitFor("This page has no selectable text.")
        waitUntilGone(tapButton("books.reader.close"))
        action("reader", book: "Blaue See").tap()
        waitFor("PDF not on this device")
        XCTAssertFalse(app.buttons["books.reader.next"].exists)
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
