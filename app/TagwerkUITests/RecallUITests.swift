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
        tapRow("plugins.recall")
        tapRow("recall.newDeck")
        typeIn("recall.name", text: "Orbit")
        tapRow("recall.saveDeck")
        tapRow("recall.deck")
        tapRow("recall.newCard")
    }

    func testOptInCreateFlipAndRate() {
        tab("Plugins")
        XCTAssertFalse(app.buttons["plugins.recall"].exists)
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
        tapRow("recall.rate.easy")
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
        tapRow("plugins.recall")
        tapRow("recall.transfer")
        tapRow("recall.direction")
        onScreen(label: "Export").tap()
        XCTAssertFalse(app.buttons["recall.confirmExport"].exists)
        tapRow("recall.preview")
        tapRow("recall.confirmExport")
        onScreen(label: "Abbrechen|Cancel", matching: true).tap()
        let confirm = app.buttons["recall.confirmExport"].firstMatch
        eventually("Folder selection did not return to the preview") { confirm.exists && confirm.isHittable }
        XCTAssertFalse(app.staticTexts["recall.success"].exists)
    }

    func testEnglishSourcePickerAndCardAtAX5() throws {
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
        tapRow("recall.openSource")
        XCTAssertTrue(app.buttons["books.reader.close"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }
}
