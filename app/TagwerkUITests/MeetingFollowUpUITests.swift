import XCTest

/// The planner fixture supplies a read-only invitation and an isolated local task list.
final class MeetingFollowUpUITests: DayPlannerUITestCase {
    override var extraLaunchArguments: [String] {
        let language = name.contains("English") ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"] : []
        return Self.plannerDayArguments + ["-TagwerkUITestMeetingPreparation", "-TagwerkUITestTextSize", "accessibility5"] + language
    }

    private func openFollowUp(english: Bool) throws {
        openPlannerDay(english: english)
        let event = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Team-Jour-fixe")).firstMatch
        guard revealInDayView(event, english: english) else { return }
        event.tap()
        XCTAssertTrue(app.staticTexts["entry.title"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        let followUp = element(AccessibilityID.Meeting.followUp)
        scrollTo(followUp)
        XCTAssertEqual(followUp.label, english ? "Follow up" : "Nachbereiten")
        XCTAssertGreaterThanOrEqual(followUp.frame.height, Self.minimumTapTarget)
        followUp.tap()
        let field = element(AccessibilityID.Meeting.decisions)
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(field.label, english ? "Decisions" : "Entscheidungen")
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Plan › Meeting follow-up", for: [.textClipped, .sufficientElementDescription])
    }

    func testEnglishDecisionsOnlyAtLargestTextSize() throws {
        try openFollowUp(english: true)
        let field = element(AccessibilityID.Meeting.decisions)
        field.tap()
        field.typeText("Choose option B")
        let keyboard = element(AccessibilityID.Common.hideKeyboard)
        if keyboard.exists && keyboard.isHittable { keyboard.tap() }
        let confirm = element(AccessibilityID.Meeting.confirm)
        scrollTo(confirm)
        XCTAssertEqual(confirm.label, "Finish locally")
        XCTAssertGreaterThanOrEqual(confirm.frame.height, Self.minimumTapTarget)
        confirm.tap()
        let completed = element(AccessibilityID.Meeting.completed)
        XCTAssertTrue(completed.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(completed.label, "Completed locally")
        XCTAssertFalse(confirm.exists)
        XCTAssertFalse(field.exists)
    }

    func testGermanLocalActionWithFollowUpDay() throws {
        try openFollowUp(english: false)
        let action = element(AccessibilityID.Meeting.addAction)
        scrollTo(action)
        action.tap()
        let field = element(AccessibilityID.Meeting.actionTitle)
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        let wait = app.switches[AccessibilityID.Meeting.waiting].firstMatch
        scrollTo(wait)
        tapSettingsSwitch(wait)
        let date = element(AccessibilityID.Meeting.followUpDate)
        scrollTo(date)
        XCTAssertTrue(date.label.contains("Nachfassen am"))
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Plan › Waiting action", for: [.textClipped, .sufficientElementDescription])
        dragUntilClearOfBars(field, towardsTopWhileAbsent: true, what: "Action title")
        field.tap()
        field.typeText("Budget klären")
        let add = element(AccessibilityID.Meeting.addDraft)
        eventually("The draft is not ready") { add.isHittable && add.isEnabled }
        add.tap()
        waitUntilGone(add)
        let confirm = element(AccessibilityID.Meeting.confirm)
        scrollTo(confirm)
        XCTAssertEqual(confirm.label, "Lokal abschließen")
        confirm.tap()
        XCTAssertTrue(element(AccessibilityID.Meeting.completed).fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(confirm.exists)
    }
}
