import XCTest

/// Accessibility audit of the day with the rule-based planner (day planner S3), default size and light: the day before planning, the
/// preview, the sheet of a placement, the sheet of left-out tasks and the day after applying. The AX5/dark variant is in
/// `AccessibilityAuditDayPlannerLargeTextUITests`.
class DayPlannerAuditCase: DayPlannerUITestCase {
    /// The audited screens, one closure per screen; `audit` names the screen.
    func auditSteps(_ audit: (String) throws -> Void) throws {
        openPlannerDay()
        try audit("Planen › Tag, vor dem Planen")
        planTheDay()
        try audit("Planen › Tag, Vorschlag")
        let leftOut = element(AccessibilityID.DayPlanner.leftOut)
        leftOut.tap()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.leftOutSheet).waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try audit("Planen › Tag, nicht eingeplant")
        tapButton("Fertig")
        waitUntilGone(element(AccessibilityID.DayPlanner.leftOutSheet))
        let review = placement("Code-Review PR 412")
        scrollTo(review)
        review.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.DayPlanner.detailAccept].firstMatch.waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try audit("Planen › Tag, Platzierung")
        tapButton("Schließen")
        waitUntilGone(app.buttons[AccessibilityID.DayPlanner.detailAccept].firstMatch)
        applyThePlan()
        try audit("Planen › Tag, angewendet")
    }
}

final class AccessibilityAuditDayPlannerUITests: DayPlannerAuditCase {
    func testAuditDayPlanner() throws {
        try auditSteps { screen in try AuditAllowlist.audit(app, screen: screen, for: .all) }
    }
}

/// AX5 and dark mode: clipped text and contrast (the Dynamic Type check belongs to the default-size run).
final class AccessibilityAuditDayPlannerLargeTextUITests: DayPlannerAuditCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + Self.plannerDayArguments
    }

    func testAuditDayPlannerLargestTextAndDark() throws {
        try auditSteps { screen in try AuditAllowlist.audit(app, screen: "AX5/dark " + screen, for: [.textClipped, .contrast]) }
    }
}
