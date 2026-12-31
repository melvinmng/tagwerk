import XCTest

/// Use the in-memory store and a fixed device-owner check.
@MainActor
final class DecisionReviewUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let modules = name.contains("OptIn") ? "none" : "decisions"
        var arguments = ["-TagwerkUITestModules", modules, "-TagwerkUITestNow", "2027-01-11T09:30",
                         "-TagwerkUITestLockAuthentication", "succeed,fail,succeed"]
        if name.contains("English") {
            arguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestTextSize", "accessibility5"]
        }
        if name.contains("Finance") { arguments.append("-TagwerkUITestFinance") }
        return arguments
    }

    private func openModule() {
        tab("Plugins")
        tapRow("plugins.decisions")
        XCTAssertTrue(app.buttons["decision.create"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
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
        XCTAssertTrue(app.staticTexts["Noch keine Entscheidungen"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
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
}
