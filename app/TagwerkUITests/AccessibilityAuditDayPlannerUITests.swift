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

    /// Place the last exposed hour above the panel. An eight-point gap left the next
    /// hour straddling its bottom edge, so center the next tick behind the opaque panel.
    private func clearHourLabels(keeping action: XCUIElement) {
        let panel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ohne Uhrzeit")).firstMatch
        guard panel.exists else { return }
        let bounds = panel.frame
        // The demo starts at 08:30. Read each nearby grid frame once, before scrolling.
        var previous: CGRect?
        var target: (hour: XCUIElement, delta: CGFloat)?
        for time in ["08:00", "09:00", "10:00", "11:00", "12:00"] {
            let hour = app.staticTexts[time].firstMatch
            guard hour.exists else { continue }
            let frame = hour.frame
            if frame.intersects(bounds), let previous {
                let spacing = frame.midY - previous.midY
                target = (hour, bounds.midY - spacing - frame.midY)
                break
            }
            previous = frame
        }
        guard let (hour, delta) = target else { return }
        let top = max(app.buttons["Nächster Tag"].firstMatch.frame.maxY, app.segmentedControls.firstMatch.frame.maxY)
        guard action.frame.minY + delta > top + 8 else { return }
        dragPageSlowly(by: delta)
        waitUntilScreenIsStable()
        XCTAssertLessThanOrEqual(hour.frame.maxY, bounds.minY, "The task panel covers the audited hour")
        XCTAssertTrue(action.isHittable, "The planner action is no longer visible")
    }

    /// The audited screens, one closure per screen; `audit` names the screen.
    func auditSteps(_ audit: (String) throws -> Void) throws {
        openPlannerDay()
        guard revealForTap(planButton) else { return }
        clearHourLabels(keeping: planButton)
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
        clearHourLabels(keeping: undoButton)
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
