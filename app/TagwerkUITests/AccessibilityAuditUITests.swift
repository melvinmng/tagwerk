import XCTest

/// Automatic accessibility audit (`performAccessibilityAudit`) of the core screens in the default text size.
/// The screens are split across focused tests (`testAuditDefaultSizeCoreTabs`, `testAuditLists`, `testAuditBarcodeScan`, `testAuditSearch`
/// and `testAuditProjectProgress`), each with a fresh launch, so no single launch runs long enough to hit the XCTest/audit timeout on the
/// CI runners: one audit call gives up after about 17 s there ("Audit failed to complete in time"), and a long test leaves more sheets,
/// pushed pages and pending work in the app for each later screen (runs 47226769500 and 47297406970 of 2026-12-04 lost the test at the
/// fourth to sixth screen of one launch). A test of one or two screens takes about 100 s on a CI runner instead of 300 s.
/// Findings must be fixed or sit on `AuditAllowlist` with a reason.
final class AccessibilityAuditUITests: UITestCase {
    // A fixed time of day: the hour grid of "Planen" scrolls to the current time, so without it the audited part of the
    // grid (and with it the findings) would depend on the hour of the run.
    override var extraLaunchArguments: [String] { AuditAllowlist.fixedClockArguments + ["-TagwerkDemoFoodLookup"] }

    /// Runs the audit on the screen that is open now; findings that are not on the allowlist fail the test.
    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    /// The weekly review without the Dynamic Type check: for its plain `Text` rows (body style, no fixed frame, line limit or font) the
    /// audit named a different text in each of four runs on 2026-11-25 ("Do", "Mi", "Verlauf und Ziele öffnen", "Kein Gewicht erfasst"),
    /// the same flakiness the allowlist records for other screens. Large text is checked by the AX5 run (text clipped) and stays on the
    /// device test list.
    private func auditWeekReview(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: XCUIAccessibilityAuditType.all.subtracting(.dynamicType))
    }

    /// The overview of the project progress and the parts of the page of its demo project. A test of its own so the three audited
    /// parts of the project page start from a fresh launch instead of extending the core-screen runs.
    func testAuditProjectProgress() throws {
        try auditProjectProgress(audit)
    }

    /// The plan and task tabs at the default text size.
    func testAuditDefaultSizeCoreTabs() throws {
        waitFor("Sprechstunde")
        alignDayGridToNow()
        try audit("Planen (Tag)")

        tab("Aufgaben")
        // The row "Projektfortschritt" at the head of the list pushes the first task below the fold, where a lazy list creates no row:
        // the row stands for the loaded list, and the screen is stable once the tasks are in.
        waitFor(AccessibilityID.ProjectProgress.entryRow)
        waitUntilScreenIsStable()
        try audit("Aufgaben")
    }

    /// Keep a full-size audit of both reviews in a fresh launch. Repeated text-size changes
    /// on the timeline and task list can exhaust the audit timeout before either sheet opens.
    func testAuditDefaultSizeCaptureReviews() throws {
        waitFor("Sprechstunde")
        tab("Erfassen")
        captureButton("Tagesabschluss").tap()
        XCTAssertTrue(app.navigationBars["Tagesabschluss"].waitForExistence(timeout: Self.timeout))
        try audit("Tagesabschluss")
        tapButton("Abschließen")
        waitUntilGone(app.navigationBars["Tagesabschluss"])

        // The weekly review: its head, the calories and the weight section (the demo data holds no weight, so the hint shows).
        onScreen(label: "Wochenrückblick", matching: true).tap()
        XCTAssertTrue(app.navigationBars["Wochenrückblick"].waitForExistence(timeout: Self.timeout))
        try auditWeekReview("Wochenrückblick")
        app.navigationBars.buttons.firstMatch.tap()
    }

    /// Einkaufsliste and Notizenliste.
    func testAuditLists() throws {
        waitFor("Sprechstunde")

        openShoppingList()
        for item in ["Milch", "Brot"] {
            app.textFields["Artikel hinzufügen"].tap()
            app.textFields["Artikel hinzufügen"].typeText(item + "\n")
            waitFor(item)
        }
        // The notice above the input ("1 hinzugefügt") fades out after four seconds; audited while it is visible, it adds a
        // finding that depends on how fast the run is.
        waitUntilStaysGone(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "hinzugefügt")).firstMatch)
        try audit("Einkaufsliste")
        app.navigationBars.buttons.firstMatch.tap()

        openNotes()
        let allNotes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Alle Notizen")).firstMatch
        XCTAssertTrue(allNotes.waitForExistence(timeout: Self.timeout))
        allNotes.tap()
        XCTAssertTrue(app.navigationBars["Alle Notizen"].waitForExistence(timeout: Self.timeout))
        try audit("Notizenliste")
    }

    /// The barcode scan sheet: the field for the digits and the result of an unknown code (Strichcode).
    func testAuditBarcodeScan() throws {
        waitFor("Sprechstunde")
        try auditBarcodeScan(audit)
    }

    /// The search sheet (Suche), opened from "Planen".
    func testAuditSearch() throws {
        waitFor("Sprechstunde")
        // The return key closes the keyboard, so its suggestion bar is not part of the audit.
        openSearch(typing: "Pretest\n")
        waitFor("Pretest vorbereiten", timeout: 20)
        let filter = app.buttons["Alle"].firstMatch
        let hit = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Pretest vorbereiten")].firstMatch
        eventually("The first result is hidden behind the filter bar") { hit.exists && hit.isHittable }
        XCTAssertTrue(filter.isHittable)
        XCTAssertGreaterThanOrEqual(filter.frame.height, 43.5)
        XCTAssertLessThan(filter.frame.height, 60)
        XCTAssertGreaterThanOrEqual(hit.frame.minY, filter.frame.maxY)
        try audit("Suche")
    }
}

extension UITestCase {
    /// The barcode scan sheet in its two screens a user sees without a camera: the field for the digits, and the result of a code that is
    /// not among the own foods (the consent is declined, so nothing is sent). Erfassen › Essen › Meine Lebensmittel › "Strichcode scannen".
    /// Both sheets are closed again at the end, so the test can go on with another tab.
    func auditBarcodeScan(_ audit: (String) throws -> Void) throws {
        tab("Erfassen")
        // The tab remembers its scroll position, including a previous visit to the daily balance.
        // Quick entry is first in the log, so a missing lazy row lies above that position.
        let meal = app.buttons.matching(NSPredicate(format: "label == %@", "Essen")).firstMatch
        dragUntilClearOfBars(meal, towardsTopWhileAbsent: true, what: "Quick meal entry")
        meal.tap()
        let mealTitle = app.navigationBars["Essen"].staticTexts["Essen"].firstMatch
        XCTAssertTrue(mealTitle.waitForExistence(timeout: Self.timeout))
        // The keyboard, including its first-use typing hint, covers the starting point of a page drag.
        // Tapping the sheet title dismisses it without changing the draft or selecting a segment.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: Self.timeout))
        let typingHint = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "sliding your finger across the letters")).firstMatch
        if typingHint.exists {
            onScreen(label: "Continue").tap()
            waitUntilGone(typingHint)
        }
        mealTitle.tap()
        waitUntilGone(app.keyboards.firstMatch)
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: app.launchArguments.contains("accessibility5") ? "AX5/dark Essen" : "Essen",
                                 for: [.textClipped])
        scrollTo(app.buttons["Meine Lebensmittel"].firstMatch, maxSwipes: 16)
        selectSegment("Meine Lebensmittel")
        let row = app.buttons[AccessibilityID.FoodLookup.scanRow].firstMatch
        // At AX5 the selected source can be the last visible row. The lazy form
        // only creates the scan action once it approaches the viewport.
        scrollTo(row, maxSwipes: 16)
        row.tap()
        let field = app.textFields[AccessibilityID.FoodLookup.manualField].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout), "The scan sheet did not open")
        if app.launchArguments.contains("accessibility5") {
            let title = app.staticTexts["Strichcode-Nummer"].firstMatch
            XCTAssertTrue(title.exists)
            XCTAssertGreaterThan(title.frame.height, 36, "The sheet lost the largest accessibility text size")
        }
        try audit("Strichcode (Nummer eingeben)")

        field.tap()
        field.typeText("4012345678901")
        tapButton(AccessibilityID.FoodLookup.manualSubmit)
        let decline = app.buttons["Nicht jetzt"].firstMatch
        XCTAssertTrue(decline.waitForExistence(timeout: Self.timeout))
        scrollTo(decline, maxSwipes: 24)
        decline.tap()
        let create = app.buttons[AccessibilityID.FoodLookup.scanCreateFood].firstMatch
        scrollTo(create, maxSwipes: 16)
        waitUntilScreenIsStable()
        XCTAssertTrue(create.isHittable, "The result of the unknown code is missing")
        try audit("Strichcode (nicht gefunden)")

        // The upper sheet (scan) first, then the meal sheet below it; the covered "Abbrechen" is not hittable.
        onScreen(label: "Abbrechen").tap()
        waitUntilGone(app.buttons[AccessibilityID.FoodLookup.scanCreateFood].firstMatch)
        onScreen(label: "Abbrechen").tap()
    }

    /// Puts the hour grid of "Planen" at the current time with all content in place, so the audited part of the page does not depend on how
    /// fast the demo data arrived.
    ///
    /// Why: `DayGridScreen.scrollToNowOnOpening` aligns the grid for three seconds after the first measurement, and that window starts
    /// behind the welcome cover while the demo data is still being created. On a slow runner the cards above the grid (the merge
    /// suggestion, the capacity lines) arrive after the window; the page then stays about 140 pt short of the aligned offset (CI run
    /// 47474322615: now line at 513 pt instead of 376 pt, "Projektwoche" straddling the lower edge of the control row at y 155 to 183 pt).
    /// The contrast check measures a text that straddles the glass of a bar against the glass, and that finding is neither a colour
    /// defect nor covered by `SystemBarOverlap` (half of the element must lie in the band, and the control row is not a navigation bar in
    /// the accessibility tree). "Heute" aligns again (PL4b, `NowMarkerUITests`), and the content is complete by now, so a trip to tomorrow
    /// and back ends in the same state on every run: the all-day pill lies completely behind the navigation bar, as on a fast machine.
    ///
    /// Measured on 2026-12-05 with the demo data delayed by 6 s (a temporary delay in `DemoData`, removed again), two repetitions per cell,
    /// frames in pt on the 874 pt screen of the pool simulator (now line = frame of the capsule "Jetzt, …"):
    ///
    ///                              fast start       delayed start     delayed start + this helper
    ///     Planen (Tag), 09:30      367 (pill 17)    596 (pill 246)    367 (pill 17)
    ///     AX5/dark Planen, 09:30   367 (pill -910)  2020 (pill 742)   368 (pill -910)
    ///     Planen (Abend), 19:30    416              766               416
    ///     AX5/dark Planen (Abend)  416              5400              416
    ///
    /// So every audit that opens "Planen" right after the start (the four above) depends on the timing of the demo data, and the helper
    /// brings each of them to the state of the fast start. The evening runs scroll on by drags (`dragUntilHittable`) from that offset; the
    /// end offset follows the start offset (AX5 evening: 2890 pt delayed, 2141 to 2180 pt aligned and fast), so they align first as well.
    /// The drags themselves were not deterministic: at the default size the end offset of the evening run was 1077 or 1172 pt in fast and in
    /// aligned repetitions alike (at 1077 pt the all-day pill lies completely behind the navigation bar). The helper removes the dependence
    /// on the demo data, not that spread; the evening run places the leftover row at a fixed position after it
    /// (`dragPage(toPlace:atTopBelowNavigationBar:)`).
    /// "Nächster Tag" and "Heute" are plain bar buttons also in the largest text size.
    func alignDayGridToNow(file: StaticString = #filePath, line: UInt = #line) {
        tapButton("Nächster Tag", file: file, line: line)
        waitForDayCaption("Morgen", file: file, line: line)
        tapButton("Heute", file: file, line: line)
        waitForDayCaption("Heute", file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
    }

    /// One drag of a fixed length (no inertia) that moves the content of the page down (`towardsTop`) or up. `inUpperHalf` starts the
    /// drag in the upper half of the screen, for pages with a panel over their lower half ("Ohne Uhrzeit" of the day plan, 270 pt high
    /// in the largest text size): a drag that starts on the panel does not scroll the page.
    func dragPage(towardsTop: Bool, inUpperHalf: Bool = false) {
        let from = inUpperHalf ? (towardsTop ? 0.3 : 0.52) : (towardsTop ? 0.35 : 0.7)
        let to = inUpperHalf ? (towardsTop ? 0.6 : 0.22) : (towardsTop ? 0.65 : 0.4)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
    }

    /// Drags the page up in steps of the same length until the element exists and can be hit (at most 40 steps). For rows of a list
    /// that the system builds only when they come near the screen, so `dragUntilHittable` cannot ask for their frame yet.
    func dragUpUntilHittable(_ element: XCUIElement) {
        var steps = 0
        while !(element.exists && element.isHittable), steps < 40 {
            dragPage(towardsTop: false)
            steps += 1
        }
    }

    /// Drags the page in steps of the same length until the element can be hit (at most 40 steps): down while the middle of the element
    /// lies in the upper half of the screen (above it or behind the header), up otherwise. The drags start in the upper half of the
    /// screen (see `dragPage`). A step (262 pt) is shorter than the band in which the middle of a row can be hit, so no step skips it.
    func dragUntilHittable(_ element: XCUIElement) {
        var steps = 0
        while !element.isHittable, steps < 40 {
            dragPage(towardsTop: element.frame.midY < app.frame.midY, inUpperHalf: true)
            steps += 1
        }
    }

    /// One drag that moves the content of the page by `delta` pt (positive: down) and ends without inertia: slow, and the finger rests on
    /// the end point before it is lifted. The drag is longer than `delta` by the touch slop of the scroll view, which the content does not
    /// follow. It starts in the upper half of the screen like `dragPage` (a panel over the lower half does not scroll the page).
    func dragPageSlowly(by delta: CGFloat) {
        let height = app.frame.height
        let travel = min(abs(delta) + Self.touchSlop, height * 0.4)
        let startY = delta > 0 ? height * 0.25 : height * 0.52
        let endY = delta > 0 ? startY + travel : startY - travel
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY / height))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: endY / height)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Moves the page until the top of `marker` lies `distance` pt below the lower edge of the navigation bar (negative: behind it), at
    /// most 12 drags, tolerance 4 pt. Each drag is slow and has no inertia (`dragPageSlowly`) and is followed by a wait until the page has
    /// settled, so the end state is the same on every run. Drags of a fixed length (`dragPage`) carry the page a different distance each
    /// time, and a loop that stops as soon as the element can be hit (`dragUntilHittable`) stops wherever the last drag ended.
    ///
    /// Measured on 2026-12-06 (the evening audits of "Planen", frames in pt on the 874 pt screen of the pool simulator, navigation bar
    /// down to 116 pt; now line = frame of the capsule "Jetzt, …", row = top of "Unerledigtes verschieben"):
    ///
    ///                              drags until hittable (6 runs)                 placement at -2 (5 runs)
    ///     Planen (Abend)           now line 1172 (5x) and 1078 (1x), row 114/20   now line 1172, row 114 (5x)
    ///     AX5/dark Planen (Abend)  now line 2080 to 2472, row -152 to 239         now line 2346, row 114 (5x)
    ///
    /// Placing the row at 16 pt below the bar (row at 132 to 136 pt) gave a nearly identical end state every time as well, and the
    /// default-size audit of that state failed in 8 of 9 runs: 7 times "Audit failed to complete in time" (three attempts of 15 s each) and
    /// once with an unlabelled "Potentially inaccessible text" finding, at host loads between 3 and 33. In alternation with two of
    /// them, four runs of the old drags (row at 114, 114, 114 and 271 pt) passed at similar loads. The state with the row at 114 pt is the
    /// one that 5 of 6 runs of the old drags ended in, and 10 of 10 runs with the placement passed in it. The cause of the audit time at
    /// 132 pt is not known; the position is chosen, not derived.
    func dragPage(toPlace marker: XCUIElement, atTopBelowNavigationBar distance: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let navigationBar = app.navigationBars.firstMatch
        let target = (navigationBar.exists ? navigationBar.frame.maxY : 0) + distance
        for _ in 0..<12 {
            let delta = target - marker.frame.minY
            if abs(delta) <= 4 { return }
            dragPageSlowly(by: delta)
            waitUntilScreenIsStable(file: file, line: line)
        }
        XCTFail("The page did not reach the intended position within 12 drags (top of the element at \(marker.frame.minY), target \(target))", file: file, line: line)
    }

    /// The distance a finger moves before a scroll view starts to follow it; the content lags behind the finger by about this much.
    static let touchSlop: CGFloat = 10

    /// True when the element can be hit and its whole frame lies between the navigation bar and the tab bar. `isHittable` alone is true
    /// as soon as a sliver of the element shows; a tap then goes to a point the bar covers (measured in the largest text size: a button
    /// of 126 pt with 11 pt in front of the tab bar, a row of 406 pt with its middle behind the navigation bar).
    func isClearOfBars(_ element: XCUIElement) -> Bool {
        // The list can already expose the frame of a prefetched cell outside the
        // window. Asking iOS for an activation point there fails the test immediately.
        guard element.exists else { return false }
        let frame = element.frame
        guard !frame.isEmpty, app.frame.intersects(frame) else { return false }
        let navigationBar = app.navigationBars.firstMatch
        let tabBar = app.tabBars.firstMatch
        let top = navigationBar.exists ? navigationBar.frame.maxY : 0
        let bottom = tabBar.exists ? tabBar.frame.minY : app.frame.maxY
        return frame.minY >= top && frame.maxY <= bottom && element.isHittable
    }

    /// Drags the page in steps of the same length until the whole element lies between the bars (at most 40 steps): down while the
    /// middle of the element lies in the upper half of the screen, up otherwise; `towardsTopWhileAbsent` is the direction while a lazy
    /// list has not built the element yet. A step (262 pt) is shorter than the band the frame of an element up to 400 pt high can take
    /// between the bars (the window of 675 pt minus its height), so no step skips it.
    func dragUntilClearOfBars(_ element: XCUIElement, towardsTopWhileAbsent: Bool, what: String, file: StaticString = #filePath, line: UInt = #line) {
        var steps = 0
        while !isClearOfBars(element), steps < 40 {
            let towardsTop = element.exists ? element.frame.midY < app.frame.midY : towardsTopWhileAbsent
            dragPage(towardsTop: towardsTop, inUpperHalf: true)
            steps += 1
        }
        XCTAssertTrue(isClearOfBars(element), "\(what) is not reachable between the bars by scrolling", file: file, line: line)
    }
}

/// The leftover row and section ("Unerledigtes verschieben", "Unerledigt von heute") exist only after the end of work. In the
/// standard run (09:30) they never show, so they get their own run with the clock pinned to 19:30 (today is a working day in the
/// UI test mode, so the result does not depend on the weekday). `LeftoverLine` has to wrap at accessibility sizes: the large text
/// variant checks that.
@MainActor
class EveningAuditCase: UITestCase {
    override var extraLaunchArguments: [String] { UITestCase.eveningClockArguments }

    /// Where the top of the leftover row lies in the audited state, relative to the lower edge of the navigation bar: 2 pt behind it, which
    /// puts the row in the first line below the bar (see `dragPage(toPlace:atTopBelowNavigationBar:)` for the measurements behind it).
    static let leftoverRowOffsetBelowNavigationBar: CGFloat = -2

    /// "Planen" (capacity card with the leftover row) and "Tagesabschluss" (leftover section) in one launch.
    func auditLeftovers(planScreen: String, eveningScreen: String, audit: (String) throws -> Void) throws {
        try auditLeftoverPlan(screen: planScreen, audit: audit)
        try auditLeftoverWrapUp(screen: eveningScreen, audit: audit)
    }

    /// "Planen" with the capacity card and its leftover row.
    func auditLeftoverPlan(screen: String, audit: (String) throws -> Void) throws {
        // The hour grid scrolls to "now" (19:30), which moves the capacity card with the leftover row above the visible part:
        // the row exists in the tree but is not on screen, and the audit only sees what is shown. The page is moved down in drags
        // of a fixed length (a swipe ends in inertia that differs from run to run, which showed other parts of the grid each time).
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Unerledigtes verschieben")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "The leftover row is missing at 19:30")
        // The drags below start from the offset the grid has now, so the end position inherits it: align first (see `alignDayGridToNow`).
        alignDayGridToNow()
        dragUntilHittable(row)
        XCTAssertTrue(row.isHittable, "The leftover row cannot be scrolled into view")
        // `dragUntilHittable` stops as soon as a sliver of the row shows, and a drag ends in inertia, so the end state differed from run to
        // run (see `dragPage(toPlace:atTopBelowNavigationBar:)`); the placement makes it the same every time.
        dragPage(toPlace: row, atTopBelowNavigationBar: Self.leftoverRowOffsetBelowNavigationBar)
        try audit(screen)
    }

    /// "Tagesabschluss" with the section of the leftover tasks.
    func auditLeftoverWrapUp(screen: String, audit: (String) throws -> Void) throws {
        tab("Erfassen")
        // In the large text size the entry lies below the fold of the list: scroll until a match can be tapped.
        let entries = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Tagesabschluss.*"))
        var opened = false
        for _ in 0..<12 where !opened {
            if let entry = entries.allElementsBoundByIndex.first(where: { $0.isHittable }) {
                entry.tap()
                opened = true
            } else {
                dragPage(towardsTop: false)
            }
        }
        XCTAssertTrue(opened, "The entry Tagesabschluss is not reachable by scrolling")
        XCTAssertTrue(app.navigationBars["Tagesabschluss"].waitForExistence(timeout: Self.timeout))
        let leftovers = app.staticTexts["Unerledigt von heute"].firstMatch
        let move = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Unerledigtes verschieben")).firstMatch
        // At AX5 the header can be visible while the entire action is still below the fold.
        dragUntilClearOfBars(move, towardsTopWhileAbsent: false, what: "Move unfinished tasks")
        waitUntilScreenIsStable()
        XCTAssertTrue(leftovers.exists && isClearOfBars(move))
        try audit(screen)
    }
}

/// The two screens of the evening run are tests of their own, each with a fresh launch: the audit of "Planen" at 19:30 gave up after about 17 s
/// ("Audit failed to complete in time", run 47241182247 of 2026-12-04) and the audit of "Tagesabschluss" should not inherit the
/// state of that run.
final class AccessibilityAuditEveningUITests: EveningAuditCase {
    func testAuditLeftoversInTheEvening() throws {
        try auditLeftoverPlan(screen: "Planen (Abend)") { try AuditAllowlist.audit(app, screen: $0, for: .all) }
    }

    func testAuditWrapUpInTheEvening() throws {
        try auditLeftoverWrapUp(screen: "Tagesabschluss (Abend)") { try AuditAllowlist.audit(app, screen: $0, for: .all) }
    }
}

final class AccessibilityAuditEveningLargeTextUITests: EveningAuditCase {
    override var extraLaunchArguments: [String] { super.extraLaunchArguments + ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] }

    func testAuditLeftoversInTheEveningLargestTextAndDark() throws {
        try auditLeftovers(planScreen: "AX5/dark Planen (Abend)", eveningScreen: "AX5/dark Tagesabschluss (Abend)") {
            try AuditAllowlist.audit(app, screen: $0, for: [.textClipped, .contrast])
        }
    }
}
