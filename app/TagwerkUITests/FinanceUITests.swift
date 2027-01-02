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
    /// the visibility test has the data and the module off.
    var financeArguments: [String] {
        if name.contains("Enabling") || name.contains("EncryptionPrompt") { return [] }
        if name.contains("testModuleIsInvisibleWhenOff") { return ["-TagwerkUITestFinance", "-TagwerkUITestFinanceOff"] }
        // Every balance is 40 days old.
        return name.contains("Stale") ? ["-TagwerkUITestFinance", "-TagwerkUITestFinanceStale"] : ["-TagwerkUITestFinance"]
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
        XCTAssertTrue(toggle.fastWaitForExistence(timeout: Self.timeout), "The switch is missing", file: file, line: line)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    /// A text of the screen that begins with `prefix` (a footer or a line of a row has no identifier of its own).
    func text(beginningWith prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// One audit of the screen as it stands (all checks); every audit is a test of its own with a fresh start.
    func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    /// An element by its identifier, whatever its type (a row without a button trait is no `button`).
    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Aufgaben › the row "Finanzen" › the overview.
    func openFinance(file: StaticString = #filePath, line: UInt = #line) {
        tab("Plugins", file: file, line: line)
        // The row is the last of the head of the list: with a large text it lies below the fold, where the list has not built it yet.
        scrollTo(entryRow, maxSwipes: 16, file: file, line: line)
        entryRow.tap()
        XCTAssertTrue(app.navigationBars["Finanzen"].fastWaitForExistence(timeout: Self.timeout), "The page \"Finanzen\" did not open",
                      file: file, line: line)
    }

    /// Einstellungen › Finanzen, by the row of the list.
    func openFinanceSettings(file: StaticString = #filePath, line: UInt = #line) {
        tab("Einstellungen", file: file, line: line)
        openSettingsRow("Finanzen", fromTop: false, file: file, line: line)
        XCTAssertTrue(app.navigationBars["Finanzen"].fastWaitForExistence(timeout: Self.timeout), "The settings page \"Finanzen\" did not open",
                      file: file, line: line)
    }

    /// Switches the module on through the sheet of the first run and answers the question about the encryption with `answer`.
    func enableThroughTheIntro(answer: String?, file: StaticString = #filePath, line: UInt = #line) {
        tapSettingsSwitch(enabledSwitch, file: file, line: line)
        let done = app.buttons[AccessibilityID.Finance.introDone]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout), "The sheet of the first run did not show", file: file, line: line)
        done.tap()
        guard let answer else { return }
        let prompt = app.alerts["Sicherung verschlüsseln?"]
        XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout), "The question about the encryption did not show", file: file, line: line)
        // An alert holds each button twice in the accessibility tree (the visible one and its copy for the dismissal).
        prompt.buttons[answer].firstMatch.tap()
    }
}

final class FinanceUITests: FinanceUITestCase {
    func testEntryRowOpensTheOverview() {
        tab("Plugins")
        scrollTo(entryRow, maxSwipes: 16)
        let subtitle = entryRow.value as? String ?? ""
        XCTAssertTrue(subtitle.hasPrefix("Stände vom"), "The row does not name the day of the balances: \(subtitle)")
        XCTAssertFalse(subtitle.contains("€"), "The row shows an amount: \(subtitle)")
        entryRow.tap()
        XCTAssertTrue(app.navigationBars["Finanzen"].fastWaitForExistence(timeout: Self.timeout), "The overview did not open")
    }

    // MARK: First run and settings

    func testModuleIsInvisibleWhenOff() {
        // The accounts exist, the module is off: no row at the head of "Aufgaben", and the global search finds no account.
        tab("Plugins")
        XCTAssertTrue(app.navigationBars["Plugins"].fastWaitForExistence(timeout: Self.timeout), "\"Aufgaben\" did not open")
        XCTAssertFalse(entryRow.exists, "The row \"Finanzen\" shows although the module is off")
        openSearch(typing: "Girokonto")
        XCTAssertTrue(app.staticTexts["Keine Treffer für „Girokonto“."].fastWaitForExistence(timeout: 20), "The search does not report an empty result")
        XCTAssertFalse(text(beginningWith: "Girokonto").exists, "The search finds an account of the switched off module")
    }

    func testEnablingShowsIntroThenAsksForEncryptionOnce() {
        XCTAssertTrue(enabledSwitch.fastWaitForExistence(timeout: Self.timeout), "The settings page did not open")
        XCTAssertEqual(enabledSwitch.value as? String, "0", "The module does not start switched off")
        enableThroughTheIntro(answer: "Nicht jetzt")
        eventually("The switch stays off after \"Verstanden\"") { self.enabledSwitch.value as? String == "1" }
        // Off and on again: the sheet and the question do not come a second time.
        tapSettingsSwitch(enabledSwitch)
        eventually("The switch stays on after it was turned off") { self.enabledSwitch.value as? String == "0" }
        tapSettingsSwitch(enabledSwitch)
        eventually("The switch does not come back on") { self.enabledSwitch.value as? String == "1" }
        XCTAssertFalse(app.buttons[AccessibilityID.Finance.introDone].exists, "The sheet of the first run showed a second time")
        XCTAssertFalse(app.alerts["Sicherung verschlüsseln?"].waitForExistence(timeout: 2), "The question showed a second time")
    }

    func testEncryptionPromptOpensTheEncryptionPage() {
        enableThroughTheIntro(answer: "Verschlüsselung einrichten")
        XCTAssertTrue(app.navigationBars["Verschlüsselung"].fastWaitForExistence(timeout: Self.timeout), "The page \"Verschlüsselung\" did not open")
    }

    func testIntroCancelLeavesTheModuleOffInEnablingFlow() {
        tapSettingsSwitch(enabledSwitch)
        let done = app.buttons[AccessibilityID.Finance.introDone]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout), "The sheet of the first run did not show")
        app.buttons["Abbrechen"].firstMatch.tap()
        waitUntilGone(done)
        XCTAssertEqual(enabledSwitch.value as? String, "0", "Cancelling the sheet switched the module on")
    }

    func testFinanceSettingsAudit() throws {
        XCTAssertTrue(enabledSwitch.fastWaitForExistence(timeout: Self.timeout), "The settings page did not open")
        try audit("Einstellungen › Finanzen")
    }
}

/// The lock of the area. The device check is replaced by fixed answers (`-TagwerkUITestLockAuthentication`), because the simulator has
/// no Face ID prompt the tests could answer: "fail" for a test that looks at the lock screen, "succeed,fail" for a test in which the
/// first check belongs to the notes, "succeed" otherwise. The area asks once when its first page appears; later it asks only on
/// "Entsperren".
@MainActor
class FinanceLockUITestCase: FinanceUITestCase {
    /// The answers of the device check in turn; the last one repeats (see `UITestMode.lockAuthentication`).
    var authenticationAnswers: String {
        if name.contains("NoAmounts") { return "fail" }
        if name.contains("Notes") { return "succeed,fail" }
        return "succeed"
    }

    override var extraLaunchArguments: [String] { super.extraLaunchArguments + ["-TagwerkUITestLockAuthentication", authenticationAnswers] }

    /// The button "Entsperren" of the lock screen.
    var unlockButton: XCUIElement { app.buttons[AccessibilityID.Finance.unlock] }

    /// Whether a text of the screen begins with one of the figures of the demo data.
    func showsAnyAmount() -> Bool {
        ["21.850", "2.340", "8.500", "14.210", "3.200"].contains { text(beginningWith: $0).exists || text(beginningWith: "−" + $0).exists }
    }
}

final class FinanceLockUITests: FinanceLockUITestCase {
    func testLockedAreaShowsNoAmounts() {
        tab("Plugins")
        scrollTo(entryRow, maxSwipes: 16)
        XCTAssertEqual(entryRow.value as? String, "Gesperrt", "The row does not say that the area is locked")
        entryRow.tap()
        // The check fails: the lock screen stays, and no figure of the demo data is anywhere on the screen.
        XCTAssertTrue(unlockButton.fastWaitForExistence(timeout: Self.timeout), "The lock screen did not show")
        XCTAssertFalse(showsAnyAmount(), "An amount shows although the area is locked")
        XCTAssertFalse(app.buttons[AccessibilityID.Finance.lockButton].exists, "The lock button of the overview shows on the lock screen")
    }

    func testUnlockOpensTheOverview() {
        openFinance()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.lockButton].fastWaitForExistence(timeout: Self.timeout), "The overview did not open after the check")
        XCTAssertFalse(unlockButton.exists, "The lock screen is still there")
    }

    func testBackgroundLocksWithUnsavedBalance() {
        openFinance()
        tapButton(AccessibilityID.Finance.balances)
        let field = app.textFields[AccessibilityID.Finance.balancesField("Girokonto")]
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("123")
        XCTAssertEqual(field.value as? String, "123")

        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(unlockButton.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(field.exists)
        XCTAssertFalse(app.alerts["Ungesicherte Änderungen verwerfen?"].exists)
    }

    func testBackgroundLocksAgain() {
        openFinance()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.lockButton].fastWaitForExistence(timeout: Self.timeout), "The overview did not open")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(unlockButton.fastWaitForExistence(timeout: Self.timeout), "The area was not locked again after the app left the foreground")
        XCTAssertFalse(app.buttons[AccessibilityID.Finance.lockButton].exists, "The overview is still there")
        // The button asks again and opens the area.
        unlockButton.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.lockButton].fastWaitForExistence(timeout: Self.timeout), "The button \"Entsperren\" did not open the area")
    }

    func testBackgroundHidesBalancePreview() {
        openFinance()
        let open = app.buttons[AccessibilityID.Finance.balances]
        XCTAssertTrue(open.fastWaitForExistence(timeout: Self.timeout))
        open.tap()
        let total = app.staticTexts[AccessibilityID.Finance.balancesTotal]
        XCTAssertTrue(total.fastWaitForExistence(timeout: Self.timeout))

        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(unlockButton.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(total.exists, "The balance preview is still visible while locked")
    }

    func testNotesUnlockDoesNotOpenFinance() {
        // The first check belongs to the notes: locking a note with the explanation asks once and leaves the session of the notes open.
        openNotes()
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Notizen, ")).firstMatch
        XCTAssertTrue(folder.fastWaitForExistence(timeout: Self.timeout), "The folder \"Notizen\" is missing")
        folder.tap()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Geschenkidee für Lea")).firstMatch
        XCTAssertTrue(card.fastWaitForExistence(timeout: Self.timeout), "The demo note is missing")
        card.press(forDuration: 1.0)
        let lockEntry = app.buttons["Sperren"].firstMatch
        XCTAssertTrue(lockEntry.fastWaitForExistence(timeout: Self.timeout), "The menu of the card has no entry \"Sperren\"")
        lockEntry.tap()
        let confirm = app.buttons["lock.intro.confirm"]
        XCTAssertTrue(confirm.fastWaitForExistence(timeout: Self.timeout), "The explanation of the note lock did not show")
        confirm.tap()
        XCTAssertTrue(confirm.fastWaitForNonExistence(timeout: Self.timeout), "The explanation did not close")
        // The notes are open now; the finance area still asks, and the second check fails.
        var steps = 0
        while !app.navigationBars["Plugins"].exists, steps < 4 {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            steps += 1
        }
        XCTAssertTrue(app.navigationBars["Plugins"].fastWaitForExistence(timeout: Self.timeout), "Did not get back to \"Aufgaben\"")
        scrollTo(entryRow, maxSwipes: 16)
        entryRow.tap()
        XCTAssertTrue(unlockButton.fastWaitForExistence(timeout: Self.timeout), "The unlocked notes opened the finance area")
        XCTAssertFalse(showsAnyAmount(), "An amount shows although only the notes are unlocked")
    }
}

/// The settings page and the lock: the forecast values are amounts on a page outside the area, so they show only while it is open.
final class FinanceSettingsLockUITests: FinanceLockUITestCase {
    func testSettingsForecastNoAmountsOutsideTheLock() {
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.settingsUnlockValues].fastWaitForExistence(timeout: Self.timeout),
                      "The button that asks for the check did not show")
        XCTAssertFalse(app.textFields[AccessibilityID.Finance.settingsVariableSpending].exists, "The estimate shows although the area is locked")
        XCTAssertFalse(app.textFields[AccessibilityID.Finance.settingsBuffer].exists, "The buffer shows although the area is locked")
        XCTAssertFalse(showsAnyAmount() || text(beginningWith: "650").exists || text(beginningWith: "8500").exists,
                       "An amount shows on the settings page although the area is locked")
    }

    func testSettingsForecastShowsValuesAfterUnlock() {
        let unlock = app.buttons[AccessibilityID.Finance.settingsUnlockValues]
        XCTAssertTrue(unlock.fastWaitForExistence(timeout: Self.timeout), "The button that asks for the check did not show")
        unlock.tap()
        let spending = app.textFields[AccessibilityID.Finance.settingsVariableSpending]
        XCTAssertTrue(spending.fastWaitForExistence(timeout: Self.timeout), "The values did not show after the check")
        XCTAssertEqual(spending.value as? String, "650,00", "The estimate is not the one of the demo data")
        XCTAssertEqual(app.textFields[AccessibilityID.Finance.settingsBuffer].value as? String, "8500,00", "The buffer is not the one of the demo data")
    }
}

extension FinanceLockUITests {
    func testLockButtonLocksAtOnce_evenOnADeepPage() {
        openFinance()
        let row = element(AccessibilityID.Finance.accountRow("Girokonto"))
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "The account is missing")
        row.tap()
        XCTAssertTrue(app.navigationBars["Girokonto"].fastWaitForExistence(timeout: Self.timeout), "The history did not open")
        let lockButton = app.buttons[AccessibilityID.Finance.lockButton]
        XCTAssertTrue(lockButton.fastWaitForExistence(timeout: Self.timeout), "The history has no lock button")
        lockButton.tap()
        XCTAssertTrue(unlockButton.fastWaitForExistence(timeout: Self.timeout), "The lock button did not lock the area")
        XCTAssertFalse(showsAnyAmount(), "An amount shows although the area is locked")
        XCTAssertFalse(text(beginningWith: "2.340").exists, "The balance of the account shows although the area is locked")
    }
}

/// The screens of the finance area in the largest text size (AX5) and dark mode: clipped text and contrast (the Dynamic Type check is
/// left to the default-size audits). Nightly only, like the other AX5 variants. One test per screen with a fresh start.
final class FinanceLargeTextUITests: FinanceUITestCase {
    override var extraLaunchArguments: [String] {
        // The lock page needs a device check that fails, so the area stays locked.
        super.extraLaunchArguments + ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"]
            + (name.contains("LockPage") ? ["-TagwerkUITestLockAuthentication", "fail"] : [])
    }

    private func largeAudit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: "AX5/dark " + screen, for: [.textClipped, .contrast])
    }

    func testSettingsAuditLargestTextAndDark() throws {
        XCTAssertTrue(enabledSwitch.fastWaitForExistence(timeout: Self.timeout), "The settings page did not open")
        try largeAudit("Einstellungen › Finanzen")
    }

    func testLockPageAuditLargestTextAndDark() throws {
        tab("Plugins")
        scrollTo(entryRow, maxSwipes: 16)
        entryRow.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.unlock].fastWaitForExistence(timeout: Self.timeout), "The lock page did not show")
        try largeAudit("Finanzen › Sperrseite")
    }

    func testOverviewAuditLargestTextAndDark() throws {
        openFinance()
        scrollTo(element(AccessibilityID.Finance.netWorth), maxSwipes: 16)
        waitUntilScreenIsStable()
        try largeAudit("Finanzen › Übersicht")
    }

    func testAccountSheetAuditLargestTextAndDark() throws {
        openFinance()
        let add = app.buttons[AccessibilityID.Finance.addAccount]
        scrollTo(add, maxSwipes: 16)
        add.tap()
        XCTAssertTrue(app.textFields[AccessibilityID.Finance.accountName].fastWaitForExistence(timeout: Self.timeout), "The sheet did not open")
        try largeAudit("Finanzen › Konto-Blatt")
        let name = app.textFields[AccessibilityID.Finance.accountName]
        name.tap()
        name.typeText("Reserve")
        tapButton(AccessibilityID.Finance.accountCancel)
        let prompt = app.alerts["Ungesicherte Änderungen verwerfen?"]
        XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout))
        prompt.buttons["Verwerfen"].firstMatch.tap()
        waitUntilGone(name)
        XCTAssertFalse(element(AccessibilityID.Finance.accountRow("Reserve")).exists)
    }

    func testBalanceEntryConfirmsCancellationAtLargestTextSize() {
        openFinance()
        let open = app.buttons[AccessibilityID.Finance.balances]
        scrollTo(open, maxSwipes: 16)
        open.tap()
        let field = app.textFields[AccessibilityID.Finance.balancesField("Girokonto")]
        let save = app.buttons[AccessibilityID.Finance.balancesSave]
        scrollClearOfTabBar(field, above: save).tap()
        field.typeText("0")
        tapButton(AccessibilityID.Finance.balancesCancel)
        let prompt = app.alerts["Ungesicherte Änderungen verwerfen?"]
        XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout))
        prompt.buttons["Verwerfen"].firstMatch.tap()
        waitUntilGone(save)
    }

    func testBalancesSheetAuditLargestTextAndDark() throws {
        openFinance()
        let open = app.buttons[AccessibilityID.Finance.balances]
        scrollTo(open, maxSwipes: 16)
        open.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.balancesSave].fastWaitForExistence(timeout: Self.timeout), "The sheet did not open")
        try largeAudit("Finanzen › Stände eintragen")
    }

    func testHistoryAuditLargestTextAndDark() throws {
        openFinance()
        let row = element(AccessibilityID.Finance.accountRow("Girokonto"))
        scrollTo(row, maxSwipes: 16)
        row.tap()
        XCTAssertTrue(app.navigationBars["Girokonto"].fastWaitForExistence(timeout: Self.timeout), "The history did not open")
        try largeAudit("Finanzen › Verlauf")
    }
}
