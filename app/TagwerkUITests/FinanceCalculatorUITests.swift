import XCTest

@MainActor
class FinanceCalculatorUITestCase: FinanceUITestCase {
    func openCalculator(_ key: String) {
        openFinance()
        let entry = app.buttons["finance.calculators"]
        scrollTo(entry, maxSwipes: 16)
        entry.tap()
        let calculator = app.buttons["financeCalculator.open.\(key)"]
        scrollTo(calculator, maxSwipes: 16)
        calculator.tap()
    }

    func typeValue(_ value: String, field key: String) {
        let field = app.textFields["financeCalculator.field.\(key)"]
        scrollTo(field, maxSwipes: 16)
        field.tap()
        field.typeText(value)
        // The next drag must start in the form, not on the number pad.
        if app.keyboards.firstMatch.exists {
            tapButton("Tastatur ausblenden")
            waitUntilGone(app.keyboards.firstMatch)
        }
    }

    func replaceValue(_ value: String, field key: String) {
        let field = app.textFields["financeCalculator.field.\(key)"]
        scrollTo(field, maxSwipes: 16)
        replaceText(of: field, with: value)
        // The next drag must start in the form, not on the number pad.
        if app.keyboards.firstMatch.exists {
            tapButton("Tastatur ausblenden")
            waitUntilGone(app.keyboards.firstMatch)
        }
    }

    func amount(_ key: String, beginsWith prefix: String) {
        let row = app.staticTexts["financeCalculator.result.\(key)"]
        scrollTo(row, maxSwipes: 20)
        XCTAssertTrue(row.label.hasPrefix(prefix), "Expected \(prefix) in \(key), found \(row.label)")
    }
}

final class FinanceCalculatorUITests: FinanceCalculatorUITestCase {
    func testSavingsPlanReferenceCase() throws {
        openCalculator("savingsPlan")
        typeValue("200", field: "monthlyRate")
        typeValue("20", field: "years")
        typeValue("6", field: "yearlyReturn")
        typeValue("2", field: "inflation")
        amount("futureValue", beginsWith: "90.687,73")
        amount("deposits", beginsWith: "48.000,00")
        amount("realValue", beginsWith: "61.030,24")
        XCTAssertFalse(app.staticTexts["financeCalculator.result.tax"].exists)
        try Self.exportLayout(app, screen: "Finanzen › Sparplan")
    }

    func testSavedLoanReopensWithTheReferenceValues() {
        openFinance()
        let entry = app.buttons["finance.calculators"]
        scrollTo(entry, maxSwipes: 16)
        entry.tap()
        let saved = app.buttons.containing(.staticText, identifier: "Wohnung").firstMatch
        scrollTo(saved, maxSwipes: 16)
        saved.tap()
        amount("loanRate", beginsWith: "1.400,00")
        amount("loanBalance", beginsWith: "227.907,12")
    }

    func testSavedCalculationSearchAndClear() {
        openFinance()
        let entry = app.buttons["finance.calculators"]
        scrollTo(entry, maxSwipes: 16)
        entry.tap()
        let search = app.textFields["financeCalculator.search"]
        scrollTo(search, maxSwipes: 16)
        search.tap()
        search.typeText("wohnung\n")
        waitUntilGone(app.keyboards.firstMatch)
        let saved = app.buttons.containing(.staticText, identifier: "Wohnung").firstMatch
        XCTAssertTrue(saved.fastWaitForExistence(timeout: Self.timeout))
        waitUntilGone(app.buttons.containing(.staticText, identifier: "ETF 200 €").firstMatch)
        scrollTo(saved)
        saved.tap()
        amount("loanRate", beginsWith: "1.400,00")
        app.navigationBars.buttons.firstMatch.tap()
        let clear = app.buttons["financeCalculator.clearSearch"]
        scrollTo(clear, maxSwipes: 16)
        clear.tap()
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: "ETF 200 €").firstMatch.fastWaitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("Darlehen\n")
        waitUntilGone(app.keyboards.firstMatch)
        XCTAssertTrue(saved.fastWaitForExistence(timeout: Self.timeout))
        waitUntilGone(app.buttons.containing(.staticText, identifier: "ETF 200 €").firstMatch)
        clear.tap()
        search.tap()
        search.typeText("keintreffer\n")
        waitUntilGone(app.keyboards.firstMatch)
        XCTAssertTrue(app.staticTexts["Keine passenden Rechnungen"].fastWaitForExistence(timeout: Self.timeout))
        let newCalculator = app.buttons["financeCalculator.open.savingsPlan"]
        dragUntilClearOfBars(newCalculator, towardsTopWhileAbsent: true, what: "Savings plan calculator")
        XCTAssertTrue(newCalculator.exists)
        newCalculator.tap()
        XCTAssertTrue(app.textFields["financeCalculator.field.monthlyRate"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testPurchasingPowerReferenceCase() {
        openCalculator("purchasingPower")
        typeValue("1000", field: "amount")
        typeValue("2", field: "inflation")
        typeValue("20", field: "years")
        amount("purchasingPower", beginsWith: "672,97")
        amount("neededAmount", beginsWith: "1.485,95")
    }

    func testSavingsGoalCalculator() throws {
        openCalculator("savingsGoal")
        let goal = app.textFields["financeCalculator.field.target"].firstMatch
        XCTAssertTrue(goal.fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "Finanzen › Sparzielrechner", for: [.textClipped])
        let target = app.buttons["Gesucht"].firstMatch
        waitUntilScreenIsStable()
        XCTAssertTrue(target.isHittable)
        XCTAssertEqual(target.value as? String, "Monatsrate")
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        tapButton("Laufzeit")
        eventually("The calculator still shows the monthly payment as its target") { target.value as? String == "Laufzeit" }
        XCTAssertTrue(app.textFields["financeCalculator.field.monthlyRate"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testAnnualPaymentsShowAllYearsOnRequest() throws {
        openCalculator("investment")
        typeValue("4", field: "years")
        let toggle = app.switches["financeCalculator.annualPayments"].firstMatch
        scrollTo(toggle)
        flip(toggle)
        let show = app.buttons["Alle Jahre anzeigen"].firstMatch
        scrollTo(show)
        show.tap()
        let first = app.textFields["financeCalculator.cashFlow.1"].firstMatch
        scrollTo(first)
        let last = app.textFields["financeCalculator.cashFlow.4"].firstMatch
        scrollTo(last)
        XCTAssertTrue(last.isHittable)
        try Self.exportLayout(app, screen: "Finanzen › Jahreswerte")
    }

    func testInvestmentReferenceCase() throws {
        openCalculator("investment")
        typeValue("10000", field: "purchase")
        typeValue("3000", field: "surplus")
        typeValue("4", field: "years")
        typeValue("4", field: "discountRate")
        amount("netPresentValue", beginsWith: "889,69")
        try Self.exportLayout(app, screen: "Finanzen › Investitionsrechnung")
    }

    func testSimplifiedTaxIsOptionalAndChangesTheSavingsResult() {
        openCalculator("savingsPlan")
        typeValue("200", field: "monthlyRate")
        typeValue("20", field: "years")
        typeValue("6", field: "yearlyReturn")
        let switcher = app.switches["financeCalculator.deductTax"]
        dragUntilClearOfBars(switcher, towardsTopWhileAbsent: false, what: "Tax switch")
        XCTAssertEqual(switcher.value as? String, "0")
        tapSettingsSwitch(switcher)
        eventually("The tax switch should be on before checking the calculation") { switcher.value as? String == "1" }
        amount("tax", beginsWith: "7.617,47")
        amount("afterTax", beginsWith: "83.070,26")
    }

    func testSavingAnInvestmentKeepsItsInputsOnReopen() {
        openCalculator("investment")
        typeValue("10000", field: "purchase")
        typeValue("3000", field: "surplus")
        typeValue("4", field: "years")
        typeValue("4", field: "discountRate")
        app.buttons["financeCalculator.save"].tap()

        let alert = app.alerts["Rechnung sichern"]
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout), "The save dialog is missing")
        let title = alert.textFields.firstMatch
        title.tap()
        title.typeText("Vergleich")
        alert.buttons["Sichern"].firstMatch.tap()
        waitUntilGone(alert)

        app.navigationBars.buttons.firstMatch.tap()
        let saved = app.buttons.containing(.staticText, identifier: "Vergleich").firstMatch
        scrollTo(saved, maxSwipes: 16)
        saved.tap()
        amount("netPresentValue", beginsWith: "889,69")
    }

    func testUpdatingAndCopyingASavedCalculation() {
        openFinance()
        let entry = app.buttons["finance.calculators"]
        scrollTo(entry, maxSwipes: 16)
        entry.tap()

        let initial = app.buttons.containing(.staticText, identifier: "ETF 200 €").firstMatch
        scrollTo(initial, maxSwipes: 16)
        initial.tap()

        let years = app.textFields["financeCalculator.field.years"]
        XCTAssertTrue(years.fastWaitForExistence(timeout: Self.timeout), "The years field is missing")
        eventually("The saved calculation did not load its inputs") { years.value as? String == "20" }
        replaceValue("10", field: "years")

        app.buttons["financeCalculator.save"].tap()
        let alert = app.alerts["Rechnung sichern"]
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout), "The save dialog is missing")
        let titleField = alert.textFields.firstMatch
        XCTAssertTrue(titleField.fastWaitForExistence(timeout: Self.timeout), "The title field is missing")
        XCTAssertEqual(titleField.value as? String, "ETF 200 €")
        replaceText(of: titleField, with: "ETF 10 Jahre")
        let updateButton = alert.buttons["Änderungen sichern"].firstMatch
        XCTAssertTrue(updateButton.fastWaitForExistence(timeout: Self.timeout), "The update action is missing")
        updateButton.tap()
        waitUntilGone(alert)

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Rechner"].fastWaitForExistence(timeout: Self.timeout), "The calculators list did not reappear")

        let updatedRows = app.buttons.containing(.staticText, identifier: "ETF 10 Jahre")
        scrollTo(updatedRows.firstMatch, maxSwipes: 16)
        XCTAssertEqual(updatedRows.count, 1)
        XCTAssertFalse(app.buttons.containing(.staticText, identifier: "ETF 200 €").firstMatch.exists)

        updatedRows.firstMatch.tap()
        XCTAssertTrue(years.fastWaitForExistence(timeout: Self.timeout), "The years field is missing on reopen")
        eventually("The updated calculation did not keep its inputs") { years.value as? String == "10" }
        replaceValue("15", field: "years")

        app.buttons["financeCalculator.save"].tap()
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout), "The save dialog is missing for copy")
        let copyTitleField = alert.textFields.firstMatch
        XCTAssertTrue(copyTitleField.fastWaitForExistence(timeout: Self.timeout), "The title field is missing for copy")
        replaceText(of: copyTitleField, with: "ETF 15 Jahre")
        let copyButton = alert.buttons["Als Kopie sichern"].firstMatch
        XCTAssertTrue(copyButton.fastWaitForExistence(timeout: Self.timeout), "The copy action is missing")
        copyButton.tap()
        waitUntilGone(alert)

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Rechner"].fastWaitForExistence(timeout: Self.timeout), "The calculators list did not reappear after copy")

        let copyRows = app.buttons.containing(.staticText, identifier: "ETF 15 Jahre")
        scrollTo(copyRows.firstMatch, maxSwipes: 16)
        XCTAssertEqual(copyRows.count, 1)
        copyRows.firstMatch.tap()
        amount("deposits", beginsWith: "36.000,00")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Rechner"].fastWaitForExistence(timeout: Self.timeout), "The calculators list did not reappear before opening original")
        scrollTo(updatedRows.firstMatch, maxSwipes: 16)
        XCTAssertEqual(updatedRows.count, 1)
        updatedRows.firstMatch.tap()
        amount("deposits", beginsWith: "24.000,00")
    }

    func testPurchasingPowerAudit() throws {
        openCalculator("purchasingPower")
        try audit("Finanzen › Kaufkraft")
    }
}

final class FinanceCalculatorLargeTextUITests: FinanceCalculatorUITestCase {
    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"]
    }

    func testLoanAuditLargestTextAndDark() throws {
        openCalculator("loan")
        try AuditAllowlist.audit(app, screen: "AX5/dark Finanzen › Darlehen", for: [.textClipped, .contrast])
    }

    func testPurchasingPowerAuditLargestTextAndDark() throws {
        openCalculator("purchasingPower")
        try AuditAllowlist.audit(app, screen: "AX5/dark Finanzen › Kaufkraft", for: [.textClipped, .contrast])
    }
}
