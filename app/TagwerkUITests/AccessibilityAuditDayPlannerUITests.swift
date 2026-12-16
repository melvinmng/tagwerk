import XCTest

/// Accessibility audit of the day with the rule-based planner (day planner S3), default size and light: the day before planning, the
/// preview, the sheet of a placement, the sheet of left-out tasks and the day after applying. The AX5/dark variant is in
/// `AccessibilityAuditDayPlannerLargeTextUITests`.
class DayPlannerAuditCase: DayPlannerUITestCase {
    /// At AX5 the plan button can be hittable with its centre under the fixed day controls.
    /// Keep the entire target between those controls and the floating task panel before tapping.
    private func revealForTap(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let nextDay = app.buttons["Nächster Tag"].firstMatch
        let scopes = app.segmentedControls.firstMatch
        let panel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ohne Uhrzeit")).firstMatch
        let tabBar = app.tabBars.firstMatch
        return reveal(target, file: file, line: line) {
            let top = max(nextDay.frame.maxY, scopes.frame.maxY)
            let bottom = min(tabBar.frame.minY, panel.exists ? panel.frame.minY : tabBar.frame.minY)
            return (top, bottom)
        }
    }

    /// The accessibility frame may include text behind a fixed bar. Audit the entire control after scrolling it into view.
    private func reveal(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line,
                        bounds: () -> (CGFloat, CGFloat)) -> Bool {
        guard target.waitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing day planner control: \(target)", file: file, line: line)
            return false
        }
        for step in 0...16 {
            let (upperEdge, lowerEdge) = bounds()
            let top = upperEdge + 8
            let bottom = lowerEdge - 8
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

    /// The floating task panel covers the grid below the card. Bring any obscured hour
    /// above the panel before measuring its contrast, keeping the planner action in view.
    private func clearHourLabel(_ time: String, keeping action: XCUIElement) {
        let hour = app.staticTexts.matching(NSPredicate(format: "label == %@", time)).firstMatch
        let panel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ohne Uhrzeit")).firstMatch
        guard hour.exists, panel.exists else { return }
        let edge = panel.frame.minY
        let frame = hour.frame
        guard frame.maxY > edge, frame.minY < panel.frame.maxY else { return }
        let delta = edge - frame.maxY - 8
        guard action.frame.minY + delta > app.buttons["Nächster Tag"].firstMatch.frame.maxY + 8 else { return }
        dragPageSlowly(by: delta)
        waitUntilScreenIsStable()
        XCTAssertTrue(action.isHittable, "The planner action is no longer visible")
    }

    /// The audited screens, one closure per screen; `audit` names the screen.
    func auditSteps(_ audit: (String) throws -> Void) throws {
        openPlannerDay()
        guard revealForTap(planButton) else { return }
        clearHourLabel("10:00", keeping: planButton)
        try audit("Planen › Tag, vor dem Planen")
        planTheDay()
        try audit("Planen › Tag, Vorschlag")
        let leftOut = element(AccessibilityID.DayPlanner.leftOut)
        guard revealForTap(leftOut) else { return }
        leftOut.tap()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.leftOutSheet).waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        let navigation = app.navigationBars["Nicht eingeplant"].firstMatch
        let done = app.buttons["Fertig"].firstMatch
        let postpone = app.buttons[AccessibilityID.DayPlanner.postpone].firstMatch
        guard navigation.waitForExistence(timeout: Self.timeout), done.waitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing navigation or dismissal control in the left-out tasks sheet")
            return
        }
        guard reveal(postpone, bounds: { (navigation.frame.maxY, done.frame.minY) }) else { return }
        XCTAssertTrue(done.isHittable)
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
        clearHourLabel("09:00", keeping: undoButton)
        clearHourLabel("10:00", keeping: undoButton)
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
