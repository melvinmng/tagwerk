import XCTest

/// Exercise the plugin, real editor and source picker using only the in-memory notes and temporary PDF.
@MainActor
final class RecallUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let modules = name.contains("OptIn") ? "none" : "recall,notes,books"
        var arguments = ["-TagwerkUITestModules", modules]
        if name.contains("English") {
            arguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestTextSize", "accessibility5"]
        }
        if name.contains("Morning") || name.contains("Widget") {
            let route = name.contains("Morning") ? "routine/start" : "recall/study"
            arguments += ["-TagwerkUITestRecallDue", "-TagwerkUITestRoute", route] + Self.morningClockArguments
            if name.contains("WidgetWithConsent") { arguments.append("-TagwerkUITestRecallConsent") }
        } else {
            arguments.append("-TagwerkUITestBookGoal")
        }
        return arguments
    }

    private func tapRow(_ id: String) {
        let row = app.buttons[id].firstMatch
        dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: id)
        row.tap()
    }

    private func createDeck() {
        tab("Plugins")
        tapRow("plugins.learning")
        tapRow("recall.newDeck")
        typeIn("recall.name", text: "Orbit")
        tapRow("recall.saveDeck")
        tapRow("recall.deck")
        tapRow("recall.newCard")
    }

    func testCardPreviewKeepsBothEditableSources() {
        createDeck()
        tapButton("recall.front.format")
        tapButton("Formel im Text")
        let front = app.descendants(matching: .any)["recall.front"].firstMatch
        eventually("Missing formula delimiters") { front.value as? String == "$$" }
        front.typeText("2+2")
        typeIn("recall.back", text: "**4**")
        tapButton("recall.preview")
        let question = app.staticTexts["recall.front.preview"].firstMatch
        let answer = app.staticTexts["recall.back.preview"].firstMatch
        XCTAssertTrue(question.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(answer.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(answer.label, "4")
        tapButton("recall.preview")
        XCTAssertTrue(front.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(front.value as? String, "$2+2$")
        let back = app.descendants(matching: .any)["recall.back"].firstMatch
        XCTAssertEqual(back.value as? String, "**4**")
    }

    func testOptInCreateFlipAndRate() {
        tab("Plugins")
        XCTAssertFalse(app.buttons["plugins.learning"].exists)
        tapRow("plugins.manageModules")
        let toggle = app.switches["settings.module.recall"].firstMatch
        dragUntilClearOfBars(toggle, towardsTopWhileAbsent: false, what: "Flashcards switch")
        XCTAssertEqual(toggle.value as? String, "0")
        tapSettingsSwitch(toggle)
        eventually("Flashcards remained disabled") { toggle.value as? String == "1" }
        createDeck()
        typeIn("recall.front", text: "Roter Planet")
        typeIn("recall.back", text: "Mars")
        tapRow("recall.saveCard")
        tapRow("recall.study")
        let side = app.staticTexts["recall.side"].firstMatch
        XCTAssertTrue(side.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(side.label, "Vorderseite")
        XCTAssertEqual(side.value as? String, "Roter Planet")
        XCTAssertFalse(app.buttons["recall.rate.easy"].exists)
        tapRow("recall.flip")
        eventually("The answer did not replace the question") { side.value as? String == "Mars" }
        XCTAssertEqual(side.label, "Rückseite")
        tapRow("recall.rate.easy")
        XCTAssertTrue(app.staticTexts["recall.result"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Fertig")
        XCTAssertTrue(app.staticTexts["Keine Karten fällig"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testEnglishMorningOpensStudyAtAX5AndKeepsMorningOpenAfterRating() throws {
        let morning = app.navigationBars["Morning start"]
        XCTAssertTrue(morning.fastWaitForExistence(timeout: Self.timeout))
        let entry = app.buttons["recall.morning"].firstMatch
        dragUntilClearOfBars(entry, towardsTopWhileAbsent: false, what: "Morning flashcards")
        XCTAssertEqual(entry.label, "Flashcards, study for two minutes")
        XCTAssertEqual(entry.value as? String, "Due or new today: 1")
        XCTAssertGreaterThanOrEqual(entry.frame.height, Self.minimumTapTarget)
        scrollPageClearOfBarEdges(keepingVisible: entry)
        try AuditAllowlist.audit(app, screen: "Morning flashcards AX5", for: [.textClipped, .elementDetection])
        entry.tap()
        let side = app.staticTexts["recall.side"].firstMatch
        XCTAssertTrue(side.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(side.value as? String, "Red planet")
        tapRow("recall.flip")
        // The study sheet covers the tab bar. The final row can use its full height.
        let easy = app.buttons["recall.rate.easy"].firstMatch
        scrollTo(easy, maxSwipes: 16)
        easy.tap()
        XCTAssertTrue(app.staticTexts["recall.result"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Done")
        XCTAssertTrue(morning.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(entry.exists)
    }

    func testWidgetWithConsentOpensDueCardWithoutRatingIt() {
        let side = app.staticTexts["recall.side"].firstMatch
        XCTAssertTrue(side.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(side.value as? String, "Red planet")
        tapButton("recall.close")
        XCTAssertTrue(app.navigationBars["Lernen"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["recall.study"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testWidgetWithoutConsentOpensSettingsAndNeverStartsStudy() {
        let toggle = app.switches["recall.widget"].firstMatch
        XCTAssertTrue(app.navigationBars["Module verwalten"].fastWaitForExistence(timeout: Self.timeout))
        dragUntilClearOfBars(toggle, towardsTopWhileAbsent: false, what: "Flashcard widget consent")
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.staticTexts["recall.side"].exists)
        tapSettingsSwitch(toggle)
        eventually("Widget permission did not change") { toggle.value as? String == "1" }
        XCTAssertFalse(app.staticTexts["recall.side"].exists)
        tapSettingsSwitch(toggle)
        eventually("Widget permission remained enabled") { toggle.value as? String == "0" }
    }

    func testTransferRequiresExplicitExportAfterPreview() {
        tab("Plugins")
        tapRow("plugins.learning")
        tapRow("recall.transfer")
        tapRow("recall.direction")
        onScreen(label: "Export").tap()
        XCTAssertFalse(app.buttons["recall.confirmExport"].exists)
        tapRow("recall.preview")
        tapRow("recall.confirmExport")
        onScreen(label: "Abbrechen|Cancel", matching: true, timeout: 3 * Self.timeout).tap()
        let confirm = app.buttons["recall.confirmExport"].firstMatch
        eventually("Folder selection did not return to the preview") { confirm.exists && confirm.isHittable }
        XCTAssertFalse(app.staticTexts["recall.success"].exists)
    }

    private func checkReaderPage(_ number: Int) {
        let page = app.staticTexts["books.reader.page"].firstMatch
        let label = name.contains("English") ? "Page \(number) of 24" : "Seite \(number) von 24"
        eventually("The source reader should announce \(label)") { page.exists && page.label == label }
    }

    private func browseSource() {
        tapRow("recall.openSource")
        checkReaderPage(1)
        let next = app.buttons["books.reader.next"].firstMatch
        XCTAssertEqual(next.label, name.contains("English") ? "Next page" : "Nächste Seite")
        XCTAssertGreaterThanOrEqual(next.frame.height, Self.minimumTapTarget)
        next.tap()
        checkReaderPage(2)
        tapButton("books.reader.close")
        waitUntilGone(next)
    }

    func testBookDraftSurvivesOpeningAndPagingItsSource() {
        tab("Plugins")
        tapRow("plugins.books")
        let summary = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "books.summary.")).firstMatch
        dragUntilClearOfBars(summary, towardsTopWhileAbsent: false, what: "Book summary")
        summary.tap()
        XCTAssertTrue(app.navigationBars[name.contains("English") ? "Summary" : "Zusammenfassung"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapRow("recall.fromBook")
        tapRow("recall.addDeck")
        typeIn("recall.name", text: "Island")
        tapRow("recall.saveDeck")
        let front = app.descendants(matching: .any)["recall.front"].firstMatch
        replaceText(of: front, with: "Küste")
        browseSource()
        dragUntilClearOfBars(front, towardsTopWhileAbsent: true, what: "Edited question")
        XCTAssertEqual(front.value as? String, "Küste")
        tapRow("recall.saveCard")
        waitUntilGone(front)
        XCTAssertTrue(app.buttons["recall.fromBook"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testEnglishSourcePickerAndCardAtAX5() throws {
        tab("Plugins")
        tapRow("plugins.books")
        let pause = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "books.pause.")).firstMatch
        scrollTo(pause, maxSwipes: 24)
        XCTAssertEqual(pause.value as? String, "Island")
        pause.tap()
        let resume = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "books.resume.")).firstMatch
        dragUntilClearOfBars(resume, towardsTopWhileAbsent: true, what: "Paused book")
        app.navigationBars["Books"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Plugins"].fastWaitForExistence(timeout: Self.timeout))
        createDeck()
        XCTAssertTrue(app.navigationBars["Flashcard"].fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "Flashcard editor AX5", for: [.textClipped, .elementDetection])
        tapRow("recall.chooseSource")
        tapRow("recall.source.note")
        let open = app.buttons["recall.openSource"].firstMatch
        scrollTo(open, maxSwipes: 24)
        XCTAssertEqual(open.label, "Open source")
        XCTAssertGreaterThanOrEqual(open.frame.height, Self.minimumTapTarget)
        tapButton("Remove source")
        tapRow("recall.chooseSource")
        tapRow("recall.source.book")
        XCTAssertTrue(app.staticTexts["Island"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        browseSource()
        // A book-only link uses the saved bookmark. Browsing a paused plan must leave it untouched.
        tapRow("recall.openSource")
        checkReaderPage(1)
        tapButton("books.reader.close")
    }

    func testNoteOutlineSavesAndReopensBothDirections() {
        openNotes()
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Notizen, ")).firstMatch
        XCTAssertTrue(folder.fastWaitForExistence(timeout: Self.timeout))
        folder.tap()
        let note = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ideen Hausarbeit")).firstMatch
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout))
        note.tap()
        tapButton("Mehr")
        tapRow("learning.outline")
        let first = app.descendants(matching: .any)["learning.line.0"].firstMatch
        XCTAssertTrue(first.fastWaitForExistence(timeout: Self.timeout))
        replaceText(of: first, with: "Mars <> Rot")
        tapRow("learning.save")
        waitUntilGone(first)
        tapButton("Mehr")
        tapRow("learning.outline")
        XCTAssertTrue(first.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(first.value as? String, "Mars <> Rot")
        XCTAssertTrue(app.staticTexts["learning.count"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testNoteMenuProposesEditableSidesAndCreatesDeck() {
        openNotes()
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Notizen, ")).firstMatch
        XCTAssertTrue(folder.fastWaitForExistence(timeout: Self.timeout))
        folder.tap()
        let note = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ideen Hausarbeit")).firstMatch
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout))
        note.tap()
        tapButton("Mehr")
        let action = app.buttons["recall.fromNote"].firstMatch
        XCTAssertTrue(action.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(action.label, "Als Lernkarte sichern")
        action.tap()
        let front = app.descendants(matching: .any)["recall.front"].firstMatch
        XCTAssertTrue(front.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(front.value as? String, "Ideen Hausarbeit")
        let back = app.descendants(matching: .any)["recall.back"].firstMatch
        XCTAssertEqual(back.value as? String, "Gliederung überarbeiten\nZwei weitere Quellen suchen")
        tapRow("recall.addDeck")
        typeIn("recall.name", text: "Studium")
        tapRow("recall.saveDeck")
        XCTAssertTrue(front.fastWaitForExistence(timeout: Self.timeout))
        replaceText(of: front, with: "Was fehlt?")
        tapRow("recall.saveCard")
        waitUntilGone(front)
        XCTAssertTrue(app.buttons["Mehr"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testEnglishBookSummaryUsesLocalPagesAtAX5() throws {
        tab("Plugins")
        tapRow("plugins.books")
        let summary = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "books.summary.")).firstMatch
        dragUntilClearOfBars(summary, towardsTopWhileAbsent: false, what: "Book summary")
        summary.tap()
        XCTAssertTrue(app.navigationBars[name.contains("English") ? "Summary" : "Zusammenfassung"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        let action = app.buttons["recall.fromBook"].firstMatch
        scrollTo(action, maxSwipes: 24)
        XCTAssertEqual(action.label, "Save as flashcard")
        XCTAssertGreaterThanOrEqual(action.frame.height, Self.minimumTapTarget)
        action.tap()
        let front = app.descendants(matching: .any)["recall.front"].firstMatch
        XCTAssertTrue(front.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(front.value as? String, "Coast")
        let answer = app.descendants(matching: .any)["recall.back"].firstMatch
        scrollTo(answer, maxSwipes: 16)
        XCTAssertTrue((answer.value as? String)?.contains("Island 1") == true)
        let page = app.switches["recall.includePage"].firstMatch
        scrollTo(page, maxSwipes: 16)
        XCTAssertEqual(page.label, "Link page 1")
        XCTAssertEqual(page.value as? String, "1")
        tapSettingsSwitch(page)
        eventually("The page remained linked") { page.value as? String == "0" }
        try AuditAllowlist.audit(app, screen: "Flashcard book source AX5", for: [.textClipped, .elementDetection])
    }
}
