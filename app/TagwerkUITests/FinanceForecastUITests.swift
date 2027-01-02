import XCTest

@MainActor
class FinanceForecastUITestCase: FinanceUITestCase {
    override var auditLaunchArguments: [String] {
        if name.contains("testGoalSources") {
            return ["-TagwerkUITestNow", "2026-12-31T09:30", "-TagwerkUITestFinanceGoalSources"]
        }
        if name.contains("PlannedDateNotice") || name.contains("testForecastFilterShowsOnlyCountedItems") {
            return ["-TagwerkUITestNow", "2026-12-31T09:30", "-TagwerkUITestFinanceDateNotices"]
        }
        return AuditAllowlist.fixedClockArguments
    }

    func openForecastArea(_ section: String) {
        openFinance()
        let button = app.buttons["finance.\(section)"]
        scrollTo(button, maxSwipes: 20)
        button.tap()
    }
}

final class FinanceForecastUITests: FinanceForecastUITestCase {
    override var extraLaunchArguments: [String] {
        var arguments = super.extraLaunchArguments
        if name.contains("testRecurringSearchProratesAnnual") {
            arguments.append("-TagwerkUITestRecurringSearch")
        }
        let plannedDateNotice = name.contains("testPlannedDateNoticeForLateItem")
        if plannedDateNotice || name.contains("LargestText") {
            arguments += ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"]
        }
        if plannedDateNotice { arguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"] }
        return arguments
    }

    func testOverviewShowsFreeUntilMonthEndAndNetWorth() {
        openFinance()
        let free = app.staticTexts["financeForecast.freeUntilMonthEnd"]
        XCTAssertTrue(free.fastWaitForExistence(timeout: Self.timeout), "The available amount did not show")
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

    func testRecurringSearchShowsFullGroupTotalAndClears() {
        openForecastArea("recurring")
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        let query = "studio"
        field.typeText(query)
        let salary = app.buttons["financeRecurring.item.Gehalt"]
        waitUntilGone(salary)
        let total = app.staticTexts["financeRecurring.total.expense"]
        XCTAssertTrue(total.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(total.label.hasPrefix("Gesamte Gruppe: Ø 1.024,23"), total.label)
        let matches = app.staticTexts["financeRecurring.matches.expense"]
        XCTAssertTrue(matches.fastWaitForExistence(timeout: Self.timeout))
        eventually("The subtotal should reflect the complete studio query") {
            matches.label.hasPrefix("Treffer: Ø 29,90")
        }
        XCTAssertTrue(app.buttons["financeRecurring.item.Fitnessstudio"].fastWaitForExistence(timeout: Self.timeout))

        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: query.count))
        XCTAssertTrue(salary.fastWaitForExistence(timeout: Self.timeout))
        waitUntilGone(matches)
        XCTAssertTrue(app.staticTexts["financeRecurring.total.income"].label.hasPrefix("Ø 2.450,00"))
    }

    func testRecurringSearchProratesAnnualAndExcludesPausedAndEndedAmounts() {
        openForecastArea("recurring")
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("verein")
        let matches = app.staticTexts["financeRecurring.matches.expense"]
        XCTAssertTrue(matches.fastWaitForExistence(timeout: Self.timeout))
        eventually("Only the annual fee should contribute to the monthly subtotal") {
            matches.label.hasPrefix("Treffer: Ø 10,00")
        }
        let total = app.staticTexts["financeRecurring.total.expense"]
        XCTAssertTrue(total.label.hasPrefix("Gesamte Gruppe: Ø 1.034,23"), total.label)
        for title in ["Verein jährlich", "Verein pausiert", "Verein beendet"] {
            XCTAssertTrue(app.buttons["financeRecurring.item.\(title)"].fastWaitForExistence(timeout: Self.timeout))
        }
    }

    func testCancellationDeadlineOpensItsRecurringItemAtLargestTextSize() {
        openForecastArea("recurring")
        let deadline = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@",
                                                        "financeRecurring.cancellationDeadline.")).firstMatch
        let salary = app.buttons["financeRecurring.item.Gehalt"]
        XCTAssertTrue(salary.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts["Kündigungsfristen in den nächsten 30 Tagen"].exists)
        XCTAssertFalse(deadline.exists)

        dragUntilClearOfBars(salary, towardsTopWhileAbsent: false, what: "Salary row")
        salary.tap()
        let title = app.textFields["financeRecurring.title"]
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        let cancellation = app.switches["financeRecurring.cancellationToggle"].firstMatch
        dragUntilClearOfBars(cancellation, towardsTopWhileAbsent: false, what: "Cancellation deadline switch")
        // The form can expose the row before its trailing control clears the sheet edge.
        waitUntilScreenIsStable()
        let offset = app.frame.midY - cancellation.frame.midY
        if abs(offset) > app.frame.height * 0.15 {
            dragPageSlowly(by: offset)
            waitUntilScreenIsStable()
        }
        XCTAssertEqual(cancellation.label, "Kündigungsfrist")
        XCTAssertEqual(cancellation.value as? String, "0")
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
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(title.value as? String, "Gehalt")
    }

    func testForecastChartAndTableUseTheSameMonths() throws {
        openForecastArea("forecast")
        let chart = element("financeForecast.chart")
        XCTAssertTrue(chart.fastWaitForExistence(timeout: Self.timeout), "The chart is missing")
        XCTAssertTrue(chart.label.contains("Tiefster Monat"), "The chart has no textual summary")
        let margin = text(beginningWith: "Spanne der Schätzung (")
        XCTAssertTrue(margin.fastWaitForExistence(timeout: Self.timeout))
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
        XCTAssertTrue(goal.fastWaitForExistence(timeout: Self.timeout), "The seeded savings goal did not show")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "171,43")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "21,43")).firstMatch.exists)
    }

    func testLinkedGoalDeletionExplainsPaymentAndSupportsCancelAndUndo() {
        openForecastArea("goals")
        let goal = element("financeGoals.goal.Urlaub")
        let prompt = app.alerts["Sparziel löschen?"]
        for action in ["Abbrechen", "Löschen"] {
            XCTAssertTrue(goal.fastWaitForExistence(timeout: Self.timeout))
            goal.swipeLeft()
            app.buttons["Löschen"].firstMatch.tap()
            XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout))
            let message = "1 verknüpfte Zahlung bleibt erhalten. Die Zuordnung zu „Urlaub“ wird entfernt."
            XCTAssertTrue(prompt.staticTexts[message].exists)
            prompt.buttons[action].tap()
            eventually("The confirmation should close") { !prompt.exists }
        }
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(goal.exists)
        undo.tap()
        XCTAssertTrue(goal.fastWaitForExistence(timeout: Self.timeout))
        eventually("The savings rate should contribute to the restored goal") {
            self.app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "21,43")).firstMatch.exists
        }
    }

    func testGoalSourcesShowManualEntryLatestBalanceAndArchivedAccountWithoutBalance() {
        openForecastArea("goals")
        for (title, source) in [
            ("Urlaub", "Manuell erfasst"),
            ("Auto", "Tagesgeld · Stand vom 29. Dezember 2026"),
            ("Rad", "Reserve · archiviert · Noch kein Stand")
        ] {
            let goal = element("financeGoals.goal.\(title)")
            scrollTo(goal)
            XCTAssertTrue(goal.label.contains(source) || goal.staticTexts[source].firstMatch.exists,
                          "Missing source for \(title): \(source)")
        }
    }

    func testGoalPreviewUpdatesBeforeSaveAndCancelDiscardsChanges() {
        openForecastArea("goals")
        let goal = element("financeGoals.goal.Urlaub")
        XCTAssertTrue(goal.fastWaitForExistence(timeout: Self.timeout))
        goal.tap()
        let remaining = app.staticTexts["financeGoal.remaining"]
        let rate = app.staticTexts["financeGoal.rate"]
        XCTAssertTrue(rate.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(rate.label.hasPrefix("171,43"))

        let saved = app.textFields["financeGoal.saved"]
        replaceText(of: saved, with: "500")
        tapButton(AccessibilityID.Common.hideKeyboard)
        eventually("The preview should use the unsaved amount") {
            remaining.label.hasPrefix("700,00") && rate.label.hasPrefix("100,00")
        }
        app.navigationBars["Sparziel ändern"].swipeDown()
        let cancel = app.buttons["financeGoal.cancel"]
        cancel.tap()
        let prompt = app.alerts["Ungesicherte Änderungen verwerfen?"]
        XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout))
        prompt.buttons["Weiter bearbeiten"].firstMatch.tap()
        waitUntilGone(prompt)
        XCTAssertTrue(remaining.label.hasPrefix("700,00"))
        cancel.tap()
        XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout))
        prompt.buttons["Verwerfen"].firstMatch.tap()
        waitUntilGone(saved)
        goal.tap()
        XCTAssertTrue(rate.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(rate.label.hasPrefix("171,43"))

        let target = app.textFields["financeGoal.target"]
        replaceText(of: target, with: "0")
        tapButton(AccessibilityID.Common.hideKeyboard)
        waitUntilGone(rate)
        XCTAssertFalse(remaining.exists)
        XCTAssertFalse(app.buttons["financeGoal.save"].isEnabled)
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
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(field.value as? String, "Laptop")
        let summary = element("financePlanned.summary")
        XCTAssertTrue(summary.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts["financePlanned.dateNotice"].exists)
        let detail = [summary.label, summary.value as? String ?? ""].joined(separator: " ")
        XCTAssertTrue(detail.contains("1.400,00"), "The date and amount should be readable together: \(detail)")
        try AuditAllowlist.audit(app, screen: "Finanzen › Einmalposten ändern", for: [.textClipped])
        app.buttons["financePlanned.cancel"].tap()
        waitUntilGone(field)
        XCTAssertEqual(include.value as? String, "1")
    }

    func testNewPlannedItemProtectsAnInvalidAmountUntilDiscarded() {
        openForecastArea("forecast")
        let add = app.buttons["financeForecast.addItem.toolbar"].firstMatch
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout))
        add.tap()
        let amount = app.textFields["financePlanned.amount"]
        XCTAssertTrue(amount.fastWaitForExistence(timeout: Self.timeout))
        let cancel = app.buttons["financePlanned.cancel"]
        cancel.tap()
        waitUntilGone(amount)

        add.tap()
        XCTAssertTrue(amount.fastWaitForExistence(timeout: Self.timeout))
        amount.tap()
        amount.typeText("12,345")
        XCTAssertTrue(app.staticTexts["Kein gültiger Betrag"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["financePlanned.save"].isEnabled)
        if app.keyboards.firstMatch.exists {
            tapButton("Tastatur ausblenden")
            waitUntilGone(app.keyboards.firstMatch)
        }
        app.navigationBars["Neuer Einmalposten"].swipeDown()
        XCTAssertTrue(amount.exists)
        cancel.tap()
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(amount.value as? String, "12,345")
        cancel.tap()
        tapButton("Verwerfen")
        waitUntilGone(amount)
    }

    func testPlannedItemCanBeExcludedFromTheForecast() {
        openForecastArea("forecast")
        let include = app.switches["financeForecast.include.Laptop"]
        scrollTo(include, maxSwipes: 20)
        XCTAssertEqual(include.value as? String, "1")
        flip(include)
        eventually("The planned item remained included") { include.value as? String == "0" }
    }

    func testForecastFilterShowsOnlyCountedItemsAndUpdatesImmediately() {
        openForecastArea("forecast")
        let filter = app.switches["financeForecast.onlyCountedItems"].firstMatch
        let today = app.buttons["financeForecast.edit.Today Expense"].firstMatch
        let later = app.buttons["financeForecast.edit.Later Expense"].firstMatch
        let empty = app.staticTexts["financeForecast.noCountedItems"].firstMatch
        _ = scrollClearOfTabBar(filter, maxSwipes: 20)
        XCTAssertEqual(filter.value as? String, "0")
        flip(filter)
        eventually("The forecast filter is enabled") { filter.value as? String == "1" }

        for title in ["Laptop", "Urlaub"] {
            let include = app.switches["financeForecast.include.\(title)"].firstMatch
            _ = scrollClearOfTabBar(include)
            XCTAssertEqual(include.value as? String, "1")
            flip(include)
            waitUntilGone(include)
        }
        dragUntilClearOfBars(empty, towardsTopWhileAbsent: true, what: "Empty filtered list")
        XCTAssertFalse(today.exists)
        XCTAssertFalse(later.exists)

        dragUntilClearOfBars(filter, towardsTopWhileAbsent: true, what: "Forecast filter")
        flip(filter)
        waitUntilGone(empty)
        scrollTo(today)
        let laptop = app.switches["financeForecast.include.Laptop"].firstMatch
        scrollTo(laptop)
        XCTAssertEqual(laptop.value as? String, "0")
        scrollTo(later)
    }

    func testPlannedDateNoticeForTodayFollowsTheDraftSwitch() {
        openForecastArea("forecast")
        let edit = app.buttons["financeForecast.edit.Today Expense"].firstMatch
        scrollClearOfTabBar(edit, maxSwipes: 20).tap()
        let include = app.switches["financePlanned.include"].firstMatch
        scrollTo(include)
        XCTAssertEqual(include.value as? String, "1")
        let notice = app.staticTexts["financePlanned.dateNotice"].firstMatch
        let expected = "Die Prognose nimmt an, dass dieser Posten bereits gebucht ist, weil sein Datum heute oder früher liegt."
        XCTAssertTrue(notice.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(notice.label, expected)

        flip(include)
        waitUntilGone(notice)
        XCTAssertEqual(include.value as? String, "0")
        app.buttons["financePlanned.cancel"].tap()
        tapButton("Verwerfen")
        waitUntilGone(include)

        let rowNotice = app.staticTexts["financeForecast.dateNotice.Today Expense"].firstMatch
        _ = scrollClearOfTabBar(rowNotice)
        XCTAssertEqual(rowNotice.label, expected)
        let rowSwitch = app.switches["financeForecast.include.Today Expense"].firstMatch
        XCTAssertEqual(rowSwitch.value as? String, "1")
        flip(rowSwitch)
        waitUntilGone(rowNotice)
        XCTAssertEqual(rowSwitch.value as? String, "0")
    }

    func testPlannedDateNoticeForLateItemIsReadableAtLargestTextSize() throws {
        tab("Plugins")
        scrollTo(entryRow, maxSwipes: 16)
        entryRow.tap()
        XCTAssertTrue(app.navigationBars["Finance"].fastWaitForExistence(timeout: Self.timeout))
        let forecast = app.buttons["finance.forecast"]
        scrollTo(forecast, maxSwipes: 20)
        forecast.tap()

        let edit = app.buttons["financeForecast.edit.Later Expense"].firstMatch
        scrollClearOfTabBar(edit, maxSwipes: 24).tap()
        let notice = app.staticTexts["financePlanned.dateNotice"].firstMatch
        scrollTo(notice, maxSwipes: 12)
        let expected = "The forecast runs through 30 November 2027. This item falls after that date."
        XCTAssertEqual(notice.label, expected)
        try AuditAllowlist.audit(app, screen: "AX5/dark Finance › Edit one-off item", for: [.textClipped])
        app.buttons["financePlanned.cancel"].tap()
        waitUntilGone(notice)

        let rowNotice = app.staticTexts["financeForecast.dateNotice.Later Expense"].firstMatch
        _ = scrollClearOfTabBar(rowNotice)
        XCTAssertEqual(rowNotice.label, expected)
    }

    func testPlannedItemCanReturnToItsOriginalDirectionAtLargestTextSize() {
        openForecastArea("forecast")
        let edit = app.buttons["financeForecast.edit.Laptop"].firstMatch
        scrollClearOfTabBar(edit, maxSwipes: 24).tap()
        let direction = app.buttons["Art"].firstMatch
        scrollTo(direction)
        direction.tap()
        onScreen(label: "Einnahme").tap()
        let cancel = app.buttons["financePlanned.cancel"]
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(direction.value as? String, "Einnahme")

        direction.tap()
        onScreen(label: "Ausgabe").tap()
        cancel.tap()
        waitUntilGone(cancel)
    }

    func testRecurringItemCanBeAdded() throws {
        openForecastArea("recurring")
        let add = app.buttons["financeRecurring.add"]
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout) && add.isHittable)
        add.tap()
        let title = app.textFields["financeRecurring.title"]
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        let adjustment = app.textFields["financeRecurring.adjustment"]
        XCTAssertTrue(adjustment.fastWaitForExistence(timeout: Self.timeout))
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
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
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
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(field.value as? String, "Urlaub")
        let save = app.buttons["financeGoal.save"]
        let cancel = app.buttons["financeGoal.cancel"]
        XCTAssertTrue(save.isHittable && save.isEnabled && cancel.isHittable)
        XCTAssertGreaterThanOrEqual(save.frame.height, Self.minimumTapTarget)
        XCTAssertFalse(save.frame.intersects(cancel.frame))
        try AuditAllowlist.audit(app, screen: "AX5/dark Finanzen › Sparziel ändern", for: [.textClipped])
        replaceText(of: field, with: "Reise")
        cancel.tap()
        let prompt = app.alerts["Ungesicherte Änderungen verwerfen?"]
        XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout))
        prompt.buttons["Weiter bearbeiten"].firstMatch.tap()
        waitUntilGone(prompt)
        XCTAssertEqual(field.value as? String, "Reise")
        replaceText(of: field, with: "Urlaub")
        cancel.tap()
        waitUntilGone(field)
    }

    func testGoalsAuditLargestTextAndDark() throws {
        openForecastArea("goals")
        try AuditAllowlist.audit(app, screen: "AX5/dark Finanzen › Sparziele", for: [.textClipped, .contrast])
    }
}

final class FinancePlannedTemplateUITests: FinanceForecastUITestCase {
    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + ["-TagwerkUITestFinanceTemplate"]
    }

    func testCancellingATemplateDoesNotAddAnItem() {
        openForecastArea("forecast")
        let originals = app.buttons.matching(identifier: "financeForecast.edit.Erstattung")
        let source = originals.firstMatch
        openTemplate(of: source)

        let title = app.textFields["financePlanned.title"]
        XCTAssertEqual(title.value as? String, "Erstattung")
        app.buttons["financePlanned.cancel"].tap()
        waitUntilGone(title)

        XCTAssertTrue(source.isHittable)
        XCTAssertEqual(originals.count, 1, "Opening the template added a second item before saving")
    }

    func testSavingATemplateCreatesASeparateItemWithTheDraftValues() {
        openForecastArea("forecast")
        let source = app.buttons["financeForecast.edit.Erstattung"].firstMatch
        let title = app.textFields["financePlanned.title"]
        let cancel = app.buttons["financePlanned.cancel"]
        let date = app.datePickers.firstMatch.buttons.firstMatch

        scrollClearOfTabBar(source, maxSwipes: 20).tap()
        XCTAssertTrue(date.fastWaitForExistence(timeout: Self.timeout))
        let originalDate = dateReading(date)
        cancel.tap()
        waitUntilGone(title)

        openTemplate(of: source)
        XCTAssertEqual(title.value as? String, "Erstattung")
        let copyDate = dateReading(date)
        XCTAssertTrue(date.isHittable, "The new item's date must be editable")
        XCTAssertNotEqual(copyDate, originalDate)
        assertRefundValues()
        replaceText(of: title, with: "Neue Erstattung")
        app.buttons["financePlanned.save"].tap()
        waitUntilGone(title)

        let copy = app.buttons["financeForecast.edit.Neue Erstattung"].firstMatch
        dragUntilClearOfBars(copy, towardsTopWhileAbsent: true, what: "Saved copy")
        copy.tap()
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(title.value as? String, "Neue Erstattung")
        XCTAssertEqual(dateReading(date), copyDate)
        assertRefundValues()
        cancel.tap()
        waitUntilGone(title)

        scrollClearOfTabBar(source, maxSwipes: 20).tap()
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(title.value as? String, "Erstattung")
        XCTAssertEqual(dateReading(date), originalDate)
        assertRefundValues()
    }

    private func openTemplate(of source: XCUIElement) {
        scrollClearOfTabBar(source, maxSwipes: 20).press(forDuration: 1)
        onScreen(label: "Als Vorlage verwenden").tap()
        XCTAssertTrue(app.navigationBars["Neuer Einmalposten"].fastWaitForExistence(timeout: Self.timeout))
    }

    private func dateReading(_ date: XCUIElement) -> String {
        [date.label, date.value as? String ?? ""].joined(separator: " ")
    }

    private func assertRefundValues(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.buttons["Art"].firstMatch.value as? String, "Einnahme", file: file, line: line)
        XCTAssertEqual(app.textFields["financePlanned.amount"].value as? String, "24,75", file: file, line: line)
        let include = app.switches.matching(NSPredicate(format: "label == %@", "In Prognose einbeziehen")).firstMatch
        XCTAssertEqual(include.value as? String, "0", file: file, line: line)
        XCTAssertEqual(element("financePlanned.note").value as? String, "Beleg aufheben", file: file, line: line)
    }
}
