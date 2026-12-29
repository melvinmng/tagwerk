import XCTest

/// Check the planning surfaces against a day with several imminent and later deadlines and long all-day titles.
final class AgendaLayoutUITests: DayPlannerUITestCase {
    override var extraLaunchArguments: [String] {
        let appearance = name.contains("LargeText") ? ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] : []
        let now = name.contains("RunningWeek") ? "2026-12-14T10:30" : "2026-12-14T09:30"
        return ["-TagwerkUITestNow", now, "-TagwerkDemoAI", "-TagwerkUITestBusyAgenda"] + appearance
    }

    private func checkGroup(_ identifier: String, screen: String) throws {
        let toggle = app.buttons[identifier].firstMatch
        guard revealInDayView(toggle) else { return }
        XCTAssertEqual(toggle.value as? String, "Eingeklappt")
        toggle.tap()
        eventually("Missing expanded agenda group") { toggle.value as? String == "Aufgeklappt" }
        guard revealInDayView(toggle) else { return }
        try AuditAllowlist.audit(app, screen: screen, for: [.textClipped])
        toggle.tap()
        eventually("Agenda group did not collapse") { toggle.value as? String == "Eingeklappt" }
    }

    func testDeadlineAndAllDayGroupsExpandIndependently() throws {
        openPlannerDay()
        let imminent = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Rückmeldung zum Entwurf")).firstMatch
        XCTAssertTrue(imminent.waitForExistence(timeout: Self.timeout))
        try checkGroup(AccessibilityID.DayPlanner.deadlines, screen: "Planen › Viele Deadlines")
        try checkGroup(AccessibilityID.DayPlanner.allDay, screen: "Planen › Ganztägige Termine")
    }

    func testShortAppointmentsStayInTheirTimeSlots() throws {
        openPlannerDay()
        let short = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Übergabe für die nächste Schicht")).firstMatch
        let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Rückruf beim Team")).firstMatch
        guard revealInDayView(short), revealInDayView(next) else { return }
        XCTAssertTrue(short.label.contains("16:00–16:15"))
        XCTAssertTrue(next.label.contains("16:15–16:45"))
        XCTAssertLessThanOrEqual(short.frame.maxY, next.frame.minY + 1)
        try Self.exportLayout(app, screen: "Planen › Kurze Termine")
    }

    func testDateJumpOffersMonthAndToday() throws {
        openPlannerDay()
        let current = app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH[c] %@", "Heute")).firstMatch
        current.tap()
        let month = app.buttons["Monatsansicht ›"].firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Heute"].firstMatch.isHittable)
        XCTAssertGreaterThanOrEqual(month.frame.height, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "Planen › Datum wählen")
        month.tap()
        XCTAssertTrue(app.buttons["planning.assistant.month"].firstMatch.waitForExistence(timeout: Self.timeout))
    }

    func testRunningWeekEventAndTaskBlockKeepBothTimes() throws {
        waitFor("Sprechstunde")
        tapButton("Woche")
        XCTAssertTrue(app.buttons["planning.assistant.week"].firstMatch.waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        for (title, start, end) in [("Seminar", "10:00", "12:30"),
                                    ("Übergabe für die nächste Schicht", "16:00", "16:15"),
                                    ("Pretest vorbereiten", "14:00", "15:00")] {
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", title, start)).firstMatch
            scrollTo(row)
            let label = row.label
            XCTAssertEqual(label.components(separatedBy: end).count, 2)
            if title == "Seminar" { XCTAssertTrue(label.contains("noch 120 min")) }
            if title == "Pretest vorbereiten" { XCTAssertTrue(label.contains("Zeitblock")) }
            try Self.exportLayout(app, screen: "Planen › Woche › \(title)")
        }
    }

    func testWeekAndMonth() throws {
        try checkPeriods(prefix: "")
        let event = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Aktionstag des Teams")).firstMatch
        let drawer = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ungeplant")).firstMatch
        let tabs = app.tabBars.firstMatch
        let scopes = app.segmentedControls.firstMatch
        guard reveal(event, bounds: {
            (scopes.frame.maxY, drawer.exists ? drawer.frame.minY : tabs.frame.minY)
        }) else { return }
        XCTAssertTrue(event.label.contains("Ganztägig"))
        XCTAssertFalse(event.label.contains("00:00"))
        XCTAssertGreaterThanOrEqual(event.frame.height, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "Planen › Monatsdetails")
        event.tap()
        XCTAssertTrue(app.buttons["Fertig"].firstMatch.waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        let heading = app.staticTexts["entry.title"].firstMatch
        XCTAssertTrue(heading.label.contains("Aktionstag des Teams"))
        XCTAssertGreaterThan(heading.frame.height, 40)
        XCTAssertEqual(app.staticTexts["entry.time"].firstMatch.label, "Ganztägig")
        try Self.exportLayout(app, screen: "Planen › Ganztägiger Termin")
    }

    func testLargeTextWeekAndMonth() throws { try checkPeriods(prefix: "AX3/dark ") }

    private func checkPeriods(prefix: String) throws {
        waitFor("Sprechstunde")
        for (label, scope) in [("Woche", "week"), ("Monat", "month")] {
            tapButton(label)
            let control = app.buttons["planning.assistant.\(scope)"].firstMatch
            guard control.waitForExistence(timeout: Self.timeout) else {
                XCTFail("Missing planning action for \(scope)")
                return
            }
            waitUntilScreenIsStable()
            if !prefix.isEmpty {
                let scopes = ["Tag", "Woche", "Monat"].map { app.buttons[$0].firstMatch }
                XCTAssertTrue(scopes.allSatisfy { $0.isHittable && $0.frame.height >= 44 && $0.frame.width >= 44 })
                XCTAssertEqual(scopes.filter { $0.isSelected }.map { $0.label }, [label])
                for (left, right) in zip(scopes, scopes.dropFirst()) {
                    XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX)
                    XCTAssertEqual(left.frame.midY, right.frame.midY, accuracy: 1)
                }
            }
            XCTAssertEqual(control.label, "\(label) mit KI planen")
            XCTAssertGreaterThanOrEqual(control.frame.height, Self.minimumTapTarget)
            if scope == "week" {
                try Self.exportLayout(app, screen: "\(prefix)Planen › Wochentrenner")
            }
            try AuditAllowlist.audit(app, screen: "\(prefix)Planen › \(label)", for: [.textClipped])
        }
    }
}
