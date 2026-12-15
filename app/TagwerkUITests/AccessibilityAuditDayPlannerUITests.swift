import XCTest

/// Accessibility audit of the day with the rule-based planner (day planner S3), default size and light: the day before planning, the
/// preview, the sheet of a placement, the sheet of left-out tasks and the day after applying. The AX5/dark variant is in
/// `AccessibilityAuditDayPlannerLargeTextUITests`.
class DayPlannerAuditCase: DayPlannerUITestCase {
    /// At AX5 the plan button can be hittable with its centre under the fixed day controls.
    /// Keep the entire target between those controls and the floating task panel before tapping.
    private func revealForTap(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard target.waitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing day planner control: \(target)", file: file, line: line)
            return false
        }
        let nextDay = app.buttons["Nächster Tag"].firstMatch
        let scopes = app.segmentedControls.firstMatch
        let panel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ohne Uhrzeit")).firstMatch
        let tabBar = app.tabBars.firstMatch
        for step in 0...16 {
            let top = max(nextDay.frame.maxY, scopes.frame.maxY) + 8
            let bottom = min(tabBar.frame.minY, panel.exists ? panel.frame.minY : tabBar.frame.minY) - 8
            let frame = target.frame
            if frame.minY >= top, frame.maxY <= bottom, target.isHittable { return true }
            guard step < 16 else {
                XCTFail("Planner control \(frame) not reachable between \(top) and \(bottom)", file: file, line: line)
                return false
            }
            dragPageSlowly(by: (top + bottom) / 2 - frame.midY)
            waitUntilScreenIsStable()
        }
        return false
    }

    /// The audited screens, one closure per screen; `audit` names the screen.
    func auditSteps(_ audit: (String) throws -> Void) throws {
        openPlannerDay()
        guard revealForTap(planButton) else { return }
        try audit("Planen › Tag, vor dem Planen")
        planTheDay()
        try audit("Planen › Tag, Vorschlag")
        let leftOut = element(AccessibilityID.DayPlanner.leftOut)
        guard revealForTap(leftOut) else { return }
        leftOut.tap()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.leftOutSheet).waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try audit("Planen › Tag, nicht eingeplant")
        tapButton("Fertig")
        waitUntilGone(element(AccessibilityID.DayPlanner.leftOutSheet))
        let review = placement("Code-Review PR 412")
        guard revealForTap(review) else { return }
        review.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.DayPlanner.detailAccept].firstMatch.waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try audit("Planen › Tag, Platzierung")
        tapButton("Schließen")
        waitUntilGone(app.buttons[AccessibilityID.DayPlanner.detailAccept].firstMatch)
        guard revealForTap(applyButton) else { return }
        applyThePlan()
        // Applying collapses the long preview. Return to the confirmation and its undo action.
        guard revealForTap(undoButton) else { return }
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
