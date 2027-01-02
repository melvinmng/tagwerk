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
    func openPlannerDay(english: Bool = false) {
        tab(english ? "Plan" : "Planen")
        waitForDayCaption(english ? "Today" : "Heute")
        waitUntilScreenIsStable()
        XCTAssertTrue(planButton.fastWaitForExistence(timeout: Self.timeout), "The button \"Tag planen\" is not on the card of the day")
    }

    /// Taps "Tag planen" and waits for the preview.
    func planTheDay(english: Bool = false) {
        guard revealInDayView(planButton, english: english) else { return }
        planButton.tap()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.preview).fastWaitForExistence(timeout: Self.timeout), "No preview after \"Tag planen\"")
        waitUntilScreenIsStable()
    }

    /// Taps "Anwenden" and waits for the line of the applied plan.
    func applyThePlan(english: Bool = false) {
        guard revealInDayView(applyButton, english: english) else { return }
        applyButton.tap()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.applied).fastWaitForExistence(timeout: Self.timeout), "The plan was not applied")
        waitUntilScreenIsStable()
    }
}

/// Behaviour of the rule-based day planner: nothing happens without a tap, the preview names reasons, warnings and left-out tasks,
/// applying writes the blocks and undoing takes them back, a rejected placement is dropped alone, a block moved by hand is left alone.
final class DayWaitingPreviewUITests: DayPlannerUITestCase {
    override var extraLaunchArguments: [String] { Self.plannerDayArguments + ["-TagwerkUITestPlannerWaiting"] }

    func testWaitingDeadlineAndAlternativesAfterTap() {
        openPlannerDay()
        let alternatives = app.staticTexts["Stattdessen im Vorschlag"].firstMatch
        XCTAssertFalse(alternatives.exists)
        planTheDay()
        let reason = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
                                 "Angebot Müller prüfen", "Anna", "12:00")
        XCTAssertTrue(app.descendants(matching: .any).matching(reason).firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(alternatives.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(placement("Angebot Müller prüfen").exists)
        XCTAssertFalse(block("Angebot Müller prüfen").exists)
    }
}

final class DayPlannerHistoryUITests: DayPlannerUITestCase {
    override var extraLaunchArguments: [String] {
        Self.plannerDayArguments + ["-TagwerkUITestPlannerHistory", "-TagwerkUITestTextSize", "accessibility5"]
    }

    func testAdjustedDurationIsAnnouncedAndReadableAtLargestSize() throws {
        openPlannerDay()
        planTheDay()
        let proposal = placement("Angebot Müller prüfen")
        guard revealInDayView(proposal) else { return }
        let explanation = "Dauer nach Historie angepasst."
        XCTAssertTrue(proposal.label.contains(explanation))
        XCTAssertTrue(proposal.label.contains("Frist"))
        proposal.tap()
        XCTAssertTrue(app.navigationBars["Vorschlag"].waitForExistence(timeout: Self.timeout))
        // At AX5 the task alone exceeds the viewport. The list creates the reason row on scroll.
        let detail = element("dayPlanner.detail.reason")
        scrollTo(detail)
        XCTAssertTrue(detail.label.hasPrefix(explanation))
        XCTAssertTrue(detail.label.contains("Frist"))
        XCTAssertGreaterThanOrEqual(detail.frame.minX, app.frame.minX)
        XCTAssertLessThanOrEqual(detail.frame.maxX, app.frame.maxX)
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "AX5 Tagesplan mit Erfahrungswerten", for: [.textClipped, .contrast])
    }
}

final class DayPlannerUITests: DayPlannerUITestCase {
    override var extraLaunchArguments: [String] {
        name.contains("ZeroBlocks") ? Self.plannerDayArguments.map { $0 == "08:30" ? "23:50" : $0 }
                                    : Self.plannerDayArguments
    }

    func testZeroBlocksCannotBeApplied() {
        openPlannerDay()
        planTheDay()
        XCTAssertEqual(applyButton.label, "Anwenden (0)")
        XCTAssertFalse(applyButton.isEnabled)
    }

    func testChangedBasisOffersRecalculationBeforeApplyingTheOriginalPreview() throws {
        openPlannerDay()
        planTheDay()
        let warning = element(AccessibilityID.DayPlanner.outdated)
        let recalculate = app.buttons[AccessibilityID.DayPlanner.recompute].firstMatch
        let discard = app.buttons[AccessibilityID.DayPlanner.discard].firstMatch
        XCTAssertFalse(warning.exists)
        XCTAssertFalse(recalculate.exists)
        let original = applyButton.label
        enableMovement()
        tab("Planen")
        guard revealInDayView(recalculate) else { return }
        XCTAssertTrue(warning.label.contains("Grundlage geändert"))
        XCTAssertTrue(warning.label.contains("Die Vorschau enthält diese Änderung noch nicht."))
        XCTAssertEqual(applyButton.label, original)
        XCTAssertTrue(applyButton.isEnabled)
        XCTAssertTrue(discard.isEnabled)
        XCTAssertLessThanOrEqual(warning.frame.maxY, recalculate.frame.minY + 1)
        XCTAssertLessThanOrEqual(recalculate.frame.maxY, applyButton.frame.minY + 1)
        XCTAssertEqual(applyButton.frame.width, discard.frame.width, accuracy: 1)
        try Self.exportLayout(app, screen: "Planen › Grundlage geändert")
        recalculate.tap()
        waitUntilGone(warning)
        XCTAssertFalse(element(AccessibilityID.DayPlanner.applied).exists)
        XCTAssertTrue(element(AccessibilityID.DayPlanner.preview).exists)
    }

    private func enableMovement() {
        tab("Einstellungen")
        openSettingsRow("Tagesplaner", fromTop: false)
        let movement = app.switches["dayPlanner.movement"].firstMatch
        dragUntilClearOfBars(movement, towardsTopWhileAbsent: false, what: "Movement switch")
        XCTAssertEqual(movement.value as? String, "0")
        // A rightward drag can trigger back navigation on this settings page.
        tapSettingsSwitch(movement)
        eventually("Movement did not turn on") { movement.exists && movement.value as? String == "1" }
    }

    func testMovementWeekdayPresetsAndEmptySelection() {
        enableMovement()

        func selectPreset(_ name: String, expected: Set<Int>) {
            let button = app.buttons["dayPlanner.movement.preset.\(name)"].firstMatch
            dragUntilClearOfBars(button, towardsTopWhileAbsent: name != "weekdays", what: name)
            button.tap()
            for day in [2, 3, 4, 5, 6, 7, 1] {
                let toggle = app.switches["dayPlanner.movement.weekday.\(day)"].firstMatch
                dragUntilClearOfBars(toggle, towardsTopWhileAbsent: false, what: "Weekday switch")
                XCTAssertEqual(toggle.value as? String, expected.contains(day) ? "1" : "0", "Unexpected weekday \(day) after \(name)")
            }
        }

        selectPreset("weekdays", expected: [2, 3, 4, 5, 6])
        selectPreset("all", expected: [1, 2, 3, 4, 5, 6, 7])
        selectPreset("weekend", expected: [1, 7])
        for day in [1, 7] {
            let toggle = app.switches["dayPlanner.movement.weekday.\(day)"].firstMatch
            dragUntilClearOfBars(toggle, towardsTopWhileAbsent: true, what: "Weekend switch")
            tapSettingsSwitch(toggle)
            eventually("Weekday did not turn off") { toggle.value as? String == "0" }
        }
        let emptyNotice = element("dayPlanner.movement.noWeekdays")
        scrollTo(emptyNotice)
        XCTAssertTrue(emptyNotice.exists)
        let monday = app.switches["dayPlanner.movement.weekday.2"].firstMatch
        dragUntilClearOfBars(monday, towardsTopWhileAbsent: true, what: "Monday switch")
        tapSettingsSwitch(monday)
        eventually("Weekday did not turn on") { monday.value as? String == "1" }
        XCTAssertFalse(emptyNotice.exists)
        for day in [3, 4, 5, 6, 7, 1] {
            let toggle = app.switches["dayPlanner.movement.weekday.\(day)"].firstMatch
            dragUntilClearOfBars(toggle, towardsTopWhileAbsent: false, what: "Weekday switch")
            XCTAssertEqual(toggle.value as? String, "0")
        }
    }

    func testMovementSettingsAndRejection() {
        enableMovement()
        let duration = app.buttons["dayPlanner.movement.duration"].firstMatch
        scrollTo(duration)
        XCTAssertEqual(duration.label, "Dauer")
        XCTAssertEqual(duration.value as? String, "30 min")
        duration.tap()
        onScreen(label: "15 min").tap()
        eventually("Movement duration did not change") { duration.value as? String == "15 min" }
        scrollTo(element("dayPlanner.movement.start"))
        scrollTo(element("dayPlanner.movement.end"))
        // The Sunday override affects weekly prompts only. Enable both weekend days for the actual date.
        for weekday in [7, 1] {
            let option = app.switches["dayPlanner.movement.weekday.\(weekday)"].firstMatch
            dragUntilClearOfBars(option, towardsTopWhileAbsent: false, what: "Movement weekday")
            if option.value as? String == "0" { tapSettingsSwitch(option) }
            eventually("Movement weekday \(weekday) is disabled") {
                option.exists && option.value as? String == "1"
            }
        }
        openPlannerDay()
        planTheDay()
        let movement = placement("Bewegung")
        scrollTo(movement)
        XCTAssertTrue(movement.label.contains("Bewegung nach deiner Regel"))
        movement.tap()
        let reject = app.buttons[AccessibilityID.DayPlanner.detailReject].firstMatch
        XCTAssertTrue(reject.fastWaitForExistence(timeout: Self.timeout))
        reject.tap()
        waitUntilGone(reject)
        eventually("Movement is still in the preview") { !movement.exists }
    }

    /// AT-14: opening the plan, switching tabs and waiting plan nothing. Only "Tag planen" does.
    func testNothingIsPlannedWithoutTap() throws {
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
        let link = app.buttons["planning.signIn"].firstMatch
        guard revealInDayView(link) else { return }
        XCTAssertGreaterThanOrEqual(link.frame.height, Self.minimumTapTarget)
        XCTAssertLessThanOrEqual(abs(planButton.frame.width - link.frame.width), 2)
        XCTAssertFalse(planButton.frame.intersects(link.frame))
        let note = element(AccessibilityID.DayPlanner.note)
        XCTAssertGreaterThanOrEqual(note.frame.minY, max(planButton.frame.maxY, link.frame.maxY) - 1)
        try Self.exportLayout(app, screen: "Planen › Anmeldung")
        link.tap()
        XCTAssertTrue(app.navigationBars["KI"].fastWaitForExistence(timeout: Self.timeout))
        assertChatGPTPlanNotice()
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
        XCTAssertTrue(element(AccessibilityID.DayPlanner.leftOutSheet).fastWaitForExistence(timeout: Self.timeout), "The sheet of left-out tasks did not open")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Braucht 2 h am Stück")).firstMatch
            .fastWaitForExistence(timeout: Self.timeout), "The reason of the left-out task is missing")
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
        XCTAssertTrue(planButton.fastWaitForExistence(timeout: Self.timeout), "An applied day does not offer a new plan")
        XCTAssertTrue(element(AccessibilityID.DayPlanner.applied).label.contains("5 Blöcke"), "Unexpected line: \(element(AccessibilityID.DayPlanner.applied).label)")
        XCTAssertTrue(block("Angebot Müller prüfen").fastWaitForExistence(timeout: Self.timeout), "The block of the deadline task is not in the plan")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Team-Jour-fixe")).firstMatch.exists,
                      "The locked appointment is gone")

        guard revealInDayView(undoButton) else { return }
        for button in [planButton, undoButton] {
            // XCUI derives the height from fractional screen coordinates.
            let height = button.frame.height
            XCTAssertGreaterThanOrEqual(height, Self.minimumTapTarget)
            XCTAssertLessThanOrEqual(height, 48 + 0.001)
        }
        undoButton.tap()
        XCTAssertTrue(element(AccessibilityID.DayPlanner.undoneNotice).fastWaitForExistence(timeout: Self.timeout), "No notice after \"Rückgängig\"")
        XCTAssertTrue(element(AccessibilityID.DayPlanner.undoneNotice).label.contains("Plan zurückgenommen"))
        waitUntilGone(element(AccessibilityID.DayPlanner.applied))
        waitUntilGone(block("Angebot Müller prüfen"))
        XCTAssertTrue(planButton.fastWaitForExistence(timeout: Self.timeout), "\"Tag planen\" is not offered again")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Team-Jour-fixe")).firstMatch.exists,
                      "The locked appointment is gone after undoing")
    }

    /// AT-21: ✕ in the sheet of a placement removes only that placement; "Neu berechnen" plans the rest again.
    func testRejectSinglePlacement() throws {
        openPlannerDay()
        planTheDay()
        let review = placement("Code-Review PR 412")
        guard revealInDayView(review) else { return }
        review.tap()
        let reject = app.buttons[AccessibilityID.DayPlanner.detailReject].firstMatch
        XCTAssertTrue(reject.fastWaitForExistence(timeout: Self.timeout), "The sheet of the placement has no \"Ablehnen\"")
        let accept = app.buttons[AccessibilityID.DayPlanner.detailAccept].firstMatch
        XCTAssertTrue(accept.isHittable && reject.isHittable)
        XCTAssertLessThan(accept.frame.maxX, reject.frame.minX)
        try Self.exportLayout(app, screen: "Planen › Vorschlag nach Regeln")
        reject.tap()
        waitUntilGone(reject)
        eventually("The rejected task is not named as left out") {
            self.element(AccessibilityID.DayPlanner.leftOut).label.contains("2 Aufgaben passen nicht")
        }
        XCTAssertEqual(applyButton.label, "Anwenden (4)")
        XCTAssertFalse(placement("Code-Review PR 412").exists, "The rejected placement is still in the plan")
        let recompute = app.buttons[AccessibilityID.DayPlanner.recompute].firstMatch
        XCTAssertTrue(recompute.fastWaitForExistence(timeout: Self.timeout), "\"Neu berechnen\" is not offered after a rejection")
        guard revealInDayView(recompute) else { return }
        recompute.tap()
        eventually("The recalculated plan did not arrive") { self.element(AccessibilityID.DayPlanner.preview).exists && self.applyButton.label == "Anwenden (4)" }
        XCTAssertFalse(placement("Code-Review PR 412").exists, "The rejected task came back after recalculating")
    }

    /// AT-17: a block of the applied plan that the person drags is left alone: nothing is planned again, the line says so.
    func testManualMoveDoesNotReplan() {
        openPlannerDay()
        planTheDay()
        applyThePlan()
        // A 09:00 block and the 18:30 drop point span more than the usable grid.
        // Move the afternoon review instead, keeping the source and destination on screen together.
        let title = "Code-Review PR 412"
        let entry = block(title)
        let hour = app.staticTexts["18:00"].firstMatch
        let panel = app.buttons["planning.day.untimed"].firstMatch
        let top = max(app.buttons["Nächster Tag"].firstMatch.frame.maxY, app.buttons["Tag"].firstMatch.frame.maxY)
        let bottom = panel.exists ? panel.frame.minY : app.tabBars.firstMatch.frame.minY
        guard entry.exists, hour.exists else { return XCTFail("Missing review block or 18:00 line") }
        // A flick can coast past the review while the 18:00 line is already hittable.
        // Centre both ends of the gesture between the fixed controls and the task panel.
        let distance = hour.frame.midY + 32 - entry.frame.minY
        let entryTop = (top + bottom - distance) / 2
        dragPage(toPlace: entry, atTopBelowNavigationBar: entryTop - app.navigationBars.firstMatch.frame.maxY)
        guard hour.exists, hour.isHittable, hour.frame.midY + 32 < bottom - 8,
              entry.exists, entry.isHittable, entry.frame.minY > top else {
            return XCTFail("The review block and the 18:30 drop point must both be visible")
        }
        let hourLine = hour.frame.midY
        let before = entry.label
        let start = entry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let target = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: entry.frame.midX, dy: hourLine + 32))
        start.press(forDuration: 1.0, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 1.0)
        waitUntilScreenIsStable()

        XCTAssertNotEqual(block(title).label, before, "The block did not move")
        XCTAssertTrue(block(title).label.contains("18:00–19:00"), "The review did not land at the drop point")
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

/// The two planning choices are independent controls above the schedule. Neither starts a plan on appearance.
final class PlanningChoicesUITests: DayPlannerUITestCase {
    private var english: Bool { name.contains("English") }

    override var extraLaunchArguments: [String] {
        if english {
            return ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestDark", "-TagwerkDemoAI",
                    "-TagwerkUITestBusyAgenda", "-TagwerkUITestNow", "2026-12-23T03:20"]
        }
        return Self.plannerDayArguments + ["-TagwerkDemoAI"] +
            (name.contains("LargeText") ? ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] : [])
    }

    func testPlanningChoicesDoNotOverlap() throws {
        try checkChoices(stacked: false)
        tapButton("Nächster Tag")
        waitForDayCaption("Morgen")
        waitUntilScreenIsStable()
        let assistant = app.buttons["planning.assistant.day"].firstMatch
        guard revealInDayView(assistant) else { return }
        XCTAssertEqual(planButton.label, "Tag planen")
        XCTAssertTrue(assistant.label.contains("Mit KI planen"))
        XCTAssertFalse(planButton.frame.intersects(assistant.frame))
        try Self.exportLayout(app, screen: "Planen › Morgen")
    }

    func testPlanningChoicesStayTogetherAfterApplying() throws {
        openPlannerDay()
        planTheDay()
        let discard = app.buttons[AccessibilityID.DayPlanner.discard].firstMatch
        guard revealInDayView(applyButton) else { return }
        XCTAssertEqual(applyButton.frame.width, discard.frame.width, accuracy: 2)
        XCTAssertFalse(applyButton.frame.intersects(discard.frame))
        try Self.exportLayout(app, screen: "Planen › Anwenden und Verwerfen")
        applyThePlan()
        guard revealInDayView(planButton) else { return }
        let assistant = app.buttons["planning.assistant.day"].firstMatch
        XCTAssertTrue(assistant.isHittable)
        XCTAssertEqual(planButton.frame.midY, assistant.frame.midY, accuracy: 2)
        XCTAssertEqual(planButton.frame.width, assistant.frame.width, accuracy: 2)
        let applied = element(AccessibilityID.DayPlanner.applied)
        XCTAssertTrue(applied.label.contains("Plan angewendet") && applied.label.contains("5 Blöcke"))
        XCTAssertFalse(applied.frame.intersects(undoButton.frame))
        XCTAssertLessThanOrEqual(undoButton.frame.maxY, planButton.frame.minY)
        try Self.exportLayout(app, screen: "Planen › Planung nach Übernahme")
    }

    func testLargeTextStacksPlanningChoices() throws { try checkChoices(stacked: true) }

    func testEnglishDarkModeOnACrowdedDay() throws { try checkChoices(stacked: false) }

    private func checkChoices(stacked: Bool) throws {
        openPlannerDay(english: english)
        let assistant = app.buttons["planning.assistant.day"].firstMatch
        guard assistant.fastWaitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing assistant planning control")
            return
        }
        guard revealInDayView(planButton, english: english) else { return }
        if english {
            XCTAssertTrue(planButton.label.contains("Plan day"))
            XCTAssertTrue(assistant.label.contains("Plan with AI"))
        } else {
            XCTAssertTrue(assistant.label.contains("Mit KI planen"))
        }
        let screen = english ? "Plan-day-EN-dark" : (stacked ? "AX3-dark-Planungsarten" : "Planungsarten")
        try Self.exportLayout(app, screen: screen)
        let ruleFrame = planButton.frame
        let assistantFrame = assistant.frame
        XCTAssertGreaterThanOrEqual(ruleFrame.height, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(assistantFrame.height, Self.minimumTapTarget)
        XCTAssertFalse(ruleFrame.intersects(assistantFrame))
        if stacked {
            XCTAssertGreaterThanOrEqual(assistantFrame.minY, ruleFrame.maxY)
        } else {
            XCTAssertEqual(ruleFrame.midY, assistantFrame.midY, accuracy: 2)
            XCTAssertEqual(ruleFrame.width, assistantFrame.width, accuracy: 2)
            XCTAssertLessThanOrEqual(assistantFrame.minX - ruleFrame.maxX, 12)
        }
        XCTAssertFalse(element(AccessibilityID.DayPlanner.preview).exists)
        let note = element(AccessibilityID.DayPlanner.note)
        XCTAssertTrue(note.exists)
        XCTAssertGreaterThanOrEqual(note.frame.minY, max(ruleFrame.maxY, assistantFrame.maxY) - 1)
    }
}
