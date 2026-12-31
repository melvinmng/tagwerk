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
        XCTAssertTrue(element("financeTasks.balanceCreated").fastWaitForExistence(timeout: Self.timeout))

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
        XCTAssertTrue(app.staticTexts["Kündigungsaufgabe angelegt"].fastWaitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Finanzen › Kündigung als Aufgabe")

        app.buttons["Abbrechen"].firstMatch.tap()
        waitUntilGone(app.buttons["financeRecurring.cancelTask"])
        tab("Aufgaben")
        let row = element(AccessibilityID.Tasks.row("Fitnessstudio kündigen"))
        scrollTo(row, maxSwipes: 24)
        XCTAssertTrue(row.exists)
    }

    func testRenamingRequiresSavingBeforeCreatingTheCancellationTask() {
        openRecurringItem()
        let title = app.textFields["financeRecurring.title"]
        eventually("The saved title did not load") { title.exists && title.value as? String == "Fitnessstudio" }
        replaceText(of: title, with: "Sportverein")
        // The default drag starts inside the software keyboard on compact displays.
        title.typeText("\n")
        waitUntilGone(app.keyboards.firstMatch)
        XCTAssertEqual(title.value as? String, "Sportverein")
        let prompt = element("financeRecurring.cancelTaskSaveFirst")
        scrollTo(prompt, maxSwipes: 20)
        let create = app.buttons["financeRecurring.cancelTask"]
        XCTAssertFalse(create.exists)

        let save = app.buttons["financeRecurring.save"]
        save.tap()
        waitUntilGone(save)
        let renamed = app.buttons["financeRecurring.item.Sportverein"]
        dragUntilClearOfBars(renamed, towardsTopWhileAbsent: false, what: "Renamed recurring item")
        renamed.tap()
        scrollTo(create, maxSwipes: 20)
        XCTAssertFalse(prompt.exists)
        create.tap()
        XCTAssertTrue(app.staticTexts["Kündigungsaufgabe angelegt"].fastWaitForExistence(timeout: Self.timeout))
        app.buttons["financeRecurring.cancel"].tap()
        waitUntilGone(save)
        tab("Aufgaben")
        scrollTo(element(AccessibilityID.Tasks.row("Sportverein kündigen")), maxSwipes: 24)
        XCTAssertFalse(element(AccessibilityID.Tasks.row("Fitnessstudio kündigen")).exists)
    }

    func testRemovingTheCancellationDeadlineHidesCreationImmediately() {
        openRecurringItem()
        let deadline = app.switches["Kündigungsfrist"].firstMatch
        scrollTo(deadline, maxSwipes: 20)
        tapSettingsSwitch(deadline)
        eventually("The deadline is still enabled") { deadline.value as? String == "0" }
        scrollTo(app.switches["Pausieren"].firstMatch, maxSwipes: 20)
        dragPage(towardsTop: false)
        XCTAssertFalse(app.buttons["financeRecurring.cancelTask"].exists)
        XCTAssertFalse(element("financeRecurring.cancelTaskSaveFirst").exists)
    }

    func testDisablingTheCancellationOfferHidesTheButton() {
        let setting = app.switches["financeTasks.offerCancellation"]
        dragUntilClearOfBars(setting, towardsTopWhileAbsent: false, what: "Cancellation task switch")
        setSwitchByDragging(setting, to: false)
        openRecurringItem()
        XCTAssertTrue(app.textFields["financeRecurring.title"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["financeRecurring.cancelTask"].exists)
    }

    func testBalanceTaskOpensTheBalancesSheetWhenCompleted() throws {
        completeBalanceTaskFromSettings()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.balancesSave].fastWaitForExistence(timeout: Self.timeout),
                      "The balance sheet did not open")
        try Self.exportLayout(app, screen: "Finanzen › Kontostände")
    }

    func testBalanceTaskWithLockStaysOnTheLockScreenAfterDenial() throws {
        completeBalanceTaskFromSettings()
        XCTAssertTrue(app.buttons[AccessibilityID.Finance.unlock].fastWaitForExistence(timeout: Self.timeout))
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
