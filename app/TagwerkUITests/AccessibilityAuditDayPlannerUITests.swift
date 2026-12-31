import XCTest

/// Accessibility audit of the day with the rule-based planner (day planner S3), default size and light: the day before planning, the
/// preview, the sheet of a placement, the sheet of left-out tasks and the day after applying. The AX5/dark variant is in
/// `AccessibilityAuditDayPlannerLargeTextUITests`.
class DayPlannerAuditCase: DayPlannerUITestCase {
    /// With extra all-day events, the first hours can be outside the scroll view
    /// while the planner controls are visible. Measure their actual pixels too.
    private func auditMorningGrid() throws {
        let panel = app.buttons["planning.day.untimed"].firstMatch
        let grid = app.scrollViews.containing(.button, identifier: AccessibilityID.DayPlanner.capacity).firstMatch
        let early = app.staticTexts["01:00"].firstMatch
        let first = app.staticTexts["08:00"].firstMatch
        let now = app.staticTexts["Jetzt, 08:30"].firstMatch
        let next = app.staticTexts["09:00"].firstMatch
        let proposal = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", AccessibilityID.DayPlanner.block(""), "09:00"
        )).firstMatch
        guard panel.exists, grid.exists, early.exists, first.exists, proposal.exists else {
            return XCTFail("Missing morning grid or task panel")
        }
        let navigation = app.navigationBars.firstMatch
        let controls = max(app.buttons["Nächster Tag"].firstMatch.frame.maxY, app.buttons["Tag"].firstMatch.frame.maxY)
        let top = max(controls, grid.frame.minY)
        let bottom = min(panel.frame.minY, grid.frame.maxY)
        // A fixed offset from 08:00 cut the 01:00 label at the top of the full-day grid.
        // Share the available clearance between that label and the end of the 09:00 block.
        // On shorter screens, leave the block visible even if the early hour does not fit.
        let clearance = bottom - top - (proposal.frame.maxY - early.frame.minY)
        let fitsEarlyHour = clearance >= 12 // Allow for the four-point tolerance of dragPage at each edge.
        let inset = fitsEarlyHour ? min(8, clearance / 2) : 8
        let target = bottom - inset - proposal.frame.height
        dragPage(toPlace: proposal, atTopBelowNavigationBar: target - navigation.frame.maxY)
        var items = [first, now, next, proposal]
        if fitsEarlyHour { items.append(early) }
        for item in items {
            guard item.exists else { return XCTFail("Missing time or planned task") }
            XCTAssertGreaterThan(item.frame.minY, top)
            XCTAssertLessThan(item.frame.maxY, bottom)
        }
        XCTAssertTrue(proposal.isHittable)
        try AuditAllowlist.audit(app, screen: "Planen › Tag, Vorschlag im Ablauf", for: [.contrast])
    }

    /// Anchor the regular-size audit to the same part of the grid regardless of the initial scroll offset.
    /// The floating task panel must not bisect the selection button, the clock or a proposed task.
    private func positionPlannerCard(keeping action: XCUIElement) {
        if extraLaunchArguments.contains("accessibility5") {
            // The breakdown sits above the first action and needs the full viewport.
            positionPlannerAction(action, nearBottom: true)
            return
        }
        let panel = app.buttons["planning.day.untimed"].firstMatch
        let tick = app.staticTexts["01:00"].firstMatch
        guard panel.exists, tick.exists else { return XCTFail("Missing timeline or task panel") }
        let top = max(app.buttons["Nächster Tag"].firstMatch.frame.maxY, app.buttons["Tag"].firstMatch.frame.maxY)
        let bottom = panel.frame.minY
        for _ in 0..<6 {
            let frame = action.frame
            // Fit the first two hour labels above the panel when the card allows it.
            // All-day events can leave room for just the midnight label.
            let delta = bottom - 12 - tick.frame.maxY
            let move = min(bottom - 16 - frame.maxY, max(top + 16 - frame.minY, delta))
            if abs(move) < 3 { break }
            let previous = tick.frame.midY
            dragPageSlowly(by: move)
            waitUntilScreenIsStable()
            if abs(tick.frame.midY - previous) < 2 { break }
        }
        XCTAssertTrue(action.isHittable, "The planner action is not visible")
        for label in ["00:00", "01:00", "02:00"] {
            let hour = app.staticTexts[label].firstMatch
            if hour.exists {
                let frame = hour.frame
                XCTAssertFalse(frame.minY < bottom && frame.maxY > bottom,
                               "The task panel cuts the \(label) label")
            }
        }
    }

    /// The audited screens, one closure per screen; `audit` names the screen.
    func auditSteps(_ audit: (String) throws -> Void) throws {
        openPlannerDay()
        guard revealInDayView(planButton) else { return }
        positionPlannerCard(keeping: planButton)
        try audit("Planen › Tag, vor dem Planen")
        planTheDay()
        guard revealInDayView(applyButton) else { return }
        if !extraLaunchArguments.contains("accessibility5") { positionPlannerCard(keeping: applyButton) }
        try audit("Planen › Tag, Vorschlag")
        if !extraLaunchArguments.contains("accessibility5") { try auditMorningGrid() }
        let leftOut = element(AccessibilityID.DayPlanner.leftOut)
        guard revealInDayView(leftOut) else { return }
        leftOut.tap()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.leftOutSheet).fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        let navigation = app.navigationBars["Nicht eingeplant"].firstMatch
        let done = app.buttons["Fertig"].firstMatch
        let postpone = app.buttons[AccessibilityID.DayPlanner.postpone].firstMatch
        guard navigation.fastWaitForExistence(timeout: Self.timeout), done.fastWaitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing navigation or dismissal control in the left-out tasks sheet")
            return
        }
        guard reveal(postpone, bounds: { (navigation.frame.maxY, done.frame.minY) }) else { return }
        XCTAssertTrue(done.isHittable)
        try audit("Planen › Tag, nicht eingeplant")
        tapButton("Fertig")
        waitUntilGone(element(AccessibilityID.DayPlanner.leftOutSheet))
        let review = placement("Code-Review PR 412")
        guard revealInDayView(review) else { return }
        review.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.DayPlanner.detailAccept].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try audit("Planen › Tag, Platzierung")
        tapButton("Schließen")
        waitUntilGone(app.buttons[AccessibilityID.DayPlanner.detailAccept].firstMatch)
        guard revealInDayView(applyButton) else { return }
        applyThePlan()
        // Applying collapses the long preview. Return to the confirmation and its undo action.
        guard revealInDayView(undoButton) else { return }
        if extraLaunchArguments.contains("accessibility5") {
            // The confirmation and undo action belong together. Neither the
            // calendar controls nor the fixed task panel may obscure them.
            let applied = element(AccessibilityID.DayPlanner.applied)
            positionPlannerCard(keeping: planButton)
            let panel = app.buttons["planning.day.untimed"].firstMatch
            XCTAssertGreaterThan(applied.frame.minY, app.buttons["Nächster Tag"].firstMatch.frame.maxY)
            XCTAssertTrue(undoButton.isHittable)
            XCTAssertGreaterThanOrEqual(undoButton.frame.minY, applied.frame.maxY)
            XCTAssertLessThan(undoButton.frame.maxY, panel.frame.minY)
        } else {
            // First check the full card. Without an all-day row, that position
            // can leave half of the timeline controls below the scroll viewport.
            let capacity = element(AccessibilityID.DayPlanner.capacity)
            let top = app.buttons["Nächster Tag"].firstMatch.frame.maxY
            for _ in 0..<8 {
                let delta = top + 10 - capacity.frame.minY
                if abs(delta) < 3 { break }
                dragPageSlowly(by: delta)
                waitUntilScreenIsStable()
            }
            XCTAssertGreaterThanOrEqual(capacity.frame.minY, top)
            let select = app.buttons["Auswählen"].firstMatch
            let panel = app.buttons["planning.day.untimed"].firstMatch
            guard panel.exists, select.exists else { return XCTFail("Missing timeline controls") }
            if select.frame.intersects(panel.frame) {
                // Align the start of the grid, keeping the confirmation and its undo action in view.
                let first = app.staticTexts["00:00"].firstMatch
                guard first.exists else { return XCTFail("Missing midnight label") }
                let navigation = app.navigationBars.firstMatch
                let target = panel.frame.minY - 12 - first.frame.height
                dragPage(toPlace: first, atTopBelowNavigationBar: target - navigation.frame.maxY)
                XCTAssertLessThan(first.frame.maxY, panel.frame.minY)
                XCTAssertTrue(select.isHittable)
            }
            XCTAssertFalse(select.frame.intersects(panel.frame))
            XCTAssertGreaterThan(element(AccessibilityID.DayPlanner.applied).frame.minY, top)
            XCTAssertGreaterThan(undoButton.frame.minY, top)
            XCTAssertLessThan(undoButton.frame.maxY, panel.frame.minY)
            XCTAssertTrue(undoButton.isHittable)
        }
        try audit("Planen › Tag, angewendet")
        XCTAssertFalse(app.buttons[AccessibilityID.DayPlanner.nextEvent].firstMatch.exists)
        XCTAssertFalse(app.buttons["planning.day.overview"].firstMatch.exists)
        try Self.exportLayout(app, screen: "Planen › Tag nach Übernahme")
    }
}

final class AccessibilityAuditDayPlannerUITests: DayPlannerAuditCase {
    override var extraLaunchArguments: [String] {
        Self.plannerDayArguments + (name.contains("WithAllDayEvent") ? ["-TagwerkUITestPlannerAllDay"] : [])
    }

    func testAuditDayPlanner() throws {
        try auditSteps { screen in try AuditAllowlist.audit(app, screen: screen, for: .all) }
    }

    func testAuditDayPlannerWithAllDayEvent() throws {
        try auditSteps { screen in
            if screen == "Planen › Tag, vor dem Planen" {
                XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Projektwoche")).firstMatch.isHittable)
            }
            try AuditAllowlist.audit(app, screen: screen, for: [.contrast, .elementDetection])
        }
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
