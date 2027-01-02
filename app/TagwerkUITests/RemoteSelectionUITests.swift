import XCTest

final class RemoteSelectionUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        if name.contains("testGitHubFailedDeletion") {
            return ["-TagwerkUITestGitHubTasks", "-TagwerkUITestFailGitHubDeletion"]
        }
        let language = name.contains("English") ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB",
                                                  "-TagwerkUITestScreen", "settings.githubProjects"] : []
        return ["-TagwerkUITestJiraTasks", "-TagwerkUITestGitHubTasks"] + language
    }

    private func openSources() {
        tab("Einstellungen")
        let disclosure = app.buttons["Quellen und Zugriff"].firstMatch
        scrollClearOfTabBar(disclosure).tap()
        eventually("Source settings did not expand") { disclosure.value as? String == "Aufgeklappt" }
    }

    private func openSelection(_ name: String, mode: String) {
        let link = app.buttons[name + ".selection"].firstMatch
        scrollClearOfTabBar(link, maxSwipes: 14).tap()
        let segment = app.buttons[mode].firstMatch
        eventually("The stored selection mode is missing") { segment.exists && segment.isSelected }
    }

    private func checkInboxHint(_ name: String) {
        let hint = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(hint.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(hint.isHittable)
    }

    private func check(_ title: String, selected: Bool) {
        let row = app.buttons[title].firstMatch
        _ = scrollClearOfTabBar(row)
        eventually("Unexpected selection for " + title) { row.exists && row.isSelected == selected }
    }

    private func finish() {
        app.navigationBars.buttons["Fertig"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Einstellungen"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testGitHubFailedDeletionCanBeRetriedAfterLeavingSettings() {
        openSources()
        let signOut = app.buttons["github.signOut"].firstMatch
        scrollClearOfTabBar(signOut, maxSwipes: 14).tap()
        let warning = app.staticTexts["github.deletionWarning"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(warning.label.contains("Schlüsselbund"))
        XCTAssertFalse(signOut.exists)
        tab("Aufgaben")
        tab("Einstellungen")
        let retry = app.buttons["github.retryDeletion"].firstMatch
        scrollClearOfTabBar(retry, maxSwipes: 14).tap()
        XCTAssertTrue(retry.waitForNonExistence(timeout: Self.timeout))
        XCTAssertFalse(warning.exists)
        XCTAssertTrue(app.buttons["Mit GitHub anmelden"].firstMatch.waitForExistence(timeout: Self.timeout))
    }

    func testEnglishAutomaticAndManualSelection() throws {
        let automatic = app.buttons["Automatic"].firstMatch
        XCTAssertTrue(automatic.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(automatic.isSelected)
        checkInboxHint("GitHub inbox")
        selectSegment("Manual")
        check("Beispiel-Projekt", selected: false)
        XCTAssertTrue(app.navigationBars.buttons["Done"].firstMatch.exists)
        try Self.exportLayout(app, screen: "GitHub · Manual selection")
    }

    func testJiraBackSwipeAndDonePreserveIndependentScopes() throws {
        openSources()
        openSelection("jira", mode: "Automatisch")
        checkInboxHint("Jira-Posteingang")
        try Self.exportLayout(app, screen: "Jira · Automatische Auswahl")
        selectSegment("Manuell")
        check("APP · Entwicklung", selected: false)
        app.buttons["APP · Entwicklung"].firstMatch.tap()
        app.navigationBars["Jira"].buttons.element(boundBy: 0).tap()
        openSelection("jira", mode: "Manuell")
        check("APP · Entwicklung", selected: true)
        app.buttons["Sprint"].firstMatch.tap()
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.45))
        edge.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.45)))
        XCTAssertTrue(app.navigationBars["Einstellungen"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        openSelection("jira", mode: "Manuell")
        check("Sprint", selected: true)
        check("Wichtig", selected: false)
        app.buttons["Wichtig"].firstMatch.tap()
        finish()
        openSelection("jira", mode: "Manuell")
        for title in ["APP · Entwicklung", "Sprint", "Wichtig"] { check(title, selected: true) }
        try Self.exportLayout(app, screen: "Jira · Manuelle Auswahl")
        selectSegment("Automatisch")
        finish()
        openSelection("jira", mode: "Automatisch")
        selectSegment("Manuell")
        for title in ["APP · Entwicklung", "Sprint", "Wichtig"] { check(title, selected: true) }
    }

    func testGitHubEmptySelectionAndAutomaticRecoveryLeaveJiraAlone() throws {
        openSources()
        openSelection("github", mode: "Automatisch")
        checkInboxHint("GitHub-Posteingang")
        try Self.exportLayout(app, screen: "GitHub · Automatische Auswahl")
        selectSegment("Manuell")
        check("Beispiel-Projekt", selected: false)
        finish()
        tab("Aufgaben")
        selectSegment("Remote")
        let github = app.buttons[AccessibilityID.Tasks.row("Sprachmodell wechseln")].firstMatch
        let jira = app.buttons[AccessibilityID.Tasks.row("Beispielvorgang")].firstMatch
        XCTAssertTrue(jira.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(github.exists)
        tab("Einstellungen")
        openSelection("github", mode: "Manuell")
        check("Beispiel-Projekt", selected: false)
        app.buttons["Beispiel-Projekt"].firstMatch.tap()
        selectSegment("Automatisch")
        finish()
        tab("Aufgaben")
        dragUntilClearOfBars(github, towardsTopWhileAbsent: false, what: "Restored GitHub issue")
        XCTAssertTrue(github.exists)
        dragUntilClearOfBars(jira, towardsTopWhileAbsent: true, what: "Unchanged Jira issue")
        XCTAssertTrue(jira.exists)
        tab("Einstellungen")
        openSelection("github", mode: "Automatisch")
        selectSegment("Manuell")
        check("Beispiel-Projekt", selected: true)
    }
}
