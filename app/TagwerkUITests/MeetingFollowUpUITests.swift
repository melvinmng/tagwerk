import XCTest

/// The planner fixture supplies a read-only invitation and an isolated local task list.
final class MeetingFollowUpUITests: DayPlannerUITestCase {
    override var extraLaunchArguments: [String] {
        let language = name.contains("English") ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"] : []
        let contacts = name.contains("Namesakes") ? ["-TagwerkUITestMeetingNamesakes"] : []
        return Self.plannerDayArguments + ["-TagwerkUITestMeetingPreparation", "-TagwerkUITestTextSize", "accessibility5"] + language + contacts
    }

    private func openFollowUp(english: Bool) throws {
        openPlannerDay(english: english)
        let event = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Team-Jour-fixe")).firstMatch
        guard revealInDayView(event, english: english) else { return }
        // At AX5 the event's trailing focus control can cover the midpoint.
        event.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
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

    func testEnglishNamesakesAtLargestTextSize() throws { try approveNamesake(english: true) }

    func testGermanNamesakesAtLargestTextSize() throws { try approveNamesake(english: false) }

    private func approveNamesake(english: Bool) throws {
        try openFollowUp(english: english)
        let contact = element(AccessibilityID.Meeting.contact)
        scrollTo(contact)
        XCTAssertEqual(contact.label, english ? "Log a meeting with" : "Als getroffen eintragen")
        XCTAssertEqual(contact.value as? String, english ? "No one" : "Niemand")
        XCTAssertGreaterThanOrEqual(contact.frame.height, Self.minimumTapTarget)
        contact.tap()
        let first = app.buttons[english ? "Jo Winter · Close friends" : "Jo Winter · Enge Freunde"].firstMatch
        let selected = english ? "Jo Winter · Friends" : "Jo Winter · Freunde"
        let second = app.buttons[selected].firstMatch
        XCTAssertTrue(first.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(second.fastWaitForExistence(timeout: Self.timeout))
        second.tap()
        eventually("The selected contact must include the circle") { contact.value as? String == selected }
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Plan › Meeting contact", for: [.textClipped, .sufficientElementDescription])
        let confirm = element(AccessibilityID.Meeting.confirm)
        scrollTo(confirm)
        confirm.tap()
        XCTAssertTrue(element(AccessibilityID.Meeting.completed).fastWaitForExistence(timeout: Self.timeout))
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
        dragUntilClearOfBars(wait, towardsTopWhileAbsent: false, what: "Waiting switch")
        enableSwitchByDragging(wait)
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
