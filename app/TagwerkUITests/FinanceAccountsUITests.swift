import XCTest

/// The overview of the finance area: net worth, accounts and the sheet that creates an account (strand S2b). The demo data hold four
/// accounts (see `FinanceUITestCase`); a test whose name contains "Enabling" starts without data and switches the module on first.
final class FinanceAccountsUITests: FinanceUITestCase {
    /// An amount text begins with its digits; the whole label is compared by prefix (a formatted amount has a no-break space).
    private func netWorthLabel() -> String {
        let head = app.staticTexts[AccessibilityID.Finance.netWorth]
        XCTAssertTrue(head.waitForExistence(timeout: Self.timeout), "The net worth does not show")
        return head.label
    }

    private func openAccountSheet() {
        let add = app.buttons[AccessibilityID.Finance.addAccount]
        XCTAssertTrue(add.waitForExistence(timeout: Self.timeout), "The button \"Konto hinzufügen\" is missing")
        add.tap()
        XCTAssertTrue(app.textFields[AccessibilityID.Finance.accountName].waitForExistence(timeout: Self.timeout), "The sheet of the account did not open")
    }

    private func enter(_ text: String, into field: XCUIElement) {
        field.tap()
        field.typeText(text)
    }

    func testOverviewShowsNetWorthAndAccounts() {
        openFinance()
        XCTAssertTrue(netWorthLabel().hasPrefix("21.850"), "The net worth is not 21.850,18 €: \(netWorthLabel())")
        XCTAssertTrue(text(beginningWith: "Stände vom").waitForExistence(timeout: Self.timeout), "The day of the balances is missing")
        for name in ["Girokonto", "Tagesgeld", "Depot", "Studienkredit"] {
            XCTAssertTrue(element(AccessibilityID.Finance.accountRow(name)).waitForExistence(timeout: Self.timeout), "The account \(name) is missing")
        }
        let girokonto = element(AccessibilityID.Finance.accountRow("Girokonto")).label
        XCTAssertTrue(girokonto.hasPrefix("Girokonto, 2.340,18"), "The row of the Girokonto does not read the amount: \(girokonto)")
        let depot = element(AccessibilityID.Finance.accountRow("Depot")).label
        XCTAssertTrue(depot.hasPrefix("Depot, 14.210,00"), "The row of the Depot does not read the amount: \(depot)")
        // A debt is spoken with its words, not only with a sign.
        let debt = element(AccessibilityID.Finance.accountRow("Studienkredit")).label
        XCTAssertTrue(debt.hasPrefix("Studienkredit, Schulden, minus 3.200,00"), "The debt is not spoken as one: \(debt)")
        // Fresh balances: no notice.
        XCTAssertFalse(element(AccessibilityID.Finance.staleHint).exists, "The notice about old balances shows for fresh balances")
    }

    func testAddAccountWithFirstBalance() {
        openFinance()
        openAccountSheet()
        enter("Bausparer", into: app.textFields[AccessibilityID.Finance.accountName])
        enter("1234,56", into: app.textFields[AccessibilityID.Finance.accountFirstBalance])
        app.buttons[AccessibilityID.Finance.accountSave].tap()
        XCTAssertTrue(element(AccessibilityID.Finance.accountRow("Bausparer")).waitForExistence(timeout: Self.timeout), "The new account is missing")
        eventually("The net worth does not include the new balance: \(netWorthLabel())") { self.netWorthLabel().hasPrefix("23.084") }
        XCTAssertTrue(element(AccessibilityID.Finance.accountRow("Bausparer")).label.hasPrefix("Bausparer, 1.234,56"), "The row does not read the first balance")
    }

    func testInvalidAmountIsRejectedWithText() {
        openFinance()
        openAccountSheet()
        enter("Bausparer", into: app.textFields[AccessibilityID.Finance.accountName])
        enter("12,345", into: app.textFields[AccessibilityID.Finance.accountFirstBalance])
        XCTAssertTrue(app.staticTexts["Kein gültiger Betrag"].waitForExistence(timeout: Self.timeout), "The reason is not named in text")
        XCTAssertFalse(app.buttons[AccessibilityID.Finance.accountSave].isEnabled, "\"Sichern\" is possible with an unreadable amount")
        // A readable amount ends the notice and allows to save.
        // The field still has the focus: the last digit goes, "12,34" is an amount.
        app.textFields[AccessibilityID.Finance.accountFirstBalance].typeText(XCUIKeyboardKey.delete.rawValue)
        eventually("The notice stays after the amount became readable") { !self.app.staticTexts["Kein gültiger Betrag"].exists }
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.accountSave].isEnabled, "\"Sichern\" stays blocked for a readable amount")
    }

    func testEmptyStateWithoutAccounts_afterEnabling() {
        enableThroughTheIntro(answer: "Nicht jetzt")
        openFinance()
        XCTAssertTrue(element(AccessibilityID.Finance.emptyState).waitForExistence(timeout: Self.timeout), "The empty state did not show")
        XCTAssertFalse(app.staticTexts[AccessibilityID.Finance.netWorth].exists, "The net worth shows without a balance")
        app.buttons[AccessibilityID.Finance.emptyAddAccount].tap()
        XCTAssertTrue(app.textFields[AccessibilityID.Finance.accountName].waitForExistence(timeout: Self.timeout), "The button did not open the sheet")
    }

    func testOverviewAudit() throws {
        openFinance()
        XCTAssertTrue(app.staticTexts[AccessibilityID.Finance.netWorth].waitForExistence(timeout: Self.timeout), "The overview did not load")
        try audit("Finanzen › Übersicht")
    }

    func testAccountSheetAudit() throws {
        openFinance()
        openAccountSheet()
        try audit("Finanzen › Konto-Blatt")
    }
}
