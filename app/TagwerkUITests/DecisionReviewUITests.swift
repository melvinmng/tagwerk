import XCTest

/// Real entry points with an in-memory store and a fixed device-owner check.
@MainActor
final class DecisionReviewUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let modules = name.contains("OptIn") ? "none" : "decisions,capture"
        var arguments = ["-TagwerkUITestModules", modules, "-TagwerkUITestNow", "2027-01-11T09:30",
                         "-TagwerkUITestLockAuthentication", "succeed,fail,succeed"]
        if name.contains("AX5") { arguments += ["-TagwerkUITestTextSize", "accessibility5"] }
        if name.contains("English") {
            arguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        }
        if name.contains("Morning") || name.contains("Weekly") || name.contains("NotificationTap") {
            arguments.append("-TagwerkUITestDecisionReview")
        }
        if name.contains("Protected") { arguments.append("-TagwerkUITestDecisionLocked") }
        if name.contains("NotificationTap") { arguments.append("-TagwerkUITestDecisionTap") }
        if name.contains("Finance") { arguments.append("-TagwerkUITestFinance") }
        return arguments
    }

    private func openModule() {
        tab("Plugins")
        tapRow("plugins.decisions")
        dragUntilClearOfBars(app.buttons["decision.create"].firstMatch, towardsTopWhileAbsent: false, what: "New decision")
    }

    private func tapRow(_ id: String) {
        let button = app.buttons[id].firstMatch
        dragUntilClearOfBars(button, towardsTopWhileAbsent: false, what: id)
        button.tap()
    }

    private func enter(_ id: String, _ value: String) {
        let field = app.descendants(matching: .any)[id].firstMatch
        dragUntilClearOfBars(field, towardsTopWhileAbsent: false, what: id)
        typeIn(id, text: value)
        eventually("Input was not retained") { field.value as? String == value }
        app.navigationBars["Entscheidungen"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitUntilGone(app.keyboards.firstMatch)
    }

    func testOptInThroughModuleSettingsThenCreateReviewAndReadHistory() {
        tab("Plugins")
        XCTAssertFalse(app.buttons["plugins.decisions"].exists)
        tapRow("plugins.manageModules")
        let toggle = app.switches["settings.module.decisions"].firstMatch
        dragUntilClearOfBars(toggle, towardsTopWhileAbsent: false, what: "Decision module switch")
        XCTAssertEqual(toggle.value as? String, "0")
        tapSettingsSwitch(toggle)
        eventually("The module remained off") { toggle.value as? String == "1" }
        openModule()
        tapRow("decision.create")
        enter("decision.question", "Testweg")
        enter("decision.option.0", "Fluss")
        enter("decision.option.1", "Berg")
        tapRow("decision.choose.1")
        XCTAssertTrue(app.buttons["decision.choose.1"].firstMatch.isSelected)
        enter("decision.assumptions", "Trocken")
        enter("decision.prediction", "Pünktlich")
        tapRow("decision.today")
        tapRow("decision.save")

        let due = app.buttons["decision.due"].firstMatch
        XCTAssertTrue(due.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(due.label.contains("Testweg"))
        XCTAssertFalse(app.buttons["decision.example"].exists)
        tapRow("decision.due")
        tapRow("decision.review")
        tapRow("decision.miss")
        enter("decision.result", "Regen")
        enter("decision.lessons", "Puffer einplanen")
        tapRow("decision.finish")
        let history = app.buttons["decision.history"].firstMatch
        XCTAssertTrue(history.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(history.label.contains("Geprüft"))
        XCTAssertFalse(due.exists)
        tapRow("decision.history")
        let result = app.staticTexts["decision.savedResult"].firstMatch
        scrollTo(result)
        XCTAssertEqual(result.label, "Regen")
        let lessons = app.staticTexts["decision.savedLessons"].firstMatch
        scrollTo(lessons)
        XCTAssertEqual(lessons.label, "Puffer einplanen")
        XCTAssertFalse(app.buttons["decision.review"].exists)
        tapRow("decision.delete")
        tapButton("Endgültig löschen")
        XCTAssertTrue(app.buttons["decision.example"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testEmptyExampleIsCollapsedAndDoesNotCreateACard() throws {
        openModule()
        XCTAssertFalse(app.staticTexts["Rad oder Bus?"].exists)
        XCTAssertFalse(app.staticTexts["Kalibrierung"].exists)
        try Self.exportLayout(app, screen: "Decisions › Empty history")
        tapRow("decision.example")
        let result = app.staticTexts["Rückblick am Freitag"].firstMatch
        scrollTo(result)
        XCTAssertTrue(result.exists)
        try AuditAllowlist.audit(app, screen: "Decision example", for: [.textClipped])
        XCTAssertFalse(app.buttons["decision.history"].exists)
    }

    func testBackgroundAndFailedUnlockConcealDraftUntilSuccessfulCheck() {
        openModule()
        tapSettingsSwitch(app.switches["decision.protection"].firstMatch)
        XCTAssertTrue(app.buttons["decision.lock"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapRow("decision.create")
        enter("decision.question", "Testgeheimnis")
        XCUIDevice.shared.press(.home)
        app.activate()
        let unlock = app.buttons["decision.unlock"].firstMatch
        XCTAssertTrue(unlock.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.descendants(matching: .any)["decision.question"].firstMatch.exists)
        XCTAssertFalse(app.debugDescription.contains("Testgeheimnis"))
        unlock.tap()
        tapButton("OK")
        XCTAssertTrue(unlock.exists)
        XCTAssertFalse(app.debugDescription.contains("Testgeheimnis"))
        unlock.tap()
        let field = app.descendants(matching: .any)["decision.question"].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(field.value as? String, "Testgeheimnis")
        tapButton("decision.lock")
        XCTAssertTrue(unlock.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(field.exists)
        XCTAssertFalse(app.buttons["decision.example"].exists)
    }

    func testFinanceSelectionNeverUsesSavedNamesOrAmounts() {
        openModule()
        tapRow("decision.create")
        tapRow("decision.unlockFinance")
        onScreen(label: "Finanzrechnung").tap()
        let loan = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Darlehen")).firstMatch
        scrollTo(loan, maxSwipes: 16)
        XCTAssertFalse(app.debugDescription.contains("ETF 200"))
        XCTAssertFalse(app.debugDescription.contains("Wohnung"))
        loan.tap()
        eventually("The loan reference was not selected") { loan.isSelected }
    }

    func testEnglishBackupCoverageAtAX5() throws {
        tab("Settings")
        for title in ["Data backup", "What is backed up?"] {
            let row = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: title)
            row.tap()
            XCTAssertTrue(app.navigationBars[title].fastWaitForExistence(timeout: Self.timeout))
        }
        let coverage = app.descendants(matching: .any)["backup.decisions"].firstMatch
        dragUpUntilHittable(coverage)
        XCTAssertTrue(coverage.isHittable)
        XCTAssertEqual(coverage.label, "Decisions, reviews and the module setting are backed up only with a backup password.")
        try AuditAllowlist.audit(app, screen: "Decision backup AX5", for: [.textClipped, .elementDetection])
    }

    func testEnglishStorageDisclosureDescribesBothDestinations() {
        openModule()
        let disclosure = app.staticTexts["decision.storage"].firstMatch
        dragUntilClearOfBars(disclosure, towardsTopWhileAbsent: false, what: "Storage disclosure")
        XCTAssertTrue(disclosure.label.contains("iCloud sync"))
        XCTAssertTrue(disclosure.label.contains("backup password"))
    }

    func testEnglishEntryAndEditorAtAX5() throws {
        openModule()
        let create = app.buttons["decision.create"].firstMatch
        XCTAssertEqual(create.label, "New decision")
        XCTAssertGreaterThanOrEqual(create.frame.height, Self.minimumTapTarget)
        try AuditAllowlist.audit(app, screen: "Decision history AX5", for: [.textClipped, .elementDetection])
        create.tap()
        let question = app.descendants(matching: .any)["decision.question"].firstMatch
        XCTAssertTrue(question.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.navigationBars["Decisions"].exists)
        try AuditAllowlist.audit(app, screen: "Decision editor AX5", for: [.textClipped, .elementDetection])
        let save = app.buttons["decision.save"].firstMatch
        scrollTo(save, maxSwipes: 32)
        XCTAssertEqual(save.label, "Save decision")
        XCTAssertFalse(save.isEnabled)
    }

    private func assertConcealed() {
        XCTAssertFalse(app.buttons["decision.reviewCard"].firstMatch.exists)
        XCTAssertFalse(app.buttons["decision.due"].firstMatch.exists)
        XCTAssertFalse(app.debugDescription.contains("Testweg?"))
        XCTAssertFalse(app.debugDescription.contains("Testprognose"))
    }

    private func openMorning() {
        tab("Erfassen")
        captureButton("Tagesstart").tap()
        XCTAssertTrue(app.navigationBars["Tagesstart"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testMorningOpensDueCardAndProvidesReviewAction() {
        openMorning()
        let row = app.buttons["decision.reviewCard"].firstMatch
        scrollTo(row)
        XCTAssertTrue(row.label.contains("Testweg?"))
        XCTAssertTrue(row.label.contains("Wiedervorlage"))
        row.tap()
        XCTAssertTrue(app.staticTexts["Testweg?"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapRow("decision.review")
        XCTAssertTrue(app.buttons["decision.hit"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testProtectedMorningShowsOnlyNeutralEntranceAtAX5() throws {
        openMorning()
        let row = app.buttons["decision.protectedEntry"].firstMatch
        dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: "Protected decisions")
        XCTAssertEqual(row.label, "Entscheidungen öffnen")
        XCTAssertGreaterThanOrEqual(row.frame.height, Self.minimumTapTarget)
        try AuditAllowlist.audit(app, screen: "Protected morning AX5", for: [.textClipped, .elementDetection])
        assertConcealed()
        row.tap()
        XCTAssertTrue(app.buttons["decision.unlock"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        assertConcealed()
    }

    func testEnglishWeeklyReviewAtAX5OpensTheCard() throws {
        tab("Log")
        onScreen(label: "Weekly review", matching: true).tap()
        XCTAssertTrue(app.navigationBars["Weekly review"].fastWaitForExistence(timeout: Self.timeout))
        let row = app.buttons["decision.reviewCard"].firstMatch
        dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: "Decision review")
        XCTAssertTrue(row.label.contains("Testweg?"))
        XCTAssertTrue(row.label.contains("Review due on"))
        XCTAssertGreaterThanOrEqual(row.frame.height, Self.minimumTapTarget)
        try AuditAllowlist.audit(app, screen: "Weekly decisions AX5", for: [.textClipped, .elementDetection])
        row.tap()
        XCTAssertTrue(app.navigationBars["Decisions"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Testweg?"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testProtectedWeeklyReviewHidesContentAndOpensTheLock() {
        tab("Erfassen")
        onScreen(label: "Wochenrückblick", matching: true).tap()
        XCTAssertTrue(app.navigationBars["Wochenrückblick"].fastWaitForExistence(timeout: Self.timeout))
        let row = app.buttons["decision.protectedEntry"].firstMatch
        scrollTo(row)
        XCTAssertEqual(row.label, "Entscheidungen öffnen")
        assertConcealed()
        row.tap()
        XCTAssertTrue(app.buttons["decision.unlock"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        assertConcealed()
    }

    func testProtectedNotificationTapRequiresUnlockAndDoesNotEnableReminders() {
        let unlock = app.buttons["decision.unlock"].firstMatch
        XCTAssertTrue(unlock.fastWaitForExistence(timeout: Self.timeout))
        assertConcealed()
        unlock.tap()
        let due = app.buttons["decision.due"].firstMatch
        XCTAssertTrue(due.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(due.label.contains("Testweg?"))
        let toggle = app.switches["decision.notifications"].firstMatch
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "0")
    }

    func testEmptyHistoryOffersAnIndependentNotificationSwitchAtAX5() throws {
        openModule()
        let toggle = app.switches["decision.notifications"].firstMatch
        dragUntilClearOfBars(toggle, towardsTopWhileAbsent: false, what: "Review reminders")
        XCTAssertEqual(toggle.value as? String, "0")
        try AuditAllowlist.audit(app, screen: "Decision reminders AX5", for: [.textClipped, .elementDetection])
        tapSettingsSwitch(toggle)
        eventually("Review reminders stayed off") { toggle.value as? String == "1" }
        tapSettingsSwitch(toggle)
        eventually("Review reminders stayed on") { toggle.value as? String == "0" }
    }

    func testNotificationTapWhenOffRequiresExplicitOptIn() {
        let toggle = app.switches["settings.module.decisions"].firstMatch
        dragUntilClearOfBars(toggle, towardsTopWhileAbsent: false, what: "Disabled decisions")
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.buttons["decision.create"].exists)
        assertConcealed()
    }

    func testReminderFromSelectedListIsAvailableInTheEditor() {
        openModule()
        tapRow("decision.create")
        let tasks = app.buttons["Aufgabe"].firstMatch
        scrollTo(tasks, maxSwipes: 16)
        tasks.tap()
        let reminder = app.buttons["Erinnerungen · Pretest vorbereiten"].firstMatch
        scrollTo(reminder, maxSwipes: 16)
        reminder.tap()
        eventually("Reminder selection is missing") { reminder.isSelected }
    }
}
