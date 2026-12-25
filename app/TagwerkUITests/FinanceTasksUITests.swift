import XCTest

final class FinanceTasksUITests: FinanceUITestCase {
    override var screenArguments: [String] {
        name.contains("BalanceTask") || name.contains("Settings") || name.contains("DisablingTheCancellationOffer")
            ? ["-TagwerkUITestScreen", "settings.finance"] : []
    }

    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + (name.contains("WithLock") ? ["-TagwerkUITestLockAuthentication", "fail"] : [])
    }

    private func openRecurringItem() {
        openFinance()
        let recurring = app.buttons["finance.recurring"]
        scrollTo(recurring, maxSwipes: 20)
        recurring.tap()
        let gym = app.buttons["financeRecurring.item.Fitnessstudio"]
        scrollTo(gym, maxSwipes: 20)
        gym.tap()
    }

    private func completeBalanceTaskFromSettings() {
        let create = app.buttons["financeTasks.createBalance"]
        scrollTo(create, maxSwipes: 20)
        create.tap()
        XCTAssertTrue(element("financeTasks.balanceCreated").waitForExistence(timeout: Self.timeout))

        tab("Aufgaben")
        let row = element(AccessibilityID.Tasks.row("Kontostände eintragen"))
        scrollTo(row, maxSwipes: 24)
        row.swipeRight()
        tapButton("Erledigt")
    }

    func testCancellationAppearsAsALocalTask() throws {
        openRecurringItem()
        let create = app.buttons["financeRecurring.cancelTask"]
        scrollTo(create, maxSwipes: 20)
        create.tap()
        XCTAssertTrue(app.staticTexts["Kündigungsaufgabe angelegt"].waitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Finanzen › Kündigung als Aufgabe")

        app.buttons["Abbrechen"].firstMatch.tap()
        waitUntilGone(app.buttons["financeRecurring.cancelTask"])
        tab("Aufgaben")
        let row = element(AccessibilityID.Tasks.row("Fitnessstudio kündigen"))
        scrollTo(row, maxSwipes: 24)
        XCTAssertTrue(row.exists)
    }

    func testDisablingTheCancellationOfferHidesTheButton() {
        let setting = app.switches["financeTasks.offerCancellation"]
        dragUntilClearOfBars(setting, towardsTopWhileAbsent: false, what: "Cancellation task switch")
        tapSettingsSwitch(setting)
        eventually("The cancellation offer stayed on") { setting.value as? String == "0" }
        openRecurringItem()
        XCTAssertTrue(app.textFields["financeRecurring.title"].waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["financeRecurring.cancelTask"].exists)
    }

    func testBalanceTaskOpensTheBalancesSheetWhenCompleted() throws {
        completeBalanceTaskFromSettings()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.balancesSave].waitForExistence(timeout: Self.timeout),
                      "The balance sheet did not open")
        try Self.exportLayout(app, screen: "Finanzen › Kontostände")
    }

    func testBalanceTaskWithLockStaysOnTheLockScreenAfterDenial() throws {
        completeBalanceTaskFromSettings()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.unlock].waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons[AccessibilityID.Finance.balancesSave].waitForExistence(timeout: 2))
        try Self.exportLayout(app, screen: "Finanzen › Gesperrte Kontostände")
    }

    func testFinanceTasksSettingsAudit() throws {
        let setting = app.switches["financeTasks.offerBalance"]
        scrollTo(setting, maxSwipes: 20)
        waitUntilScreenIsStable()
        scrollPageClearOfBarEdges()
        try audit("Einstellungen › Finanzen › Aufgaben")
    }
}
