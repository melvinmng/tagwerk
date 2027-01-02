import XCTest

/// The overview of the finance area: net worth, accounts and the sheet that creates an account (strand S2b). The demo data hold four
/// accounts (see `FinanceUITestCase`); a test whose name contains "Enabling" starts without data and switches the module on first.
final class FinanceAccountsUITests: FinanceUITestCase {
    override var extraLaunchArguments: [String] {
        if name.contains("LinkedGoals") { return super.extraLaunchArguments + ["-TagwerkUITestFinanceLinkedGoals"] }
        // Enabling finance can turn on the lock when the simulator has a passcode.
        return super.extraLaunchArguments + (name.contains("afterEnabling") ? ["-TagwerkUITestLockAuthentication", "succeed"] : [])
    }

    /// An amount text begins with its digits; the whole label is compared by prefix (a formatted amount has a no-break space).
    private func netWorthLabel() -> String {
        let head = app.staticTexts[AccessibilityID.Finance.netWorth]
        XCTAssertTrue(head.fastWaitForExistence(timeout: Self.timeout), "The net worth does not show")
        return head.label
    }

    /// Accounts are lazy rows below the month forecast, whose height depends on upcoming income.
    private func visibleAccount(_ name: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = element(AccessibilityID.Finance.accountRow(name))
        dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: name, file: file, line: line)
        return row
    }

    private func openAccountSheet() {
        let add = app.buttons[AccessibilityID.Finance.addAccount]
        scrollTo(add, maxSwipes: 16)
        add.tap()
        XCTAssertTrue(app.textFields[AccessibilityID.Finance.accountName].fastWaitForExistence(timeout: Self.timeout), "The sheet of the account did not open")
    }

    private func enter(_ text: String, into field: XCUIElement) {
        field.tap()
        field.typeText(text)
    }

    func testOverviewShowsNetWorthAndAccounts() {
        openFinance()
        XCTAssertTrue(netWorthLabel().hasPrefix("21.850"), "The net worth is not 21.850,18 €: \(netWorthLabel())")
        XCTAssertTrue(text(beginningWith: "Stände vom").fastWaitForExistence(timeout: Self.timeout), "The day of the balances is missing")
        XCTAssertFalse(element(AccessibilityID.Finance.staleHint).exists, "The notice about old balances shows for fresh balances")
        let girokonto = visibleAccount("Girokonto").label
        XCTAssertTrue(girokonto.hasPrefix("Girokonto, 2.340,18"), "The row of the Girokonto does not read the amount: \(girokonto)")
        _ = visibleAccount("Tagesgeld")
        let depot = visibleAccount("Depot").label
        XCTAssertTrue(depot.hasPrefix("Depot, 14.210,00"), "The row of the Depot does not read the amount: \(depot)")
        // A debt is spoken with its words, not only with a sign.
        let debt = visibleAccount("Studienkredit").label
        XCTAssertTrue(debt.hasPrefix("Studienkredit, Schulden, minus 3.200,00"), "The debt is not spoken as one: \(debt)")
    }

    func testNewAccountProtectsIncompleteInputUntilCleared() {
        openFinance()
        openAccountSheet()
        let field = app.textFields[AccessibilityID.Finance.accountFirstBalance]
        enter("12,345", into: field)
        XCTAssertFalse(app.buttons[AccessibilityID.Finance.accountSave].isEnabled)
        app.navigationBars["Neues Konto"].swipeDown()
        XCTAssertEqual(field.value as? String, "12,345")
        tapButton(AccessibilityID.Finance.accountCancel)
        let prompt = app.alerts["Ungesicherte Änderungen verwerfen?"]
        XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout))
        prompt.buttons["Weiter bearbeiten"].firstMatch.tap()
        waitUntilGone(prompt)
        XCTAssertEqual(field.value as? String, "12,345")
        replaceText(of: field, with: "0")
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        tapButton(AccessibilityID.Finance.accountCancel)
        waitUntilGone(field)
        XCTAssertFalse(prompt.exists)
    }

    func testExistingAccountCancelsWithoutChanges() {
        openFinance()
        visibleAccount("Depot").tap()
        XCTAssertTrue(app.navigationBars["Depot"].fastWaitForExistence(timeout: Self.timeout))
        app.buttons["Mehr"].tap()
        app.buttons[AccessibilityID.Finance.historyEdit].tap()
        let field = app.textFields[AccessibilityID.Finance.accountName]
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(field.value as? String, "Depot")
        tapButton(AccessibilityID.Finance.accountCancel)
        waitUntilGone(field)
        XCTAssertFalse(app.alerts["Ungesicherte Änderungen verwerfen?"].exists)
    }

    func testDuplicateAccountNameAllowsCreation() {
        openFinance()
        openAccountSheet()
        let field = app.textFields[AccessibilityID.Finance.accountName]
        let hint = app.staticTexts[AccessibilityID.Finance.accountNameHint]
        XCTAssertFalse(hint.exists)
        enter("DEPOT", into: field)
        XCTAssertTrue(hint.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(hint.label, "Ein aktives Konto hat bereits diesen Namen. Du kannst trotzdem speichern.")
        let save = app.buttons[AccessibilityID.Finance.accountSave]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        waitUntilGone(field)
    }

    func testRenamingAccountShowsArchivedNameHint() {
        openFinance()
        visibleAccount("Depot").tap()
        XCTAssertTrue(app.navigationBars["Depot"].fastWaitForExistence(timeout: Self.timeout))
        app.buttons["Mehr"].tap()
        app.buttons[AccessibilityID.Finance.historyArchive].tap()
        XCTAssertTrue(app.staticTexts[AccessibilityID.Finance.netWorth].fastWaitForExistence(timeout: Self.timeout))
        visibleAccount("Tagesgeld").tap()
        XCTAssertTrue(app.navigationBars["Tagesgeld"].fastWaitForExistence(timeout: Self.timeout))
        app.buttons["Mehr"].tap()
        app.buttons[AccessibilityID.Finance.historyEdit].tap()
        let field = app.textFields[AccessibilityID.Finance.accountName]
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        let hint = app.staticTexts[AccessibilityID.Finance.accountNameHint]
        XCTAssertFalse(hint.exists)
        replaceText(of: field, with: "Depot")
        XCTAssertTrue(hint.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(hint.label, "Ein archiviertes Konto hat bereits diesen Namen. Du kannst trotzdem speichern.")
        app.buttons[AccessibilityID.Finance.accountSave].tap()
        waitUntilGone(field)
        XCTAssertTrue(app.navigationBars["Depot"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testAddAccountWithFirstBalance() throws {
        openFinance()
        let add = app.navigationBars.buttons["financeOverview.addAccount.toolbar"].firstMatch
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(add.isHittable)
        add.tap()
        XCTAssertTrue(app.textFields[AccessibilityID.Finance.accountName].fastWaitForExistence(timeout: Self.timeout))
        enter("Bausparer", into: app.textFields[AccessibilityID.Finance.accountName])
        enter("1234,56", into: app.textFields[AccessibilityID.Finance.accountFirstBalance])
        app.buttons[AccessibilityID.Finance.accountSave].tap()
        waitUntilGone(app.textFields[AccessibilityID.Finance.accountName])
        // The forecast sits above the accounts. Check the total before the list scrolls it out of view.
        eventually("The net worth does not include the new balance") { self.netWorthLabel().hasPrefix("23.084") }
        let row = element(AccessibilityID.Finance.accountRow("Bausparer"))
        scrollTo(row, maxSwipes: 16)
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "Finanzen › Konto hinzugefügt")
        XCTAssertTrue(row.label.hasPrefix("Bausparer, 1.234,56"), "The row does not read the first balance: \(row.label)")
    }

    func testLongAccountNameAndFullSwipeOnItsOnlyBalance() throws {
        openFinance()
        let add = app.navigationBars.buttons["financeOverview.addAccount.toolbar"].firstMatch
        guard add.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing add account action") }
        add.tap()
        let name = "Gemeinsame Reisekasse und Reserven im Praxissemester"
        let field = app.textFields[AccessibilityID.Finance.accountName].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        enter(name, into: field)
        enter("1200", into: app.textFields[AccessibilityID.Finance.accountFirstBalance])
        app.buttons[AccessibilityID.Finance.accountSave].tap()
        waitUntilGone(field)
        let account = element(AccessibilityID.Finance.accountRow(name))
        _ = scrollClearOfTabBar(account, maxSwipes: 18)
        account.tap()
        let heading = element("financeHistory.name")
        guard heading.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing full account heading") }
        XCTAssertEqual(heading.label, name)
        XCTAssertGreaterThan(heading.frame.height, 30)
        let balances = historyRows()
        eventually("Missing or repeated balance") { balances.count == 1 }
        try AuditAllowlist.audit(app, screen: "Finanzen › Langer Kontoname", for: [.textClipped])
        fullSwipeLeft(balances.firstMatch)
        let undo = app.buttons["Rückgängig"].firstMatch
        eventually("A full swipe must remove only the balance and offer undo") {
            balances.count == 0 && heading.exists && undo.exists && undo.isHittable
        }
        try Self.exportLayout(app, screen: "Finanzen › Letzter Stand gelöscht")
        undo.tap()
        eventually("The last balance should be restored") { balances.count == 1 && balances.firstMatch.label.contains("1.200") }
    }

    func testInvalidAmountIsRejectedWithText() {
        openFinance()
        let add = app.navigationBars.buttons["financeOverview.addAccount.toolbar"].firstMatch
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(add.isHittable)
        add.tap()
        XCTAssertTrue(app.textFields[AccessibilityID.Finance.accountName].fastWaitForExistence(timeout: Self.timeout))
        enter("Bausparer", into: app.textFields[AccessibilityID.Finance.accountName])
        enter("12,345", into: app.textFields[AccessibilityID.Finance.accountFirstBalance])
        XCTAssertTrue(app.staticTexts["Kein gültiger Betrag"].fastWaitForExistence(timeout: Self.timeout), "The reason is not named in text")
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
        XCTAssertTrue(element(AccessibilityID.Finance.emptyState).fastWaitForExistence(timeout: Self.timeout), "The empty state did not show")
        XCTAssertFalse(app.staticTexts[AccessibilityID.Finance.netWorth].exists, "The net worth shows without a balance")
        app.buttons[AccessibilityID.Finance.emptyAddAccount].tap()
        XCTAssertTrue(app.textFields[AccessibilityID.Finance.accountName].fastWaitForExistence(timeout: Self.timeout), "The button did not open the sheet")
    }

    func testOverviewAudit() throws {
        openFinance()
        XCTAssertTrue(app.staticTexts[AccessibilityID.Finance.netWorth].fastWaitForExistence(timeout: Self.timeout), "The overview did not load")
        try audit("Finanzen › Übersicht")
    }

    func testAccountSheetAudit() throws {
        openFinance()
        openAccountSheet()
        try audit("Finanzen › Konto-Blatt")
    }

    // MARK: Balances, history, archive and delete

    /// Opens "Stände eintragen", types an amount per account name and saves.
    private func recordBalances(_ amounts: [(account: String, text: String)]) {
        let open = app.buttons[AccessibilityID.Finance.balances]
        XCTAssertTrue(open.fastWaitForExistence(timeout: Self.timeout), "The button \"Stände eintragen\" is missing")
        open.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.balancesSave].fastWaitForExistence(timeout: Self.timeout), "The sheet \"Stände eintragen\" did not open")
        for amount in amounts {
            enter(amount.text, into: app.textFields[AccessibilityID.Finance.balancesField(amount.account)])
        }
        app.buttons[AccessibilityID.Finance.balancesSave].tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.balancesSave].fastWaitForNonExistence(timeout: Self.timeout), "The sheet did not close")
    }

    private func historyRows() -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "financeHistory.row."))
    }

    func testBalanceEntryProtectsInvalidInputAndDiscardsOnlyAfterConfirmation() {
        openFinance()
        let original = netWorthLabel()
        tapButton(AccessibilityID.Finance.balances)
        let field = app.textFields[AccessibilityID.Finance.balancesField("Girokonto")]
        let save = app.buttons[AccessibilityID.Finance.balancesSave]
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        enter("12,345", into: field)
        eventually("An invalid balance must block saving") { !save.isEnabled }

        app.navigationBars["Stände eintragen"].swipeDown()
        XCTAssertEqual(field.value as? String, "12,345")
        tapButton(AccessibilityID.Finance.balancesCancel)
        let prompt = app.alerts["Ungesicherte Änderungen verwerfen?"]
        XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout))
        prompt.buttons["Weiter bearbeiten"].firstMatch.tap()
        waitUntilGone(prompt)
        XCTAssertEqual(field.value as? String, "12,345")
        XCTAssertFalse(save.isEnabled)

        replaceText(of: field, with: "12,34")
        eventually("The corrected balance must be valid") { save.isEnabled }
        tapButton(AccessibilityID.Finance.balancesCancel)
        XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout))
        prompt.buttons["Verwerfen"].firstMatch.tap()
        waitUntilGone(save)
        XCTAssertEqual(netWorthLabel(), original)
    }

    func testBalanceEntryCancelsDirectlyAfterClearingTheLastField() {
        openFinance()
        tapButton(AccessibilityID.Finance.balances)
        let field = app.textFields[AccessibilityID.Finance.balancesField("Girokonto")]
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        enter("0", into: field)
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(text(beginningWith: "Übernimmt 2.340,18").fastWaitForExistence(timeout: Self.timeout))
        tapButton(AccessibilityID.Finance.balancesCancel)
        waitUntilGone(app.buttons[AccessibilityID.Finance.balancesSave])
        XCTAssertFalse(app.alerts["Ungesicherte Änderungen verwerfen?"].exists)
    }

    func testRecordBalancesUpdatesNetWorth() {
        openFinance()
        let before = text(beginningWith: "Stände vom")
        XCTAssertTrue(before.fastWaitForExistence(timeout: Self.timeout), "The day of the balances is missing")
        let dayBefore = before.label
        recordBalances([("Girokonto", "2198,40"), ("Depot", "14455,00")])
        eventually("The net worth does not follow the new balances: \(netWorthLabel())") { self.netWorthLabel().hasPrefix("21.953") }
        eventually("\"Stände vom\" does not name today") {
            let label = self.text(beginningWith: "Stände vom").label
            return label != dayBefore && label.hasPrefix("Stände vom")
        }
        // Read each row in list order while it is actually on screen.
        XCTAssertTrue(visibleAccount("Girokonto").label.hasPrefix("Girokonto, 2.198,40"), "The Girokonto was not updated")
        XCTAssertTrue(visibleAccount("Tagesgeld").label.hasPrefix("Tagesgeld, 8.500,00"), "The Tagesgeld changed")
        XCTAssertTrue(visibleAccount("Depot").label.hasPrefix("Depot, 14.455,00"), "The Depot was not updated")
    }

    func testBalanceEntryShowsCarryForwardOnlyWhileTheFieldIsEmpty() {
        openFinance()
        let open = app.buttons[AccessibilityID.Finance.balances]
        XCTAssertTrue(open.fastWaitForExistence(timeout: Self.timeout))
        open.tap()

        let field = app.textFields[AccessibilityID.Finance.balancesField("Girokonto")]
        let inherited = text(beginningWith: "Übernimmt 2.340,18")
        let total = app.staticTexts[AccessibilityID.Finance.balancesTotal]
        let save = app.buttons[AccessibilityID.Finance.balancesSave]
        XCTAssertTrue(inherited.fastWaitForExistence(timeout: Self.timeout), "The empty field has no carry-forward preview")
        XCTAssertTrue(inherited.label.contains(" vom "), "The preview does not name its source date")
        XCTAssertTrue(total.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(total.label.hasPrefix("21.850,18"), "The total must include the carried debt")
        enter("12,345", into: field)
        XCTAssertTrue(app.staticTexts["Kein gültiger Betrag"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(inherited.exists, "The invalid input is still shown as a carry-forward")
        XCTAssertFalse(total.exists, "Invalid input must hide the total")
        XCTAssertFalse(save.isEnabled, "An invalid balance can be saved")

        field.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(text(beginningWith: "Neuer Stand am").fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(total.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(total.label.hasPrefix("19.522,34"), "The corrected balance must replace the carried amount")
        XCTAssertTrue(save.isEnabled, "The valid manual balance cannot be saved")
    }

    func testHistoryShowsBalancesAndUndoRestoresADeletedOne() throws {
        openFinance()
        recordBalances([("Girokonto", "2198,40")])
        visibleAccount("Girokonto").tap()
        XCTAssertTrue(app.navigationBars["Girokonto"].fastWaitForExistence(timeout: Self.timeout), "The history did not open")
        eventually("The history does not show both balances: \(historyRows().count)") { self.historyRows().count == 2 }
        waitUntilScreenIsStable()
        XCTAssertGreaterThan(historyRows().firstMatch.frame.height, historyRows().element(boundBy: 1).frame.height)
        try Self.exportLayout(app, screen: "Finanzen › Neuer und vorheriger Stand")
        // The newest balance is the first row; a swipe deletes it.
        historyRows().firstMatch.swipeLeft()
        let delete = app.buttons["Löschen"].firstMatch
        XCTAssertTrue(delete.fastWaitForExistence(timeout: Self.timeout), "The swipe offers no \"Löschen\"")
        delete.tap()
        eventually("The balance was not deleted: \(historyRows().count)") { self.historyRows().count == 1 }
        let undo = app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")).firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout), "The capsule offers no \"Rückgängig\"")
        undo.tap()
        eventually("The balance did not come back: \(historyRows().count)") { self.historyRows().count == 2 }
    }

    func testCorrectingAnOlderBalanceFromHistory() {
        openFinance()
        recordBalances([("Girokonto", "2198,40")])
        visibleAccount("Girokonto").tap()
        eventually("The account must show both balances") { self.historyRows().count == 2 }
        let newest = historyRows().firstMatch
        let older = historyRows().element(boundBy: 1)
        let latestLabel = newest.label
        let originalLabel = older.label
        XCTAssertEqual(older.value as? String, "Kein früherer Stand")
        let originalChange = newest.value as? String
        XCTAssertTrue(originalChange?.hasPrefix("141,78") == true)
        XCTAssertTrue(originalChange?.hasSuffix("Euro weniger als zuvor") == true)

        older.tap()
        let field = app.textFields[AccessibilityID.Finance.balanceCorrectionAmount]
        let save = app.buttons[AccessibilityID.Finance.balanceCorrectionSave]
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(field.value as? String, "2340,18")
        replaceText(of: field, with: "12,345")
        XCTAssertTrue(app.staticTexts["Kein gültiger Betrag"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(save.isEnabled)
        replaceText(of: field, with: "")
        XCTAssertFalse(save.isEnabled)
        replaceText(of: field, with: "100")
        app.buttons[AccessibilityID.Finance.balanceCorrectionCancel].tap()
        waitUntilGone(field)
        XCTAssertEqual(older.label, originalLabel)

        older.tap()
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        replaceText(of: field, with: "0")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        waitUntilGone(field)
        eventually("The older balance must show zero on the same day") {
            self.historyRows().count == 2 && older.label.contains(", 0,00")
        }
        XCTAssertEqual(newest.label, latestLabel)
        XCTAssertTrue((newest.value as? String)?.hasSuffix("Euro mehr als zuvor") == true)
    }

    func testArchivedAccountLeavesTheOverview() {
        openFinance()
        visibleAccount("Depot").tap()
        XCTAssertTrue(app.navigationBars["Depot"].fastWaitForExistence(timeout: Self.timeout), "The history did not open")
        app.buttons["Mehr"].tap()
        let archive = app.buttons[AccessibilityID.Finance.historyArchive]
        XCTAssertTrue(archive.fastWaitForExistence(timeout: Self.timeout), "The menu has no \"Archivieren\"")
        archive.tap()
        XCTAssertTrue(app.staticTexts[AccessibilityID.Finance.netWorth].fastWaitForExistence(timeout: Self.timeout), "The page did not go back to the overview")
        waitUntilGone(element(AccessibilityID.Finance.accountRow("Depot")))
        // 21.850,18 − 14.210,00 = 7.640,18.
        eventually("The net worth still counts the archived account: \(netWorthLabel())") { self.netWorthLabel().hasPrefix("7.640") }
    }

    func testReactivateLastArchivedAccount_afterEnabling() {
        enableThroughTheIntro(answer: "Nicht jetzt")
        openFinance()
        let add = app.buttons[AccessibilityID.Finance.emptyAddAccount]
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout))
        add.tap()
        let name = app.textFields[AccessibilityID.Finance.accountName]
        XCTAssertTrue(name.fastWaitForExistence(timeout: Self.timeout))
        enter("Reserve", into: name)
        enter("1234,56", into: app.textFields[AccessibilityID.Finance.accountFirstBalance])
        app.buttons[AccessibilityID.Finance.accountSave].tap()
        waitUntilGone(name)

        visibleAccount("Reserve").tap()
        let history = app.navigationBars["Reserve"]
        XCTAssertTrue(history.fastWaitForExistence(timeout: Self.timeout))
        app.buttons["Mehr"].tap()
        let archive = app.buttons[AccessibilityID.Finance.historyArchive]
        XCTAssertTrue(archive.fastWaitForExistence(timeout: Self.timeout))
        archive.tap()
        XCTAssertTrue(element(AccessibilityID.Finance.emptyState).fastWaitForExistence(timeout: Self.timeout))
        let section = app.buttons["Archivierte Konten (1)"].firstMatch
        dragUntilClearOfBars(section, towardsTopWhileAbsent: false, what: "Archived accounts")
        XCTAssertFalse(element(AccessibilityID.Finance.accountRow("Reserve")).exists)
        section.tap()
        visibleAccount("Reserve").tap()
        let badge = element(AccessibilityID.Finance.historyArchivedBadge)
        XCTAssertTrue(badge.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(historyRows().firstMatch.fastWaitForExistence(timeout: Self.timeout))

        app.buttons["Mehr"].tap()
        let reactivate = app.buttons[AccessibilityID.Finance.historyUnarchive]
        XCTAssertTrue(reactivate.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.historyDelete].exists)
        reactivate.tap()
        waitUntilGone(badge)
        XCTAssertTrue(history.exists)
        history.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(netWorthLabel().hasPrefix("1.234,56"))
        XCTAssertTrue(visibleAccount("Reserve").label.hasPrefix("Reserve, 1.234,56"))
        XCTAssertFalse(section.exists)
    }

    private func openDeletionDialog() -> XCUIElement {
        app.buttons["Mehr"].tap()
        let delete = app.buttons[AccessibilityID.Finance.historyDelete]
        XCTAssertTrue(delete.fastWaitForExistence(timeout: Self.timeout))
        delete.tap()
        let confirm = app.buttons[AccessibilityID.Finance.historyDeleteConfirm].firstMatch
        XCTAssertTrue(confirm.fastWaitForExistence(timeout: Self.timeout), "The question did not show")
        return confirm
    }

    func testDeleteAccountWithLinkedGoalsCancelAndUndoPreserveLinks() {
        openFinance()
        visibleAccount("Girokonto").tap()
        let history = app.navigationBars["Girokonto"]
        XCTAssertTrue(history.fastWaitForExistence(timeout: Self.timeout))
        let message = "Das Konto und alle seine Stände werden gelöscht. 2 verknüpfte Sparziele bleiben erhalten und verwenden danach ihre manuell gespeicherten Beträge."
        let warning = app.staticTexts.matching(NSPredicate(format: "label == %@", message)).firstMatch
        let confirm = openDeletionDialog()
        XCTAssertTrue(warning.fastWaitForExistence(timeout: Self.timeout))
        // A toolbar popover exposes its backdrop instead of a separate cancel button.
        let backdrop = app.otherElements["PopoverDismissRegion"].firstMatch
        if backdrop.exists {
            let outside = backdrop.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.75))
            guard !confirm.frame.contains(outside.screenPoint) else {
                return XCTFail("The dismissal point overlaps the destructive action")
            }
            outside.tap()
        } else {
            tapButton("Abbrechen")
        }
        waitUntilGone(confirm)
        waitUntilGone(warning)
        XCTAssertTrue(history.exists)
        XCTAssertEqual(historyRows().count, 1)

        let retry = openDeletionDialog()
        XCTAssertTrue(warning.fastWaitForExistence(timeout: Self.timeout))
        retry.tap()
        let undo = app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")).firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout))
        undo.tap()
        XCTAssertTrue(app.navigationBars["Finanzen"].fastWaitForExistence(timeout: Self.timeout))
        let restored = visibleAccount("Girokonto")
        XCTAssertTrue(restored.label.hasPrefix("Girokonto, 2.340,18"))
        restored.tap()
        XCTAssertTrue(history.fastWaitForExistence(timeout: Self.timeout))
        _ = openDeletionDialog()
        XCTAssertTrue(warning.fastWaitForExistence(timeout: Self.timeout))
    }

    func testDeleteAccountWithLinkedGoalsShowsManualSavings() {
        openFinance()
        visibleAccount("Girokonto").tap()
        XCTAssertTrue(app.navigationBars["Girokonto"].fastWaitForExistence(timeout: Self.timeout))
        openDeletionDialog().tap()
        XCTAssertTrue(app.navigationBars["Finanzen"].fastWaitForExistence(timeout: Self.timeout))
        let goals = app.buttons["finance.goals"]
        scrollTo(goals, maxSwipes: 20)
        goals.tap()
        let bike = element("financeGoals.goal.Fahrrad")
        XCTAssertTrue(bike.fastWaitForExistence(timeout: Self.timeout))
        bike.tap()
        let saved = app.textFields["financeGoal.saved"]
        XCTAssertTrue(saved.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(saved.value as? String, "123,00")
    }

    func testDeleteAccountRemovesItWithItsBalances() {
        openFinance()
        visibleAccount("Studienkredit").tap()
        XCTAssertTrue(app.navigationBars["Studienkredit"].fastWaitForExistence(timeout: Self.timeout), "The history did not open")
        let confirm = openDeletionDialog()
        XCTAssertTrue(app.staticTexts["Das Konto und alle seine Stände werden gelöscht."].fastWaitForExistence(timeout: Self.timeout))
        confirm.tap()
        XCTAssertTrue(app.staticTexts[AccessibilityID.Finance.netWorth].fastWaitForExistence(timeout: Self.timeout), "The page did not go back to the overview")
        waitUntilGone(element(AccessibilityID.Finance.accountRow("Studienkredit")))
        // Without the debt of 3.200,00 the net worth is 25.050,18.
        eventually("The net worth still counts the deleted account: \(netWorthLabel())") { self.netWorthLabel().hasPrefix("25.050") }
    }

    func testDeleteAllFinanceData() {
        openFinanceSettings()
        let delete = app.buttons[AccessibilityID.Finance.settingsDeleteAll]
        scrollTo(delete, maxSwipes: 16)
        delete.tap()
        let confirm = app.buttons[AccessibilityID.Finance.settingsDeleteAllConfirm].firstMatch
        XCTAssertTrue(confirm.fastWaitForExistence(timeout: Self.timeout), "The question did not show")
        confirm.tap()
        XCTAssertTrue(confirm.fastWaitForNonExistence(timeout: Self.timeout), "The question did not close")
        // Deleting all data leaves the settings list at its bottom. Rebuild the first row before reading it.
        dragUntilClearOfBars(enabledSwitch, towardsTopWhileAbsent: true, what: "Finance module switch")
        XCTAssertEqual(enabledSwitch.value as? String, "1", "Deleting the data switched the module off")
        openFinance()
        XCTAssertTrue(element(AccessibilityID.Finance.emptyState).fastWaitForExistence(timeout: Self.timeout), "The overview is not empty after deleting everything")
    }

    func testStaleBalancesHint() {
        openFinance()
        XCTAssertTrue(element(AccessibilityID.Finance.staleHint).fastWaitForExistence(timeout: Self.timeout), "The notice about old balances is missing")
        XCTAssertTrue(text(beginningWith: "Die Stände sind über einen Monat alt").exists, "The notice does not say it in text")
        let button = app.buttons[AccessibilityID.Finance.staleHintButton]
        XCTAssertTrue(button.fastWaitForExistence(timeout: Self.timeout), "The notice has no button")
        button.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.balancesSave].fastWaitForExistence(timeout: Self.timeout), "The button did not open the sheet")
    }

    func testBalancesSheetAudit() throws {
        openFinance()
        let open = app.buttons[AccessibilityID.Finance.balances]
        XCTAssertTrue(open.fastWaitForExistence(timeout: Self.timeout), "The button \"Stände eintragen\" is missing")
        open.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.balancesSave].fastWaitForExistence(timeout: Self.timeout), "The sheet did not open")
        try audit("Finanzen › Stände eintragen")
    }

    func testAccountHistoryAudit() throws {
        openFinance()
        element(AccessibilityID.Finance.accountRow("Girokonto")).tap()
        XCTAssertTrue(app.navigationBars["Girokonto"].fastWaitForExistence(timeout: Self.timeout), "The history did not open")
        try audit("Finanzen › Verlauf")
    }
}
