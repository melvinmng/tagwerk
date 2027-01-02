import XCTest

/// Enter every plugin through its actual tile, including modules hidden in a new installation.
final class PluginLayoutUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        if name.contains("ModuleShortcut") {
            return Self.morningClockArguments + ["-TagwerkUITestModules", "none", "-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"]
        }
        if name.contains("SleepHistoryAX5") {
            return Self.morningClockArguments + ["-TagwerkUITestTextSize", "accessibility5"]
        }
        let appearance = name.contains("LargeText") ? ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] : []
        return Self.morningClockArguments + ["-TagwerkUITestFinance", "-TagwerkUITestFriends"] + appearance
    }

    private func open(_ name: String) throws {
        tab("Plugins")
        XCTAssertTrue(app.navigationBars["Plugins"].fastWaitForExistence(timeout: Self.timeout))
        if name == "Wecker" { try Self.exportLayout(app, screen: "Plugins › Übersicht") }
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        scrollClearOfNotice(tile)
        XCTAssertGreaterThanOrEqual(tile.frame.height, Self.minimumTapTarget, "\(name) is too small to tap reliably")
        tile.tap()
    }

    private func inspect(_ name: String, title: String? = nil) throws {
        try open(name)
        let destination = title ?? name
        guard app.navigationBars[destination].fastWaitForExistence(timeout: Self.timeout) else {
            XCTFail("The tile \(name) did not open \(destination)")
            return
        }
        try AuditAllowlist.audit(app, screen: "Plugins › \(destination)", for: [.textClipped])
    }

    func testModuleShortcutWithOnlyFixedRoutines() throws {
        tab("Plugins")
        let button = app.navigationBars.buttons["plugins.modulesShortcut"].firstMatch
        XCTAssertTrue(button.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(button.label, "Module verwalten")
        let row = app.buttons["plugins.manageModules"].firstMatch
        dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: "Module count")
        XCTAssertTrue(row.label.contains("0 von ") && row.label.contains("Modulen aktiv"), row.label)
        try AuditAllowlist.audit(app, screen: "Modules AX5 dark", for: [.textClipped])
        button.tap()
        let toggle = app.switches["settings.module.decisions"].firstMatch
        dragUntilClearOfBars(toggle, towardsTopWhileAbsent: false, what: "Decision module")
        XCTAssertEqual(toggle.value as? String, "0")
    }

    func testAlarmAndSleep() throws {
        try inspect("Wecker")
        XCTAssertTrue(app.buttons["wake.add"].firstMatch.isHittable)
        XCTAssertFalse(app.buttons["wake.tomorrow"].firstMatch.exists)
        app.navigationBars.buttons["wake.add"].firstMatch.press(forDuration: 1.0)
        tapButton("Wecker für morgen")
        let tomorrow = app.navigationBars["Nur morgen"]
        XCTAssertTrue(tomorrow.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts["Nur diese Ausführung wird geändert. Die Serie bleibt erhalten."].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "in 1 Tag · ")).firstMatch
            .fastWaitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Wecker › Nur morgen")
        tomorrow.buttons["Abbrechen"].tap()
        waitUntilGone(tomorrow)
        let sleep = app.buttons["Schlaf & Geräusche"].firstMatch
        scrollTo(sleep)
        sleep.tap()
        XCTAssertTrue(app.navigationBars["Schlaf"].fastWaitForExistence(timeout: Self.timeout))
        let preview = app.descendants(matching: .any)["sleep.nextAlarm"].firstMatch
        XCTAssertTrue(preview.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(preview.label.contains("Kein Alarm geplant"), "Cancelling the alarm editor must leave the sleep preview empty")
        try AuditAllowlist.audit(app, screen: "Plugins › Schlaf", for: [.textClipped])
    }

    func testSleepHistoryAX5() throws {
        try open("Wecker")
        XCTAssertTrue(app.navigationBars["Wecker"].fastWaitForExistence(timeout: Self.timeout))
        let sleep = app.buttons["Schlaf & Geräusche"].firstMatch
        scrollTo(sleep)
        sleep.tap()
        XCTAssertTrue(app.navigationBars["Schlaf"].fastWaitForExistence(timeout: Self.timeout))
        for title in ["Schlafzeit starten", "Aufzeichnung beenden"] {
            let action = app.buttons[title].firstMatch
            dragUntilClearOfBars(action, towardsTopWhileAbsent: false, what: title)
            XCTAssertGreaterThanOrEqual(action.frame.height, Self.minimumTapTarget)
            action.tap()
        }
        let night = app.descendants(matching: .any)["sleep.night"].firstMatch
        dragUntilClearOfBars(night, towardsTopWhileAbsent: false, what: "Recorded night")
        XCTAssertTrue(night.label.contains("–"), "The combined label must include the recorded interval")
        try AuditAllowlist.audit(app, screen: "Plugins › Schlaf › Verlauf AX5", for: [.textClipped])
    }

    func testMorning() throws { try inspect("Tagesstart") }
    func testEvening() throws {
        try inspect("Tagesabschluss")
        let setup = app.buttons["evening.setupChecklist"].firstMatch
        scrollTo(setup)
        XCTAssertTrue(setup.isHittable)
        setup.tap()
        let settings = app.navigationBars["Routinen"].firstMatch
        XCTAssertTrue(settings.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Standard-Checkliste einfügen"].firstMatch.exists)
        settings.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Tagesabschluss"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(setup.fastWaitForExistence(timeout: Self.timeout))
    }
    func testNotes() throws { try inspect("Notizen") }
    func testRecipes() throws {
        try inspect("Rezepte")
        XCTAssertTrue(app.buttons["Neues Rezept"].firstMatch.isHittable)
        assertTemplateFreeCapture()
        let recipe = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Demo Linsensuppe")).firstMatch
        XCTAssertTrue(recipe.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(recipe.label.contains("4 Portionen · 5 Zutaten · 2 Schritte"))
    }

    func testLargeTextRecipeSearch() throws {
        try open("Rezepte")
        XCTAssertTrue(app.navigationBars["Rezepte"].fastWaitForExistence(timeout: Self.timeout))
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("Zitronensorbet\n")
        let empty = app.staticTexts["Keine Rezepte gefunden."].firstMatch
        scrollTo(empty)
        try Self.exportLayout(app, screen: "Rezepte › Keine Treffer bei großer Schrift")
        tapButton("Suche leeren")
        let recipe = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Demo Linsensuppe")).firstMatch
        scrollTo(recipe)
        XCTAssertFalse(empty.exists)
    }

    func testFinance() throws { try inspect("Finanzen") }
    func testFriends() throws { try inspect("Freunde") }
    func testJournal() throws {
        try inspect("Journal", title: "Tagebuch mit Gott")
        XCTAssertTrue(app.buttons["Heute schreiben"].firstMatch.isHittable)
        assertTemplateFreeCapture()
        XCTAssertTrue(app.staticTexts["Notizen in diesem privaten Ordner werden nicht an ChatGPT gesendet."].firstMatch.exists)
    }

    private func assertTemplateFreeCapture() {
        let field = app.descendants(matching: .any)["Notiz ohne Vorlage"].firstMatch
        guard field.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing free note field") }
        XCTAssertTrue(field.isHittable)
        XCTAssertLessThanOrEqual(field.frame.maxY, app.tabBars.firstMatch.frame.minY + 1)
    }

    func testBibleStudy() throws { try inspect("Bible Study", title: "Bible Study starten") }

    func testShopping() throws {
        try open("Einkaufsliste")
        XCTAssertTrue(app.textFields["Artikel hinzufügen"].fastWaitForExistence(timeout: Self.timeout))
        let source = app.staticTexts["shopping.source"].firstMatch
        let heading = app.staticTexts["Was fehlt noch?"].firstMatch
        let guidance = app.staticTexts["Artikel eingeben und auf Plus tippen."].firstMatch
        guard source.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing shopping list name") }
        XCTAssertTrue(source.label.hasPrefix("Demo Einkauf"))
        XCTAssertLessThanOrEqual(heading.frame.maxY, guidance.frame.minY)
        XCTAssertLessThanOrEqual(guidance.frame.maxY, source.frame.minY)
        XCTAssertLessThanOrEqual(source.frame.maxY, app.textFields["Artikel hinzufügen"].firstMatch.frame.minY)
        try AuditAllowlist.audit(app, screen: "Plugins › Einkaufsliste", for: [.textClipped])
    }

    func testLargeTextPluginTiles() throws {
        tab("Plugins")
        XCTAssertTrue(app.navigationBars["Plugins"].fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "Plugins", for: [.textClipped, .contrast])
        for title in ["Wecker", "Tagesstart", "Tagesabschluss", "Notizen", "Rezepte", "Einkaufsliste",
                      "Finanzen", "Freunde", "Journal", "Bible Study"] {
            let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            _ = scrollClearOfTabBar(item, maxSwipes: 16)
            XCTAssertGreaterThanOrEqual(item.frame.height, Self.minimumTapTarget, "Tile too small: \(title)")
            XCTAssertLessThanOrEqual(item.frame.maxX, app.frame.maxX)
            if ["Finanzen", "Bible Study"].contains(title) {
                try Self.exportLayout(app, screen: "Plugins › \(title) – Liste bei großer Schrift")
            }
        }
    }
}
