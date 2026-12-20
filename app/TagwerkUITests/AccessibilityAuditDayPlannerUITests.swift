import XCTest

/// Accessibility audit of the day with the rule-based planner (day planner S3), default size and light: the day before planning, the
/// preview, the sheet of a placement, the sheet of left-out tasks and the day after applying. The AX5/dark variant is in
/// `AccessibilityAuditDayPlannerLargeTextUITests`.
class DayPlannerAuditCase: DayPlannerUITestCase {
    /// Anchor the regular-size audit to the same part of the grid regardless of the initial scroll offset.
    /// The floating task panel must not bisect the selection button, the clock or a proposed task.
    private func positionPlannerCard(keeping action: XCUIElement) {
        if extraLaunchArguments.contains("accessibility5") {
            clearHourLabels(keeping: action)
            return
        }
        let panel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ohne Uhrzeit")).firstMatch
        let tick = app.staticTexts["08:00"].firstMatch
        guard panel.exists, tick.exists else { return }
        let top = max(app.buttons["Nächster Tag"].firstMatch.frame.maxY, app.segmentedControls.firstMatch.frame.maxY)
        for _ in 0..<6 {
            let frame = action.frame
            // Center the panel edge between the half-hour marker and the next tick.
            let delta = panel.frame.minY - 46 - tick.frame.midY
            let move = min(panel.frame.minY - 16 - frame.maxY, max(top + 16 - frame.minY, delta))
            if abs(move) < 3 { break }
            let previous = tick.frame.midY
            dragPageSlowly(by: move)
            waitUntilScreenIsStable()
            if abs(tick.frame.midY - previous) < 2 { break }
        }
        XCTAssertTrue(action.isHittable, "The planner action is not visible")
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
        positionPlannerCard(keeping: planButton)
        try audit("Planen › Tag, vor dem Planen")
        planTheDay()
        guard revealForTap(applyButton) else { return }
        if !extraLaunchArguments.contains("accessibility5") { positionPlannerCard(keeping: applyButton) }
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
        if extraLaunchArguments.contains("accessibility5") {
            clearHourLabels(keeping: undoButton)
        } else {
            // Anchor the confirmation to the entire capacity card, independently of
            // all-day events and the number of rows between the card and the grid.
            let capacity = element(AccessibilityID.DayPlanner.capacity)
            let top = app.buttons["Nächster Tag"].firstMatch.frame.maxY
            for _ in 0..<5 {
                let delta = top + 24 - capacity.frame.minY
                if abs(delta) < 3 { break }
                dragPageSlowly(by: delta)
                waitUntilScreenIsStable()
            }
            // All-day rows shift the grid independently of the card. Keep a tick at the
            // lower edge of the floating panel from being partially exposed.
            let panel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ohne Uhrzeit")).firstMatch
            if panel.exists {
                let bounds = panel.frame
                for time in ["08:00", "09:00", "10:00", "11:00", "12:00"] {
                    let tick = app.staticTexts[time].firstMatch
                    guard tick.exists else { continue }
                    let frame = tick.frame
                    guard frame.intersects(bounds), frame.maxY > bounds.maxY - 10 else { continue }
                    let delta = max(top + 10 - capacity.frame.minY, bounds.midY - frame.midY)
                    if delta < -3 {
                        dragPageSlowly(by: delta)
                        waitUntilScreenIsStable()
                    }
                    break
                }
            }
            XCTAssertGreaterThanOrEqual(capacity.frame.minY, top)
            XCTAssertTrue(undoButton.isHittable)
        }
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
