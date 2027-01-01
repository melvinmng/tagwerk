import XCTest

/// The pages of the data backup (DS1, DS3, DS4): the status card, the explanation page, the password page with its warning and
/// the list of safety copies. Each page runs through the accessibility audit; findings must be fixed or sit on `AuditAllowlist`.
final class BackupUITests: UITestCase {
    static let cacheLabel = "Zwischenspeicher (GitHub, Jira, Vorschläge der Planung)"
    static let signInLabel = "Anmeldung bei ChatGPT, GitHub und Jira"

    override var extraLaunchArguments: [String] {
        let english = ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        let size = name.contains("AX5") ? ["-TagwerkUITestTextSize", "accessibility5"] : []
        return AuditAllowlist.fixedClockArguments + size + (name.contains("English") ? english : [])
    }

    func testEnglishFocusProfileCoverageAtAX5() throws {
        try checkFocusProfileCoverage(english: true)
    }

    func testGermanFocusProfileCoverageAtAX5() throws {
        try checkFocusProfileCoverage(english: false)
    }

    private func checkFocusProfileCoverage(english: Bool) throws {
        tab(english ? "Settings" : "Einstellungen")
        for title in [english ? "Data backup" : "Datensicherung", english ? "What is backed up?" : "Was wird gesichert?"] {
            let button = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            dragUntilClearOfBars(button, towardsTopWhileAbsent: false, what: title)
            button.tap()
            XCTAssertTrue(app.navigationBars[title].fastWaitForExistence(timeout: Self.timeout))
        }
        let password = english ? "Focus profiles are only backed up with a backup password."
            : "Fokusprofile sind nur mit Backup-Passwort gesichert."
        let device = english ? "Screen Time permission, app selections and the current focus session"
            : "Bildschirmzeit-Freigabe, App-Auswahl und laufender Fokus"
        for text in [password, device] {
            let row = app.staticTexts.matching(NSPredicate(format: "label == %@", text)).firstMatch
            dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: text)
            XCTAssertEqual(row.label, text)
            try AuditAllowlist.audit(app, screen: "Focus profile backup AX5", for: [.textClipped, .elementDetection])
        }
    }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    /// Only rows of the list: the tab bar has buttons with the same words.
    private func openSettingsRow(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        for _ in 0..<4 { app.swipeDown() }
        var steps = 0
        while !(row.exists && row.isHittable), steps < 20 {
            let list = app.collectionViews.firstMatch
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
            steps += 1
        }
        XCTAssertTrue(row.exists && row.isHittable, "Settings row \(title) is not reachable by scrolling", file: file, line: line)
        row.tap()
    }

    private func openRow(_ title: String, in page: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        var steps = 0
        while !(row.exists && row.isHittable), steps < 10 {
            app.swipeUp()
            steps += 1
        }
        XCTAssertTrue(row.exists && row.isHittable, "Row \(title) of \(page) is not reachable", file: file, line: line)
        row.tap()
    }

    func testBackupPagesAudit() throws {
        tab("Einstellungen")
        openSettingsRow("Datensicherung")
        XCTAssertTrue(app.navigationBars["Datensicherung"].fastWaitForExistence(timeout: Self.timeout), "The backup page did not open")
        // Without a backup folder the automatic backup is off: the card says so and the page names the actions.
        XCTAssertTrue(app.descendants(matching: .any)["backup.statusCard"].fastWaitForExistence(timeout: Self.timeout), "The status card is missing")
        XCTAssertTrue(app.buttons["Jetzt sichern"].exists)
        let restore = app.buttons["Wiederherstellen"].firstMatch
        XCTAssertTrue(restore.isHittable)
        XCTAssertGreaterThanOrEqual(restore.frame.height, Self.minimumTapTarget)
        let inclusion = app.switches["Tagebuch und Bible Study einschließen"].firstMatch
        XCTAssertTrue(inclusion.isHittable)
        XCTAssertLessThanOrEqual(inclusion.frame.maxY, app.tabBars.firstMatch.frame.minY)
        try audit("Einstellungen › Datensicherung")

        openRow("Was wird gesichert?", in: "Datensicherung")
        XCTAssertTrue(app.navigationBars["Was wird gesichert?"].fastWaitForExistence(timeout: Self.timeout))
        try audit("Einstellungen › Datensicherung › Was wird gesichert?")
        let decisions = app.descendants(matching: .any)["backup.decisions"].firstMatch
        dragUntilClearOfBars(decisions, towardsTopWhileAbsent: false, what: "Decision backup coverage")
        XCTAssertEqual(decisions.label, "Entscheidungen, Prüfungen und Moduleinstellung werden nur mit Backup-Passwort gesichert.")
        try auditRemoteBackupRows()
        app.navigationBars.buttons.firstMatch.tap()

        app.swipeDown()
        openRow("Mit Passwort verschlüsseln", in: "Datensicherung")
        XCTAssertTrue(app.navigationBars["Verschlüsselung"].fastWaitForExistence(timeout: Self.timeout))
        // The warning stands on the page before the switch can be turned on.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Ohne Passwort lässt sich eine verschlüsselte Sicherung nicht öffnen")).firstMatch
            .fastWaitForExistence(timeout: Self.timeout), "The warning is missing")
        try audit("Einstellungen › Datensicherung › Verschlüsselung")
        app.navigationBars.buttons.firstMatch.tap()

        openRow("Sicherheitskopien", in: "Datensicherung")
        XCTAssertTrue(app.navigationBars["Sicherheitskopien"].fastWaitForExistence(timeout: Self.timeout))
        try audit("Einstellungen › Datensicherung › Sicherheitskopien")
    }

    /// The initial position puts the cache row partly under the translucent tab bar. Measure both rows again
    /// on the list background, outside the exceptions for the initial position.
    private func auditRemoteBackupRows() throws {
        // Password-only sections can now put the two rows more than a viewport apart.
        for label in [Self.cacheLabel, Self.signInLabel] {
            let row = app.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch
            dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: label)
            waitUntilScreenIsStable()
            scrollPageClearOfBarEdges(keepingVisible: row)
            XCTAssertTrue(isClearOfBars(row), "The contrast audit must include the complete row: \(label)")
            try AuditAllowlist.audit(app, screen: "Einstellungen › Datensicherung › Was wird gesichert? (unten)", for: .contrast)
        }
    }
}
