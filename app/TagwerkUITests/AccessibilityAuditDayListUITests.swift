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
        showDayListFromControls(file: file, line: line)
        waitFor("Ablauf", file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
    }

    var controlRowBottom: CGFloat {
        max(app.buttons["Nächster Tag"].firstMatch.frame.maxY, app.buttons["Tag"].firstMatch.frame.maxY)
    }

    /// The toolbar includes a second row. Align the schedule header below both rows so the last
    /// disclosure in the summary does not straddle the toolbar during the contrast measurement.
    func alignSchedule(file: StaticString = #filePath, line: UInt = #line) {
        let header = app.staticTexts["Ablauf"].firstMatch
        dragUntilClearOfBars(header, towardsTopWhileAbsent: true, what: "Schedule header", file: file, line: line)
        let offset = controlRowBottom - app.navigationBars.firstMatch.frame.maxY + 10
        dragPage(toPlace: header, atTopBelowNavigationBar: offset, file: file, line: line)
        XCTAssertGreaterThanOrEqual(header.frame.minY, controlRowBottom, file: file, line: line)
    }

    var overdueTask: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Bericht überarbeiten")).firstMatch
    }

    /// The last task is the same at every size. A section heading can be absent or capitalized by UIKit.
    func scrollToEndOfList() {
        let task = overdueTask
        dragUntilClearOfBars(task, towardsTopWhileAbsent: false, what: "Overdue task")
        dragPage(towardsTop: false)
        waitUntilScreenIsStable()
        XCTAssertTrue(isClearOfBars(task) && task.frame.minY >= controlRowBottom)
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
        // The capacity now starts the list. Let it settle against the natural content inset.
        dragPage(towardsTop: true)
        waitUntilScreenIsStable()
        let headerBottom = controlRowBottom
        XCTAssertTrue(isClearOfBars(capacity), "The capacity card moved behind a bar after scrolling")
        XCTAssertGreaterThanOrEqual(capacity.frame.minY, headerBottom, "The scope control covers the capacity card")
        try AuditAllowlist.audit(app, screen: "Planen (Liste)", for: .all)
    }

    // The upcoming card also names the seminar. Only the two schedule rows name their source.
    private var seminarRows: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND (label CONTAINS %@ OR label CONTAINS %@)",
                                         "Seminar", "Demo Termine", "Demo Freigabe"))
    }

    private func showSchedule() {
        showDayList()
        alignSchedule()
        let seminar = seminarRows.firstMatch
        dragUntilClearOfBars(seminar, towardsTopWhileAbsent: false, what: "Seminar row")
        waitUntilScreenIsStable()
        let ends = app.staticTexts.matching(identifier: "planning.timeline.end").allElementsBoundByIndex
        let starts = app.staticTexts.matching(NSPredicate(format: "label == %@", "10:00")).allElementsBoundByIndex
        let frame = seminar.frame
        let start = starts.first { frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        let end = ends.first { frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        guard let start, let end else { return XCTFail("Missing seminar clock") }
        XCTAssertTrue(isClearOfBars(end))
        XCTAssertTrue(end.label.contains("12:30"))
        XCTAssertEqual(start.frame.minX, end.frame.minX, accuracy: 1)
        XCTAssertLessThanOrEqual(start.frame.maxY, end.frame.minY)
        XCTAssertTrue(isClearOfBars(seminar) && seminar.frame.minY >= controlRowBottom)
    }

    func testAuditDayListSchedule() throws {
        showSchedule()
        let labels = seminarRows.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(labels.count, 2)
        for label in labels { XCTAssertEqual(label.components(separatedBy: "12:30").count, 2) }
        try Self.exportLayout(app, screen: "Planen › Listenuhr")
        for source in ["Demo Termine", "Demo Freigabe"] {
            XCTAssertEqual(labels.filter { $0.contains(source) }.count, 1)
        }
        try AuditAllowlist.audit(app, screen: "Planen (Liste)", for: .all.subtracting(.dynamicType))
    }

    /// The clipping pass resizes and recycles the visible rows. Start the size comparison on a
    /// fresh list to avoid comparing the task section after scrolling against the schedule.
    func testAuditDayListScheduleTypeSizes() throws {
        showSchedule()
        try AuditAllowlist.audit(app, screen: "Planen (Liste)", for: .dynamicType)
        waitUntilScreenIsStable()
        let top = controlRowBottom
        XCTAssertTrue(seminarRows.allElementsBoundByIndex.contains { isClearOfBars($0) && $0.frame.minY >= top },
                      "Resizing the list lost the visible morning appointment")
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

    func testLargestTypeGivesEachPlanningActionItsOwnSpace() throws {
        showDayList()
        // The tall all-day row may extend behind the pinned switch at this offset.
        // Verify that the tap still reaches it before scrolling the list.
        tapButton("Als Stundenraster zeigen")
        XCTAssertTrue(app.buttons["planning.day.untimed"].fastWaitForExistence(timeout: Self.timeout))
        showDayListFromControls()
        waitUntilScreenIsStable()
        let plan = app.buttons[AccessibilityID.DayPlanner.plan].firstMatch
        dragUntilClearOfBars(plan, towardsTopWhileAbsent: true, what: "Plan the day")
        let top = controlRowBottom - app.navigationBars.firstMatch.frame.maxY + 12
        dragPage(toPlace: plan, atTopBelowNavigationBar: top)
        let signIn = app.buttons["planning.signIn"].firstMatch
        let note = app.descendants(matching: .any)[AccessibilityID.DayPlanner.note].firstMatch
        XCTAssertTrue(isClearOfBars(plan) && isClearOfBars(signIn))
        XCTAssertTrue(note.exists)
        try Self.exportLayout(app, screen: "AX5-dark-Planen-Liste-Planungsarten")
        // The German sign-in title takes several lines at AX5. A 44-point row
        // puts its first and last lines over the other action and the hint.
        XCTAssertGreaterThan(plan.frame.height, 50)
        XCTAssertGreaterThan(signIn.frame.height, plan.frame.height + 40)
        XCTAssertGreaterThanOrEqual(signIn.frame.minY, plan.frame.maxY)
        XCTAssertGreaterThanOrEqual(note.frame.minY, signIn.frame.maxY - 1)
    }

    func testAuditDayListLargestTextAndDark() throws {
        showDayList()
        alignSchedule()
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Liste)", for: [.textClipped, .contrast])
        // The lunch break and the rows around it: the row whose time column broke into one character per line before the layout change.
        let lunch = app.buttons["planning.list.lunch"].firstMatch
        dragUntilClearOfBars(lunch, towardsTopWhileAbsent: false, what: "Lunch break")
        waitUntilScreenIsStable()
        // Place the lunch row itself. Nudging the page for unrelated edge rows can scroll it entirely off screen.
        let top = controlRowBottom
        let available = app.tabBars.firstMatch.frame.minY - top
        let anchor = top + max(12, (available - lunch.frame.height) / 2)
        dragPage(toPlace: lunch, atTopBelowNavigationBar: anchor - app.navigationBars.firstMatch.frame.maxY)
        XCTAssertTrue(isClearOfBars(lunch) && lunch.frame.minY >= controlRowBottom, "The lunch break is outside the visible schedule")
        XCTAssertTrue(lunch.label.contains("Mittagspause"))
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Liste, Mittagspause)", for: [.textClipped, .contrast])
        scrollToEndOfList()
        // The last row is fully in view at the natural end. Moving the page for a partially
        // visible section footer above it can push the task action underneath the tab bar.
        let row = app.cells.containing(.staticText, identifier: "Bericht überarbeiten").firstMatch
        XCTAssertTrue(isClearOfBars(row) && row.frame.minY >= controlRowBottom, "The overdue task is covered by a bar")
        XCTAssertTrue(isClearOfBars(row.buttons["Heute"].firstMatch), "The entire scheduling action must be visible")
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Liste, unten)", for: [.textClipped, .contrast])
    }
}
