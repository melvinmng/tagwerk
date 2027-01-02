import XCTest

final class BooksUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let reader = name.contains("testReader")
        let modules = reader ? "books,notes" : (name.contains("ReadingHabit") ? "books,capture" : "books")
        var arguments = Self.morningClockArguments + ["-TagwerkUITestModules", modules]
        if reader { arguments += ["-TagwerkUITestParallelBooks", "-TagwerkUITestBookReader"] }
        if name.contains("English") { arguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"] }
        if name.contains("testMinuteGoal") { arguments.append("-TagwerkUITestBookGoal") }
        if name.contains("Parallel") { arguments.append("-TagwerkUITestParallelBooks") }
        if name.contains("ReadingPace") { arguments.append("-TagwerkUITestReadingPace") }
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
    private func action(_ action: String, book: String, above: Bool = false) -> XCUIElement {
        let match = action == "adjust" ? "label CONTAINS %@" : "value == %@"
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@ AND " + match, "books.\(action).", book)
        let button = app.buttons.matching(predicate).firstMatch
        revealBookRow(button, above: above)
        XCTAssertGreaterThanOrEqual(button.frame.height, Self.minimumTapTarget)
        return button
    }

    /// The pinned search field covers part of the list even when the row reports hittable.
    private func revealBookRow(_ element: XCUIElement, above: Bool) {
        let search = app.descendants(matching: .any)["common.listSearch"].firstMatch
        for _ in 0..<32 {
            if element.exists {
                let frame = element.frame
                let top = search.exists ? search.frame.maxY : app.navigationBars.firstMatch.frame.maxY
                let bottom = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : app.frame.maxY
                if !frame.isEmpty, frame.minY >= top, frame.maxY <= bottom, element.isHittable { return }
                if !frame.isEmpty {
                    dragPageSlowly(by: (top + bottom) / 2 - frame.midY)
                    continue
                }
            }
            dragPage(towardsTop: above)
        }
        XCTFail("Could not reveal the complete book row: \(element)")
    }

    func testParallelLibrarySearchKeepsQuery() throws {
        openBooks()
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("Alpenlicht\n")
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'books.search.'")).firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout))
        hit.tap()
        let target = app.descendants(matching: .any)["search.book.target"].firstMatch
        XCTAssertTrue(target.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(target.label, "Buch, Alpenlicht, Seiten 1 bis 4")
        tapButton("Schließen")
        waitUntilGone(target)
        XCTAssertEqual(field.value as? String, "Alpenlicht")
        XCTAssertTrue(hit.exists)
        try Self.exportLayout(app, screen: "Bücher · Bibliothekssuche")
    }

    func testParallelLibraryChapterSearchPreservesQueryAndPausedPlanAX5() {
        openBooks()
        action("adjust", book: "Alpenlicht").tap()
        action("pause", book: "Alpenlicht").tap()
        let field = adaptiveListSearchField
        field.tap()
        field.typeText("Rückweg\n")
        waitUntilGone(app.keyboards.firstMatch)
        for (index, book) in ["Alpenlicht", "Blaue See"].enumerated() {
            let label = "Kapitel · \(book), Rückweg, Seiten 3 bis 4"
            let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'books.search.' AND label == %@", label)).firstMatch
            revealBookRow(hit, above: false)
            hit.tap()
            let detail = app.descendants(matching: .any)["search.book.target"].firstMatch
            XCTAssertTrue(detail.fastWaitForExistence(timeout: Self.timeout))
            XCTAssertEqual(detail.label, label)
            XCTAssertTrue(app.staticTexts[index == 0 ? "Pausiert" : "Aktiv"].exists)
            XCTAssertFalse(app.buttons["books.reader.close"].exists)
            tapButton("Schließen")
            waitUntilGone(detail)
            XCTAssertEqual(field.value as? String, "Rückweg")
            XCTAssertTrue(hit.isHittable)
        }
        tapButton("Suche leeren")
        _ = action("read", book: "Blaue See")
        _ = action("resume", book: "Alpenlicht")
    }

    func testParallelPlanControlsExpandIndependently() {
        openBooks()
        let first = action("adjust", book: "Alpenlicht")
        let firstID = String(first.identifier.dropFirst("books.adjust.".count))
        XCTAssertFalse(app.buttons["books.shift." + firstID].exists)
        XCTAssertEqual(first.value as? String, "Eingeklappt")
        first.tap()
        eventually("Expanded plan must expose its state") { first.value as? String == "Aufgeklappt" }
        _ = action("shift", book: "Alpenlicht")
        let second = action("adjust", book: "Blaue See")
        let secondID = String(second.identifier.dropFirst("books.adjust.".count))
        XCTAssertFalse(app.buttons["books.shift." + secondID].exists)
        second.tap()
        _ = action("redistribute", book: "Blaue See")
        action("adjust", book: "Alpenlicht", above: true).tap()
        XCTAssertFalse(app.buttons["books.shift." + firstID].exists)
        _ = action("shift", book: "Blaue See")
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
        action("reader", book: "Blaue See").tap()
        readerPage(3)
        verifyDisplayedText("An der Küste 3")
        waitUntilGone(tapButton("books.reader.close"))
        XCTAssertTrue(target.exists)
        tapButton("Close")
        waitUntilGone(target)
        tapButton("Cancel")
        waitUntilGone(field)

        // Reopen outside the chapter result so only a saved bookmark can select page three.
        openBooks()
        action("reader", book: "Blaue See").tap()
        XCTAssertTrue(app.buttons["books.reader.close"].firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "The library must present the second book’s reader after scrolling")
        readerPage(3)
        verifyDisplayedText("An der Küste 3")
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

    private func readerPage(_ page: Int) {
        let label = app.staticTexts["books.reader.page"].firstMatch
        let expected = name.contains("English") ? "Page \(page) of 4" : "Seite \(page) von 4"
        eventually("The reader should be on page \(page)") {
            label.exists && label.label == expected
        }
    }

    private func selectPageAndChoose(_ action: String) {
        let english = name.contains("English")
        let menu = app.buttons["books.reader.menu"].firstMatch
        XCTAssertTrue(menu.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(menu.label, english ? "Text selection and book note" : "Textauswahl und Buchnotiz")
        menu.tap()
        let select = tapButton(english ? "Select page text" : "Seitentext auswählen")
        waitUntilGone(select)
        tapButton("books.reader.menu")
        tapButton(action)
    }

    private func verifyDisplayedText(_ expected: String) {
        // Check the PDF itself, not just the page counter restored by SwiftUI.
        let english = name.contains("English")
        selectPageAndChoose(english ? "Summarize selection" : "Auswahl zusammenfassen")
        let preview = app.staticTexts["books.summary.selection"].firstMatch
        XCTAssertTrue(preview.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(preview.label, expected)
        tapButton(english ? "Close" : "Schließen")
        waitUntilGone(preview)
    }

    func testReaderFocusTimesTheSectionAcrossPDFAndPauseAX5() throws {
        openBooks()
        let start = action("focus", book: "Alpenlicht")
        XCTAssertEqual(start.label, "Lesefokus starten · 5 Min.")
        start.tap()
        let time = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'books.time.'")).firstMatch
        scrollTo(time)
        let initial = time.label
        eventually("Active reading time must advance") { time.exists && time.label != initial }
        action("reader", book: "Alpenlicht", above: true).tap()
        readerPage(2)
        tapButton("books.reader.next")
        readerPage(3)
        waitUntilGone(tapButton("books.reader.close"))
        action("pauseFocus", book: "Alpenlicht").tap()
        let resume = action("resumeFocus", book: "Alpenlicht")
        XCTAssertEqual(resume.label, "Lesefokus fortsetzen")
        try AuditAllowlist.audit(app, screen: "AX5 Bücher · Lesefokus", for: [.textClipped])
        // Dynamic Type audits can move the action behind the pinned search field.
        revealBookRow(resume, above: true)
        resume.tap()
        action("stopFocus", book: "Alpenlicht").tap()
        _ = action("discardTime", book: "Alpenlicht")
        revealBookRow(time, above: true)
        let measured = time.label
        action("read", book: "Alpenlicht").tap()
        let saved = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'books.savedTime.'")).firstMatch
        revealBookRow(saved, above: true)
        XCTAssertEqual(saved.label, measured)
        action("undo", book: "Alpenlicht").tap()
        waitUntilGone(saved)
        _ = action("focus", book: "Alpenlicht", above: true)
    }

    func testParallelEveningFocusSkipLeavesNoMeasuredSection() {
        tab("Plugins")
        openEvening()
        action("focus", book: "Alpenlicht").tap()
        _ = action("pauseFocus", book: "Alpenlicht")
        action("skip", book: "Alpenlicht").tap()
        scrollTo(app.staticTexts["Heute übersprungen"].firstMatch)
        _ = action("focus", book: "Blaue See")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'books.savedTime.'")).firstMatch.exists)
    }

    func testParallelReadingPaceEnglishAX5() throws {
        openBooks()
        let start = action("focus", book: "Alpenlicht")
        XCTAssertEqual(start.label, "Start reading focus · 5 min")
        let detail = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'books.pace.'")).firstMatch
        scrollTo(detail)
        XCTAssertTrue(detail.label.contains("3 sections") && detail.label.contains("3 pages"))
        let accept = action("acceptPace", book: "Alpenlicht")
        XCTAssertEqual(accept.label, "Use 3 min per page")
        try AuditAllowlist.audit(app, screen: "AX5 Books · Reading pace", for: [.textClipped])
        // Dynamic Type audits can move the action behind the pinned search field.
        revealBookRow(accept, above: true)
        accept.tap()
        waitUntilGone(accept)
        let undo = action("undo", book: "Alpenlicht")
        undo.tap()
        waitUntilGone(undo)
        // Undo inserts the entire pace section again. Anchor on the stable
        // preceding row before scrolling down through the restored suggestion.
        _ = action("focus", book: "Alpenlicht", above: true)
        let keep = action("keepPace", book: "Alpenlicht")
        XCTAssertEqual(keep.label, "Keep current reading pace")
        keep.tap()
        waitUntilGone(keep)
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
        verifyDisplayedText("Wege über den Pass 3")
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
        onScreen(label: "Lokal").tap()
        tapButton("Hinzufügen")
        waitUntilGone(title)
        readerPage(2)
        waitUntilGone(tapButton("books.reader.close"))
        tapButton("Abschließen")
        waitUntilGone(app.navigationBars["Tagesabschluss"])

        let task = "Wege über den Pass 2"
        tab("Planen")
        openSearch(typing: task + "\n")
        waitUntilGone(app.keyboards.firstMatch)
        let hit = app.buttons[AccessibilityID.Tasks.row(task)].firstMatch
        // Search can expose the row before it has an activation point after keyboard dismissal.
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout), "Missing task from the selected page")
        waitUntilScreenIsStable()
        eventually("The task from the selected page is not reachable") {
            guard let frame = try? hit.snapshot().frame, !frame.isEmpty,
                  app.frame.contains(frame) else { return false }
            return hit.isHittable
        }
        hit.tap()
        let editor = app.textFields[AccessibilityID.Tasks.editorTitle].firstMatch
        XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(editor.value as? String, task)
        let source = app.descendants(matching: .any)
            .matching(NSPredicate(format: "value == %@", "Alpenlicht · Seite 2")).firstMatch
        scrollTo(source)
        XCTAssertEqual(source.value as? String, "Alpenlicht · Seite 2")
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
        action("adjust", book: "Island").tap()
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
        action("adjust", book: "Alpenlicht").tap()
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
        waitUntilGone(read)
        revealBookRow(app.staticTexts["Bis Seite 1 gelesen"].firstMatch, above: true)
        _ = action("summary", book: "Alpenlicht")
        _ = action("read", book: "Blaue See")
        try AuditAllowlist.audit(app, screen: "AX5 Bücher · Zweiter Leseplan", for: [.textClipped])
    }
}
