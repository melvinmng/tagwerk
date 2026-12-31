import XCTest

/// The way to a settings page through the list: the audits of the settings pages open them directly with
/// `-TagwerkUITestScreen` (see `AccessibilityAuditRecipesUITests.auditSettings`), so this test keeps the navigation covered.
final class SettingsNavigationUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        if name.contains("ChatGPTSignOutRetry") { return ["-TagwerkDemoAI", "-TagwerkFailChatGPTDeletion"] }
        guard name.contains("MixedContact") else { return super.extraLaunchArguments }
        return ["-TagwerkUITestGitHubTasks", "-TagwerkUITestGitHubWaiting", "-TagwerkUITestJiraTasks", "-TagwerkUITestJiraWaiting"]
    }

    func testChatGPTSignOutRetryAfterReopeningSettings() {
        tab("Einstellungen")
        openSettingsRow("KI", fromTop: false)
        tapButton("Abmelden")
        let warning = app.staticTexts["chatGPT.deletionWarning"].firstMatch
        let retry = app.buttons["ChatGPT-Anmeldedaten erneut löschen"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(warning.label.contains("abgemeldet"))
        XCTAssertTrue(warning.label.contains("Schlüsselbund"))
        XCTAssertFalse(app.buttons["Abmelden"].exists)
        XCTAssertTrue(retry.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(retry.isHittable)
        XCTAssertTrue(app.staticTexts["chatGPT.planNotice"].firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Einstellungen"].waitForExistence(timeout: Self.timeout))
        openSettingsRow("KI", fromTop: false)
        XCTAssertTrue(warning.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(retry.waitForExistence(timeout: Self.timeout))
        retry.tap()
        waitUntilGone(warning)
        XCTAssertFalse(retry.exists)
        assertChatGPTPlanNotice()
        XCTAssertFalse(app.buttons["Abmelden"].exists)
    }

    func testJiraWithoutBuildDefaultOffersSetupAndTheBundledTemplate() throws {
        let hit = searchSettings(for: "Boards", hit: "Jira")
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout))
        hit.tap()
        let setup = app.buttons["jira.service"].firstMatch
        XCTAssertTrue(setup.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        scrollClearOfTabBar(setup).tap()
        let field = app.textFields["jira.service.address"].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(field.label, "HTTPS-Adresse")
        XCTAssertEqual(field.placeholderValue, "https://login.example.org")
        let check = app.buttons["jira.service.check"].firstMatch
        XCTAssertFalse(check.isEnabled)
        try Self.exportLayout(app, screen: "Einstellungen › Jira › Anmeldedienst")
        let template = app.descendants(matching: .any)["jira.service.template"].firstMatch
        scrollTo(template)
        XCTAssertTrue(template.isHittable)
    }

    func testMixedContactJoinsJiraBlockerToTheExistingGitHubContact() throws {
        let hit = searchSettings(for: "Boards", hit: "Jira")
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout))
        hit.tap()
        let contacts = app.buttons["Remote-Kontakte"].firstMatch
        XCTAssertTrue(contacts.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        scrollClearOfTabBar(contacts).tap()
        let account = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Kim Berger")).firstMatch
        XCTAssertTrue(account.fastWaitForExistence(timeout: Self.timeout))
        account.tap()
        let existing = app.buttons["Alex Weber"].firstMatch
        XCTAssertTrue(existing.fastWaitForExistence(timeout: Self.timeout))
        existing.tap()
        XCTAssertTrue(app.navigationBars["Remote-Kontakte"].fastWaitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Einstellungen › Remote-Kontakte")
        tab("Aufgaben")
        selectSegment("Remote")
        waitUntilScreenIsStable()
        for title in ["Beispielvorgang", "Sprachmodell wechseln"] {
            let row = app.buttons[AccessibilityID.Tasks.row(title)].firstMatch
            _ = scrollClearOfTabBar(row)
            XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
            XCTAssertTrue(row.label.contains("Alex Weber"), row.label)
        }
    }

    func testCreateCalendarFromSources() throws {
        let hit = searchSettings(for: "Kalender hinzufügen", hit: "Kalender")
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout))
        hit.tap()
        let add = app.buttons["Kalender hinzufügen"]
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout))
        add.tap()
        let field = app.textFields["Kalendername"]
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["Anlegen"].isEnabled)
        try Self.exportLayout(app, screen: "Kalender › Neuer Kalender")
        field.tap()
        field.typeText("Demo Freizeit")
        app.buttons["Anlegen"].tap()
        waitUntilGone(field)
        let created = app.buttons["Demo Freizeit"].firstMatch
        dragUntilClearOfBars(created, towardsTopWhileAbsent: false, what: "New calendar")
        XCTAssertTrue(created.isSelected, "The newly created calendar must be active")
    }

    func testSettingsPageOpensFromItsRow() throws {
        tab("Einstellungen")
        try Self.exportLayout(app, screen: "Einstellungen › Übersicht")
        // "Einkaufsliste" is the page closest to the top of the list; the launch starts at the top.
        openSettingsRow("Einkaufsliste", fromTop: false)
        XCTAssertTrue(app.navigationBars["Einkaufsliste"].fastWaitForExistence(timeout: Self.timeout), "Shopping settings did not open")
        // The back button leads to the list again.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Einstellungen"].fastWaitForExistence(timeout: Self.timeout), "The settings list did not come back")
    }

    /// Types into the search field of the settings tab and returns the hit row that starts with `title`.
    private func searchSettings(for text: String, hit title: String) -> XCUIElement {
        tab("Einstellungen")
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "The settings have no search field")
        field.tap()
        field.typeText(text)
        return app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    func testSettingsSearch_opensNestedPage() {
        // "Stimme" is a keyword of "KI › Spracheingabe und Vorlesen", a page two levels down.
        let hit = searchSettings(for: "Stimme", hit: "Spracheingabe und Vorlesen")
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout), "The page is not among the hits")
        hit.tap()
        XCTAssertTrue(app.navigationBars["Spracheingabe und Vorlesen"].fastWaitForExistence(timeout: Self.timeout),
                      "The page did not open from the hit")
        // Back leads to the page "KI", the page above it.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["KI"].fastWaitForExistence(timeout: Self.timeout), "The page above did not show")
    }

    func testSettingsSearch_rowWithoutPage_showsTheListAtTheRow() {
        // "Puffer" is a row of the main list: the hit opens the list and scrolls to the row.
        let hit = searchSettings(for: "Puffer", hit: "Puffer")
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout), "The row is not among the hits")
        hit.tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Puffer")).firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "The list does not show the row")
        eventually("The row \"Puffer\" is not on the screen") { row.isHittable }
    }

    func testSettingsSearch_noHit_showsEmptyState() {
        _ = searchSettings(for: "xyzzy", hit: "xyzzy")
        let empty = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "xyzzy")).firstMatch
        XCTAssertTrue(empty.fastWaitForExistence(timeout: Self.timeout), "No empty state for a search without hits")
    }
}
