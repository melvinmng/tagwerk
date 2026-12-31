import XCTest

/// Exercise both the automatic-only state and a catalog with voices of different quality levels.
final class VoiceChoiceUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let catalog = name.contains("LargeVoiceCatalog")
        return ["-TagwerkDemoAI", "-TagwerkUITestScreen", "settings.ai.voice"]
            + (catalog ? ["-TagwerkUITestVoiceCatalog", "-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] : [])
    }

    func testLargeVoiceCatalogKeepsSampleSeparateFromSelection() throws {
        XCTAssertTrue(app.navigationBars["Spracheingabe und Vorlesen"].fastWaitForExistence(timeout: Self.timeout))
        let voice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Stimme Deutsch")).firstMatch
        scrollClearOfTabBar(voice, maxSwipes: 16).tap()
        let bar = app.navigationBars["Stimme Deutsch"].firstMatch
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Probe Automatisch"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        let choice = app.buttons["Alexandra Maria"].firstMatch
        let sample = app.buttons["Probe Alexandra Maria"].firstMatch
        scrollTo(sample)
        guard choice.exists, sample.exists else { return XCTFail("Missing loaded voice or its sample") }
        let footer = app.tabBars.firstMatch
        guard reveal(sample, bounds: { (bar.frame.maxY, footer.frame.minY) }) else { return }
        XCTAssertGreaterThanOrEqual(sample.frame.height, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(sample.frame.minY, choice.frame.maxY)
        XCTAssertFalse(choice.isSelected)
        try AuditAllowlist.audit(app, screen: "AX3/dark Stimmen › Geladene Stimmen", for: [.textClipped])
        sample.tap()
        XCTAssertFalse(choice.isSelected, "Playing a sample must not change the stored voice")
        choice.tap()
        eventually("Tapping the title did not select the voice") { choice.isSelected }
        bar.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Spracheingabe und Vorlesen"].fastWaitForExistence(timeout: Self.timeout))
        eventually("The settings row did not reflect the selection") {
            voice.exists && [voice.label, voice.value as? String ?? ""].joined(separator: " ").contains("Alexandra Maria")
        }
        try Self.exportLayout(app, screen: "AX3/dark Sprache › Ausgewählte Stimme")
    }

    func testVoicePageOpensFromItsRowAndKeepsAutomaticChosen() throws {
        XCTAssertTrue(app.navigationBars["Spracheingabe und Vorlesen"].fastWaitForExistence(timeout: Self.timeout), "Voice settings did not open")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Stimme Deutsch")).firstMatch
        scrollTo(row)
        row.tap()
        XCTAssertTrue(app.navigationBars["Stimme Deutsch"].fastWaitForExistence(timeout: Self.timeout), "The voice page did not open")
        let automatic = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Automatisch")).firstMatch
        XCTAssertTrue(automatic.fastWaitForExistence(timeout: Self.timeout), "The row Automatisch is missing")
        XCTAssertTrue(app.buttons["Probe Automatisch"].exists, "The sample of Automatisch is missing")
        XCTAssertTrue(app.buttons["iOS-Einstellungen öffnen"].exists, "The link to the iOS settings is missing")
        try Self.exportLayout(app, screen: "Sprache › Stimme Deutsch")
        automatic.tap()
        // The back button leads to the settings page, which names the choice.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Spracheingabe und Vorlesen"].fastWaitForExistence(timeout: Self.timeout), "The settings page did not come back")
        // The row "Stimme Deutsch" names the choice: its label (or value) carries "Automatisch".
        let chosenRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Stimme Deutsch")).firstMatch
        scrollTo(chosenRow)
        let shown = [chosenRow.label, chosenRow.value as? String ?? ""].joined(separator: " ")
        XCTAssertTrue(shown.contains("Automatisch"), "The settings page does not show Automatisch as the chosen voice: \(shown)")
    }
}
