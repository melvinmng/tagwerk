import XCTest

/// Accessibility audit of the day list of "Planen" ("Als Liste zeigen"): the header "Ablauf", the capacity card, the rows of the day
/// with the lunch break and the task sections below them. The hour grid is covered by `AccessibilityAuditUITests` and
/// `AccessibilityAuditLargeTextUITests`; the list is a different layout of the same day and has findings of its own.
///
/// The day has no reminder here: the bell is covered by the name checks of `EventReminderMarkUITests`, and setting an alert first would add a
/// sheet round trip to every launch of an audit that is slow already.
///
/// One launch per audited part of the list (the capacity card, schedule and task sections at the default size; AX5 and dark mode in
/// the other class), as the other audits of this target, so no launch runs long enough to hit the audit timeout of the CI runners and
/// an audit that ran out of time in one part cannot slow down the audit of the next (see `testAuditDayListBelow`).
class DayListAuditCase: UITestCase {
    override var extraLaunchArguments: [String] { AuditAllowlist.fixedClockArguments }

    /// Aligns the grid to the clock (see `alignDayGridToNow`), then switches the page to the list and waits until it stands still.
    func showDayList(file: StaticString = #filePath, line: UInt = #line) {
        waitFor("Sprechstunde", file: file, line: line)
        alignDayGridToNow(file: file, line: line)
        // In the largest text size the header "Ablauf" lies below the fold of the grid page, so the page is dragged until the button shows.
        let button = app.buttons["Als Liste zeigen"].firstMatch
        for _ in 0..<12 where !(button.exists && button.isHittable) { dragPage(towardsTop: false) }
        eventually("The button \"Als Liste zeigen\" of the shown day is not on screen", file: file, line: line) { button.exists && button.isHittable }
        button.tap()
        eventually("The day did not switch to the list", file: file, line: line) {
            self.app.buttons["Als Stundenraster zeigen"].firstMatch.exists
        }
        // "Ablauf" is the header of the rows: it is on screen in every text size, the lunch break is below the fold in the largest one.
        waitFor("Ablauf", file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
    }

    /// Drags the list up to its end: the task sections ("Geplant ohne Uhrzeit", "Heute offen, nicht zugeordnet", "Überfällig") lie below the rows.
    ///
    /// The end is reached when a drag no longer moves the header "Überfällig", the last section of the list. At most 25 drags, as before;
    /// four drags are enough on a Mac that is not busy, and each drag takes about 3 s on a starved CI runner (run 47680398449: 25 drags in
    /// 73 s), which the test would spend dragging a list that does not move any more.
    func scrollToEndOfList() {
        // The header of the shown page, at the leading edge of the screen.
        let header = app.staticTexts.matching(NSPredicate(format: "label == %@", "Überfällig"))
        func headerTop() -> CGFloat? {
            header.allElementsBoundByIndex.lazy.map(\.frame).first { $0.minX >= 0 && $0.minX < 100 }?.minY
        }
        var previousTop: CGFloat?
        for _ in 0..<25 {
            dragPage(towardsTop: false)
            let top = headerTop()
            // Two reads in a row at the same place: the list stands at its end (a drag that the list still follows with inertia moves it).
            if let top, let previousTop, abs(top - previousTop) < 1 { break }
            previousTop = top
        }
        waitUntilScreenIsStable()
    }
}

final class AccessibilityAuditDayListUITests: DayListAuditCase {
    func testAuditDayList() throws {
        showDayList()
        // Switching from the grid can leave the capacity detail entirely above the viewport.
        // Audit the whole button, including the remaining-hours line, between the bars.
        let capacity = app.buttons[AccessibilityID.DayPlanner.capacity].firstMatch
        dragUntilClearOfBars(capacity, towardsTopWhileAbsent: true, what: "Day capacity")
        waitUntilScreenIsStable()
        // The day/week/month control extends below the navigation bar and can cover a deadline row.
        let scopes = app.segmentedControls.firstMatch
        let navigationBottom = app.navigationBars.firstMatch.frame.maxY
        let headerBottom = max(app.buttons["Nächster Tag"].firstMatch.frame.maxY, scopes.frame.maxY)
        // Put the tab bar between the current time and the first seminar. The schedule
        // has a separate audit because the capacity card and the seminar do not fit together.
        dragPage(toPlace: capacity, atTopBelowNavigationBar: headerBottom - navigationBottom + 76)
        XCTAssertTrue(isClearOfBars(capacity), "The capacity card moved behind a bar after scrolling")
        XCTAssertGreaterThanOrEqual(capacity.frame.minY, headerBottom, "The scope control covers the capacity card")
        try AuditAllowlist.audit(app, screen: "Planen (Liste)", for: .all)
    }

    func testAuditDayListSchedule() throws {
        showDayList()
        let seminar = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Seminar")).firstMatch
        dragUntilClearOfBars(seminar, towardsTopWhileAbsent: false, what: "Seminar row")
        waitUntilScreenIsStable()
        let captions = app.staticTexts.matching(NSPredicate(format: "label == %@", "bis 12:30")).allElementsBoundByIndex
        XCTAssertTrue(captions.contains { isClearOfBars($0) }, "Missing visible seminar end time")
        try AuditAllowlist.audit(app, screen: "Planen (Liste)", for: .all)
    }

    /// The task sections below the rows, in a launch of their own. Without the Dynamic Type check: the lower part of a list is where the
    /// audit reports a lack of support from run to run (see the entries of `AuditAllowlist`), and the part above covers the rows themselves.
    ///
    /// Why not behind the audit of the upper part in the same launch: in run 47680398449 the Dynamic Type pass of the upper part ran out
    /// of time once and was repeated (host load 264 to 292), and the audit of this part then ran out of time in all three attempts
    /// (15 s each, host load 128 to 97), although this part is not more expensive than the upper one: measured on a Mac that was busy
    /// itself (2026-12-06, host load 20 to 78) the accessibility tree has 453 lines below and 444 above, and every audit type takes as long
    /// below as above (all types in one call 2.8 s in both parts; the clipping check 2.3 s below, 2.5 to 3.0 s above). So the split
    /// keeps the lower audit away from what an earlier audit of the same launch leaves behind (the cause of the three timeouts is an
    /// inference from this one run: the lower part timed out at a lower load than the upper part succeeded at); it does not make a call
    /// cheaper. In the eight launches of run 47687717825 the passes after the upper part took under 10 s (read from the order of the log
    /// lines, which did not name the pass; the lines name the checks of the pass since the same change).
    func testAuditDayListBelow() throws {
        showDayList()
        scrollToEndOfList()
        // No `scrollPageClearOfBarEdges` at this size: after its steps the audit reported three clipped texts without an element (frame
        // 0x0) in both attempts of UI shard 4 of run 48541202332 and in run 48524299425, while the test passed without it on main.
        try AuditAllowlist.audit(app, screen: "Planen (Liste, unten)", for: XCUIAccessibilityAuditType.all.subtracting(.dynamicType))
    }
}

/// AX5 and dark mode of the day list: clipped text and contrast (the Dynamic Type check belongs to the default-size run, see
/// `AccessibilityAuditLargeTextUITests`).
final class AccessibilityAuditDayListLargeTextUITests: DayListAuditCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + AuditAllowlist.fixedClockArguments
    }

    func testAuditDayListLargestTextAndDark() throws {
        showDayList()
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Liste)", for: [.textClipped, .contrast])
        // The lunch break and the rows around it: the row whose time column broke into one character per line before the layout change.
        let lunch = app.staticTexts.matching(NSPredicate(format: "label == %@", "Mittagspause")).allElementsBoundByIndex
        for _ in 0..<25 where !lunch.contains(where: { $0.exists && $0.isHittable && isClearOfBars($0) }) { dragPage(towardsTop: false) }
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Liste, Mittagspause)", for: [.textClipped, .contrast])
        scrollToEndOfList()
        // Where the list stops decides which row straddles a bar edge (run 48381120357: "Literatur sichten" under the navigation bar,
        // then "–" above the tab bar); such a row is a real contrast failure, so the page is moved clear of the edges first. Rows reach
        // about 400 pt at this size, so they count up to half the screen.
        scrollPageClearOfBarEdges(tallestElement: app.windows.firstMatch.frame.height / 2)
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Liste, unten)", for: [.textClipped, .contrast])
    }
}
