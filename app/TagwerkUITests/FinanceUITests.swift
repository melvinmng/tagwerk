import XCTest

/// Shared steps of the finance UI tests (strand S2b). The tests are split over several classes (`FinanceUITests`: switch, settings,
/// entry; `FinanceLockUITests`: the lock; `FinanceAccountsUITests`: accounts and balances; `FinanceLargeTextUITests`: the audits at the
/// largest text size) so the shards of the UI test job can balance them (`ui-test-durations.txt`). Every audit is one test with a fresh
/// start and the fixed clock: a combined run would hit the time limit of the audit.
///
/// The demo data holds four invented accounts (`-TagwerkUITestFinance`, see `DemoData.seedFinance`): Girokonto 2.340,18 € and
/// Tagesgeld 8.500,00 € (liquid), Depot 14.210,00 € (not liquid) and Studienkredit −3.200,00 €; net worth 21.850,18 €. The tests check
/// identifiers and the beginning of texts; an amount is read with `BEGINSWITH` on its digits (a formatted amount has a no-break space
/// before the euro sign).
@MainActor
class FinanceUITestCase: UITestCase {
    /// The audits run with the fixed clock, like the other audit classes.
    var auditLaunchArguments: [String] { name.contains("Audit") ? AuditAllowlist.fixedClockArguments : [] }

    /// The accounts of the demo data. A test of the first run ("Enabling", "EncryptionPrompt") starts without data and with the module off;
    /// a test with "Off" in its name has the data and the module off.
    var financeArguments: [String] {
        if name.contains("Enabling") || name.contains("EncryptionPrompt") { return [] }
        return name.contains("Off") ? ["-TagwerkUITestFinance", "-TagwerkUITestFinanceOff"] : ["-TagwerkUITestFinance"]
    }

    /// A test of the settings page opens it at launch (no scrolling in the list).
    var screenArguments: [String] {
        name.contains("Settings") || name.contains("Enabling") || name.contains("EncryptionPrompt")
            ? ["-TagwerkUITestScreen", "settings.finance"] : []
    }

    override var extraLaunchArguments: [String] { financeArguments + screenArguments + auditLaunchArguments }

    /// The row "Finanzen" at the head of "Aufgaben".
    var entryRow: XCUIElement { app.buttons[AccessibilityID.Finance.entryRow].firstMatch }

    /// The switch "Finanzen verwenden" of the settings page.
    var enabledSwitch: XCUIElement { app.switches[AccessibilityID.Finance.settingsEnabled] }

    /// The element covers the whole row; a tap in its middle hits the label, which does not switch. The switch sits at the trailing edge.
    func flip(_ toggle: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(toggle.waitForExistence(timeout: Self.timeout), "The switch is missing", file: file, line: line)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    /// A text of the screen that begins with `prefix` (a footer or a line of a row has no identifier of its own).
    func text(beginningWith prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// Einstellungen › Finanzen, by the row of the list.
    func openFinanceSettings(file: StaticString = #filePath, line: UInt = #line) {
        tab("Einstellungen", file: file, line: line)
        openSettingsRow("Finanzen", fromTop: false, file: file, line: line)
        XCTAssertTrue(app.navigationBars["Finanzen"].waitForExistence(timeout: Self.timeout), "The settings page \"Finanzen\" did not open",
                      file: file, line: line)
    }

    /// Switches the module on through the sheet of the first run and answers the question about the encryption with `answer`.
    func enableThroughTheIntro(answer: String?, file: StaticString = #filePath, line: UInt = #line) {
        flip(enabledSwitch, file: file, line: line)
        let done = app.buttons[AccessibilityID.Finance.introDone]
        XCTAssertTrue(done.waitForExistence(timeout: Self.timeout), "The sheet of the first run did not show", file: file, line: line)
        done.tap()
        guard let answer else { return }
        let prompt = app.alerts["Sicherung verschlüsseln?"]
        XCTAssertTrue(prompt.waitForExistence(timeout: Self.timeout), "The question about the encryption did not show", file: file, line: line)
        prompt.buttons[answer].tap()
    }
}

final class FinanceUITests: FinanceUITestCase {
    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    // MARK: First run and settings

    func testModuleIsInvisibleWhenOff() {
        // The accounts exist, the module is off: no row at the head of "Aufgaben", and the global search finds no account.
        tab("Aufgaben")
        XCTAssertTrue(app.navigationBars["Aufgaben"].waitForExistence(timeout: Self.timeout), "\"Aufgaben\" did not open")
        XCTAssertFalse(entryRow.exists, "The row \"Finanzen\" shows although the module is off")
        openSearch(typing: "Girokonto")
        XCTAssertTrue(app.staticTexts["Keine Treffer für „Girokonto“."].waitForExistence(timeout: 20), "The search does not report an empty result")
        XCTAssertFalse(text(beginningWith: "Girokonto").exists, "The search finds an account of the switched off module")
    }

    func testEnablingShowsIntroThenAsksForEncryptionOnce() {
        XCTAssertTrue(enabledSwitch.waitForExistence(timeout: Self.timeout), "The settings page did not open")
        XCTAssertEqual(enabledSwitch.value as? String, "0", "The module does not start switched off")
        enableThroughTheIntro(answer: "Nicht jetzt")
        eventually("The switch stays off after \"Verstanden\"") { self.enabledSwitch.value as? String == "1" }
        // Off and on again: the sheet and the question do not come a second time.
        flip(enabledSwitch)
        eventually("The switch stays on after it was turned off") { self.enabledSwitch.value as? String == "0" }
        flip(enabledSwitch)
        eventually("The switch does not come back on") { self.enabledSwitch.value as? String == "1" }
        XCTAssertFalse(app.buttons[AccessibilityID.Finance.introDone].exists, "The sheet of the first run showed a second time")
        XCTAssertFalse(app.alerts["Sicherung verschlüsseln?"].waitForExistence(timeout: 2), "The question showed a second time")
    }

    func testEncryptionPromptOpensTheEncryptionPage() {
        enableThroughTheIntro(answer: "Verschlüsselung einrichten")
        XCTAssertTrue(app.navigationBars["Verschlüsselung"].waitForExistence(timeout: Self.timeout), "The page \"Verschlüsselung\" did not open")
    }

    func testIntroCancelLeavesTheModuleOffInEnablingFlow() {
        flip(enabledSwitch)
        let done = app.buttons[AccessibilityID.Finance.introDone]
        XCTAssertTrue(done.waitForExistence(timeout: Self.timeout), "The sheet of the first run did not show")
        app.buttons["Abbrechen"].firstMatch.tap()
        waitUntilGone(done)
        XCTAssertEqual(enabledSwitch.value as? String, "0", "Cancelling the sheet switched the module on")
    }

    func testFinanceSettingsAudit() throws {
        XCTAssertTrue(enabledSwitch.waitForExistence(timeout: Self.timeout), "The settings page did not open")
        try audit("Einstellungen › Finanzen")
    }
}
