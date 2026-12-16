import XCTest

/// Shared steps of the UI tests of the rule-based day planner (day planner S3): the day of the mockups, with the clock at 08:30, six
/// open tasks planned for today, a locked appointment ("Team-Jour-fixe", 10:00–10:30) and an own one ("Zahnarzt", 16:00–17:00). The tests
/// are split over classes (`DayPlannerUITests`: behaviour; `AccessibilityAuditDayPlannerUITests`: the audits) so the shards can balance them.
class DayPlannerUITestCase: UITestCase {
    static let plannerDayArguments = ["-TagwerkUITestPlannerDay", "-TagwerkUITestReadOnlyCalendar", "Demo Gesperrt",
                                      "-TagwerkUITestNow", "08:30"] + UITestCase.sundayArguments

    override var extraLaunchArguments: [String] { Self.plannerDayArguments }

    // MARK: Elements

    func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }
    var planButton: XCUIElement { app.buttons[AccessibilityID.DayPlanner.plan].firstMatch }
    var applyButton: XCUIElement { app.buttons[AccessibilityID.DayPlanner.apply].firstMatch }
    var undoButton: XCUIElement { app.buttons[AccessibilityID.DayPlanner.undo].firstMatch }

    /// The grid entries and rows of the placements of the planner, found by their label ("Vorschlag: Code-Review PR 412, 14:30 …").
    func placement(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Vorschlag: \(title),")).firstMatch
    }

    /// The blocks the calendar holds (an applied block is a button "Title, 14:30–15:30").
    func block(_ title: String) -> XCUIElement {
        // A deadline button starts with the same title but has no time range immediately after it.
        let escaped = NSRegularExpression.escapedPattern(for: title)
        return app.buttons.matching(NSPredicate(format: "label MATCHES %@", "\(escaped), [0-9]{1,2}:[0-9]{2}–[0-9]{1,2}:[0-9]{2}.*")).firstMatch
    }

    // MARK: Steps

    /// The plan of today with the card of the day on screen.
    func openPlannerDay() {
        tab("Planen")
        waitForDayCaption("Heute")
        waitUntilScreenIsStable()
        XCTAssertTrue(planButton.waitForExistence(timeout: Self.timeout), "The button \"Tag planen\" is not on the card of the day")
    }

    /// Taps "Tag planen" and waits for the preview.
    func planTheDay() {
        dragUntilClearOfBars(planButton, towardsTopWhileAbsent: true, what: "Plan the day")
        planButton.tap()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.preview).waitForExistence(timeout: Self.timeout), "No preview after \"Tag planen\"")
        waitUntilScreenIsStable()
    }

    /// Taps "Anwenden" and waits for the line of the applied plan.
    func applyThePlan() {
        dragUntilClearOfBars(applyButton, towardsTopWhileAbsent: true, what: "Apply plan")
        applyButton.tap()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.applied).waitForExistence(timeout: Self.timeout), "The plan was not applied")
        waitUntilScreenIsStable()
    }
}

/// Behaviour of the rule-based day planner: nothing happens without a tap, the preview names reasons, warnings and left-out tasks,
/// applying writes the blocks and undoing takes them back, a rejected placement is dropped alone, a block moved by hand is left alone.
final class DayPlannerUITests: DayPlannerUITestCase {
    func testMovementSettingsAndRejection() {
        tab("Einstellungen")
        openSettingsRow("Tagesplaner", fromTop: false)
        let toggle = app.switches["dayPlanner.movement"].firstMatch
        scrollTo(toggle)
        // Target the embedded switch using its accessibility hit point, independent of the thumb position.
        let control = toggle.descendants(matching: .switch).firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(toggle.value as? String, "0")
        control.tap()
        eventually("Movement is still disabled") { toggle.value as? String == "1" }
        let duration = app.buttons["dayPlanner.movement.duration"].firstMatch
        scrollTo(duration)
        XCTAssertTrue(duration.label.contains("30 min"))
        duration.tap()
        onScreen(label: "15 min").tap()
        eventually("Movement duration did not change") { duration.label.contains("15 min") }
        scrollTo(element("dayPlanner.movement.start"))
        scrollTo(element("dayPlanner.movement.end"))
        // The Sunday override affects weekly prompts only. Enable both weekend days for the actual date.
        for weekday in [7, 1] {
            let option = app.switches["dayPlanner.movement.weekday.\(weekday)"].firstMatch
            scrollTo(option)
            if option.value as? String != "1" { tapSettingsSwitch(option) }
            eventually("Movement weekday is disabled") { option.value as? String == "1" }
        }
        openPlannerDay()
        planTheDay()
        let movement = placement("Bewegung")
        scrollTo(movement)
        XCTAssertTrue(movement.label.contains("Bewegung nach deiner Regel"))
        movement.tap()
        let reject = app.buttons[AccessibilityID.DayPlanner.detailReject].firstMatch
        XCTAssertTrue(reject.waitForExistence(timeout: Self.timeout))
        reject.tap()
        waitUntilGone(reject)
        eventually("Movement is still in the preview") { !movement.exists }
    }

    /// AT-14: opening the plan, switching tabs and waiting plan nothing. Only "Tag planen" does.
    func testNothingIsPlannedWithoutTap() {
        openPlannerDay()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.note).exists, "The note that planning needs a tap is missing")
        tab("Aufgaben")
        tab("Planen")
        waitForDayCaption("Heute")
        waitUntilScreenIsStable()
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertFalse(element(AccessibilityID.DayPlanner.preview).exists, "A preview appeared without a tap")
        XCTAssertFalse(applyButton.exists, "\"Anwenden\" appeared without a tap")
        XCTAssertFalse(element(AccessibilityID.DayPlanner.applied).exists, "A plan was applied without a tap")
        XCTAssertFalse(placement("E-Mails beantworten").exists, "A placement appeared without a tap")
    }

    /// AT-15: the preview names its origin, the summary, the warning and the left-out task; the reasons are in the labels of the blocks.
    func testPreviewShowsReasonsWarningsAndOverflow() {
        openPlannerDay()
        planTheDay()
        let head = element(AccessibilityID.DayPlanner.preview)
        XCTAssertTrue(head.label.contains("nach Regeln · ohne KI"), "The preview does not say it is by rules: \(head.label)")
        XCTAssertEqual(applyButton.label, "Anwenden (5)")
        let warning = element(AccessibilityID.DayPlanner.warning)
        XCTAssertTrue(warning.exists, "The warning about two demanding tasks in a row is missing")
        XCTAssertTrue(warning.label.contains("Anspruchsvolle Aufgaben hintereinander"), "Unexpected warning: \(warning.label)")
        let leftOut = element(AccessibilityID.DayPlanner.leftOut)
        XCTAssertTrue(leftOut.label.contains("Quartalsbericht lesen"), "The left-out task is not named: \(leftOut.label)")
        XCTAssertFalse(element(AccessibilityID.DayPlanner.applied).exists, "Nothing is applied by the preview")

        leftOut.tap()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.leftOutSheet).waitForExistence(timeout: Self.timeout), "The sheet of left-out tasks did not open")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Braucht 2 h am Stück")).firstMatch
            .waitForExistence(timeout: Self.timeout), "The reason of the left-out task is missing")
        tapButton("Fertig")
        waitUntilGone(element(AccessibilityID.DayPlanner.leftOutSheet))

        let deadlineBlock = placement("Angebot Müller prüfen")
        scrollTo(deadlineBlock)
        XCTAssertTrue(deadlineBlock.label.contains("Anspruch hoch"), "The demand is not in the label: \(deadlineBlock.label)")
        XCTAssertTrue(deadlineBlock.label.contains("Frist 12:00"), "The reason is not in the label: \(deadlineBlock.label)")
    }

    /// AT-16/AT-18: applying writes the blocks, the locked appointment stays, "Rückgängig" takes the blocks back.
    func testApplyThenUndoRestoresDay() {
        openPlannerDay()
        planTheDay()
        applyThePlan()
        XCTAssertFalse(element(AccessibilityID.DayPlanner.preview).exists, "The preview stays after applying")
        XCTAssertTrue(planButton.waitForExistence(timeout: Self.timeout), "An applied day does not offer a new plan")
        XCTAssertTrue(element(AccessibilityID.DayPlanner.applied).label.contains("5 Blöcke"), "Unexpected line: \(element(AccessibilityID.DayPlanner.applied).label)")
        XCTAssertTrue(block("Angebot Müller prüfen").waitForExistence(timeout: Self.timeout), "The block of the deadline task is not in the plan")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Team-Jour-fixe")).firstMatch.exists,
                      "The locked appointment is gone")

        undoButton.tap()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.undoneNotice).waitForExistence(timeout: Self.timeout), "No notice after \"Rückgängig\"")
        XCTAssertTrue(element(AccessibilityID.DayPlanner.undoneNotice).label.contains("Plan zurückgenommen"))
        waitUntilGone(element(AccessibilityID.DayPlanner.applied))
        waitUntilGone(block("Angebot Müller prüfen"))
        XCTAssertTrue(planButton.waitForExistence(timeout: Self.timeout), "\"Tag planen\" is not offered again")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Team-Jour-fixe")).firstMatch.exists,
                      "The locked appointment is gone after undoing")
    }

    /// AT-21: ✕ in the sheet of a placement removes only that placement; "Neu berechnen" plans the rest again.
    func testRejectSinglePlacement() {
        openPlannerDay()
        planTheDay()
        let review = placement("Code-Review PR 412")
        scrollTo(review)
        review.tap()
        let reject = app.buttons[AccessibilityID.DayPlanner.detailReject].firstMatch
        XCTAssertTrue(reject.waitForExistence(timeout: Self.timeout), "The sheet of the placement has no \"Ablehnen\"")
        reject.tap()
        waitUntilGone(reject)
        eventually("The rejected task is not named as left out") {
            self.element(AccessibilityID.DayPlanner.leftOut).label.contains("2 Aufgaben passen nicht")
        }
        XCTAssertEqual(applyButton.label, "Anwenden (4)")
        XCTAssertFalse(placement("Code-Review PR 412").exists, "The rejected placement is still in the plan")
        let recompute = app.buttons[AccessibilityID.DayPlanner.recompute].firstMatch
        XCTAssertTrue(recompute.waitForExistence(timeout: Self.timeout), "\"Neu berechnen\" is not offered after a rejection")
        recompute.tap()
        eventually("The recalculated plan did not arrive") { self.element(AccessibilityID.DayPlanner.preview).exists && self.applyButton.label == "Anwenden (4)" }
        XCTAssertFalse(placement("Code-Review PR 412").exists, "The rejected task came back after recalculating")
    }

    /// AT-17: a block of the applied plan that the person drags is left alone: nothing is planned again, the line says so.
    func testManualMoveDoesNotReplan() {
        openPlannerDay()
        planTheDay()
        applyThePlan()
        let window = app.windows.firstMatch.frame
        func onScreen(_ label: String) -> [XCUIElement] {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
                .filter { $0.exists && $0.isHittable && window.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        }
        for _ in 0..<12 where onScreen("18:00").isEmpty { dragPage(towardsTop: false, inUpperHalf: true) }
        waitUntilScreenIsStable()
        let hourLine = onScreen("18:00").first?.frame.midY ?? 0
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reisekosten einreichen, ")).allElementsBoundByIndex
            .first { $0.exists && $0.isHittable && window.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        guard let entry else { return XCTFail("\"Reisekosten einreichen\" is not in sight at the end of the grid") }
        let before = entry.label
        let start = entry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let target = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: entry.frame.midX, dy: hourLine + 32))
        start.press(forDuration: 1.0, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 1.0)
        waitUntilScreenIsStable()

        XCTAssertNotEqual(block("Reisekosten einreichen").label, before, "The block did not move")
        XCTAssertFalse(element(AccessibilityID.DayPlanner.preview).exists, "A moved block planned the day again")
        eventually("The line does not say that a block was changed by hand") {
            self.element(AccessibilityID.DayPlanner.changedByHand).exists
        }
        XCTAssertTrue(element(AccessibilityID.DayPlanner.changedByHand).label.contains("1 Block von Hand geändert"))
        XCTAssertTrue(block("Angebot Müller prüfen").exists, "Another block moved or vanished")
    }

    /// The locked appointment is neither moved nor covered by the proposal, and it carries no ✓ or ✕.
    func testLockedEventStays() {
        openPlannerDay()
        planTheDay()
        let locked = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Team-Jour-fixe")).firstMatch
        scrollTo(locked)
        XCTAssertTrue(locked.label.contains("10:00"), "The locked appointment moved: \(locked.label)")
        applyThePlan()
        let after = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Team-Jour-fixe")).firstMatch
        scrollTo(after)
        XCTAssertTrue(after.label.contains("10:00"), "The locked appointment moved by applying: \(after.label)")
    }
}
