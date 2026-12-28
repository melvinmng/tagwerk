import XCTest

@MainActor
class FinanceForecastUITestCase: FinanceUITestCase {
    override var auditLaunchArguments: [String] { AuditAllowlist.fixedClockArguments }

    func openForecastArea(_ section: String) {
        openFinance()
        let button = app.buttons["finance.\(section)"]
        scrollTo(button, maxSwipes: 20)
        button.tap()
    }
}

final class FinanceForecastUITests: FinanceForecastUITestCase {
    override var extraLaunchArguments: [String] {
        let largeText = name.contains("LargestText") ? ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] : []
        return super.extraLaunchArguments + largeText
    }

    func testOverviewShowsFreeUntilMonthEndAndNetWorth() {
        openFinance()
        let free = app.staticTexts["financeForecast.freeUntilMonthEnd"]
        XCTAssertTrue(free.waitForExistence(timeout: Self.timeout), "The available amount did not show")
        let wealth = app.staticTexts[AccessibilityID.Finance.netWorth]
        scrollTo(wealth, maxSwipes: 12)
        XCTAssertTrue(wealth.exists, "The net worth did not show below the forecast summary")
        XCTAssertLessThan(free.frame.maxY, wealth.frame.minY)
        let balances = app.buttons[AccessibilityID.Finance.balances].firstMatch
        XCTAssertTrue(isClearOfBars(balances), "The first action for the accounts is below the fold")
    }

    func testRecurringTotalsUseMonthlyEquivalents() {
        openForecastArea("recurring")
        for (type, prefix) in [("income", "2.450,00"), ("expense", "1.024,23"), ("saving", "450,00")] {
            let value = app.staticTexts["financeRecurring.total.\(type)"]
            scrollTo(value, maxSwipes: 20)
            XCTAssertTrue(value.label.hasPrefix("Ø " + prefix), "Unexpected \(type) total: \(value.label)")
        }
    }

    func testCancellationDeadlineOpensItsRecurringItemAtLargestTextSize() {
        openForecastArea("recurring")
        let deadline = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@",
                                                        "financeRecurring.cancellationDeadline.")).firstMatch
        let salary = app.buttons["financeRecurring.item.Gehalt"]
        XCTAssertTrue(salary.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts["Kündigungsfristen in den nächsten 30 Tagen"].exists)
        XCTAssertFalse(deadline.exists)

        dragUntilClearOfBars(salary, towardsTopWhileAbsent: false, what: "Salary row")
        salary.tap()
        let title = app.textFields["financeRecurring.title"]
        XCTAssertTrue(title.waitForExistence(timeout: Self.timeout))
        let cancellation = app.switches["Kündigungsfrist"].firstMatch
        scrollTo(cancellation, maxSwipes: 20)
        tapSettingsSwitch(cancellation)
        eventually("The cancellation deadline is disabled") { cancellation.value as? String == "1" }
        let save = app.buttons["financeRecurring.save"]
        XCTAssertTrue(save.isEnabled && save.isHittable)
        save.tap()
        waitUntilGone(save)

        dragUntilClearOfBars(deadline, towardsTopWhileAbsent: true, what: "Cancellation deadline")
        XCTAssertEqual(deadline.label, "Gehalt")
        XCTAssertTrue((deadline.value as? String)?.hasPrefix("Kündbar bis ") == true)
        XCTAssertGreaterThanOrEqual(deadline.frame.height, Self.minimumTapTarget)
        deadline.tap()
        XCTAssertTrue(title.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(title.value as? String, "Gehalt")
    }

    func testForecastChartAndTableUseTheSameMonths() throws {
        openForecastArea("forecast")
        let chart = element("financeForecast.chart")
        XCTAssertTrue(chart.waitForExistence(timeout: Self.timeout), "The chart is missing")
        XCTAssertTrue(chart.label.contains("Tiefster Monat"), "The chart has no textual summary")
        let margin = text(beginningWith: "Spanne der Schätzung (")
        XCTAssertTrue(margin.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(margin.label.contains("±") && margin.label.contains("%"))
        XCTAssertGreaterThanOrEqual(margin.frame.minY, chart.frame.maxY)
        XCTAssertLessThanOrEqual(margin.frame.maxY, app.staticTexts["Einmalposten"].firstMatch.frame.minY)
        let table = app.switches["financeForecast.showTable"]
        flip(table)
        let first = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "financeForecast.month.")).firstMatch
        scrollTo(first, maxSwipes: 8)
        XCTAssertTrue(first.exists, "The first monthly section did not show")
        try Self.exportLayout(app, screen: "Finanzen › Monatstabelle")
        let last = app.staticTexts["financeForecast.month.12"]
        scrollTo(last, maxSwipes: 40)
        XCTAssertTrue(last.exists, "The twelfth monthly section did not show")
    }

    func testTrackedGoalShowsTheRequiredRateAndGap() {
        openForecastArea("goals")
        let goal = element("financeGoals.goal.Urlaub")
        XCTAssertTrue(goal.waitForExistence(timeout: Self.timeout), "The seeded savings goal did not show")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "171,43")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "21,43")).firstMatch.exists)
    }

    func testEditingAPlannedItemLeavesItsInclusionSwitchUntouched() throws {
        openForecastArea("forecast")
        let edit = app.buttons["financeForecast.edit.Laptop"].firstMatch
        _ = scrollClearOfTabBar(edit, maxSwipes: 20)
        let include = app.switches["financeForecast.include.Laptop"].firstMatch
        XCTAssertTrue(include.exists)
        XCTAssertLessThanOrEqual(edit.frame.maxY, include.frame.minY + 1)
        edit.tap()
        let field = app.textFields["financePlanned.title"]
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(field.value as? String, "Laptop")
        let summary = element("financePlanned.summary")
        XCTAssertTrue(summary.waitForExistence(timeout: Self.timeout))
        let detail = [summary.label, summary.value as? String ?? ""].joined(separator: " ")
        XCTAssertTrue(detail.contains("1.400,00"), "The date and amount should be readable together: \(detail)")
        try AuditAllowlist.audit(app, screen: "Finanzen › Einmalposten ändern", for: [.textClipped])
        app.buttons["financePlanned.cancel"].tap()
        waitUntilGone(field)
        XCTAssertEqual(include.value as? String, "1")
    }

    func testPlannedItemCanBeExcludedFromTheForecast() {
        openForecastArea("forecast")
        let include = app.switches["financeForecast.include.Laptop"]
        scrollTo(include, maxSwipes: 20)
        XCTAssertEqual(include.value as? String, "1")
        flip(include)
        eventually("The planned item remained included") { include.value as? String == "0" }
    }

    func testRecurringItemCanBeAdded() throws {
        openForecastArea("recurring")
        let add = app.buttons["financeRecurring.add"]
        XCTAssertTrue(add.waitForExistence(timeout: Self.timeout) && add.isHittable)
        add.tap()
        let title = app.textFields["financeRecurring.title"]
        XCTAssertTrue(title.waitForExistence(timeout: Self.timeout))
        let adjustment = app.textFields["financeRecurring.adjustment"]
        XCTAssertTrue(adjustment.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(adjustment.label, "Jährliche Anpassung")
        try AuditAllowlist.audit(app, screen: "Finanzen › Neuer Posten", for: [.textClipped])
        XCTAssertEqual(app.buttons["Art"].firstMatch.value as? String, "Fixkosten")
        let cadence = app.buttons["Rhythmus"].firstMatch
        XCTAssertEqual(cadence.value as? String, "Monatlich")
        cadence.tap()
        onScreen(label: "Alle 3 Monate").tap()
        eventually("The selected cadence is missing") { cadence.value as? String == "Alle 3 Monate" }
        title.tap()
        title.typeText("Versicherung")
        let amount = app.textFields["financeRecurring.amount"]
        amount.tap()
        amount.typeText("120")
        app.buttons["financeRecurring.save"].tap()

        let saved = app.buttons["financeRecurring.item.Versicherung"]
        waitUntilGone(title)
        eventually("After adding from the toolbar, the new item should be visible in its group") {
            saved.exists && saved.isHittable && saved.frame.maxY < self.app.tabBars.firstMatch.frame.minY
        }
        try Self.exportLayout(app, screen: "Finanzen › Wiederkehrender Posten hinzugefügt")
        saved.tap()
        XCTAssertTrue(title.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(title.value as? String, "Versicherung")
        XCTAssertEqual(cadence.value as? String, "Alle 3 Monate")
    }

    func testForecastAudit() throws {
        openForecastArea("forecast")
        try audit("Finanzen › Prognose")
    }
}

final class FinanceForecastLargeTextUITests: FinanceForecastUITestCase {
    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"]
    }

    func testForecastAuditLargestTextAndDark() throws {
        openForecastArea("forecast")
        try AuditAllowlist.audit(app, screen: "AX5/dark Finanzen › Prognose", for: [.textClipped, .contrast])
    }

    func testGoalEditorKeepsSaveAndCancelReachable() throws {
        openForecastArea("goals")
        let goal = element("financeGoals.goal.Urlaub")
        scrollTo(goal)
        goal.tap()
        let field = app.textFields["financeGoal.title"]
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(field.value as? String, "Urlaub")
        let save = app.buttons["financeGoal.save"]
        let cancel = app.buttons["financeGoal.cancel"]
        XCTAssertTrue(save.isHittable && save.isEnabled && cancel.isHittable)
        XCTAssertGreaterThanOrEqual(save.frame.height, Self.minimumTapTarget)
        XCTAssertFalse(save.frame.intersects(cancel.frame))
        try AuditAllowlist.audit(app, screen: "AX5/dark Finanzen › Sparziel ändern", for: [.textClipped])
        cancel.tap()
        waitUntilGone(field)
    }

    func testGoalsAuditLargestTextAndDark() throws {
        openForecastArea("goals")
        try AuditAllowlist.audit(app, screen: "AX5/dark Finanzen › Sparziele", for: [.textClipped, .contrast])
    }
}
