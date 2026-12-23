import XCTest

/// The central capsule with "Rückgängig" (plan 2026-12-07, UNDO-5/UNDO-6): it appears where the user ticks a task off, also in the
/// plan and in sheets, and undoing brings the task back to its day or its due date. The UI test mode keeps the capsule on screen
/// (no five-second timer), so a tap does not race the time; the timer itself is covered by the unit tests of `UndoCenter`.
final class UndoCapsuleUITests: UITestCase {
    /// Pin the date as well as the hour: a run can cross midnight between completing and restoring a reminder.
    override var extraLaunchArguments: [String] { ["-TagwerkUITestNow", "2026-12-14T09:30"] }

    private var undoButtons: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")) }

    /// Creates a local task through "Neue Aufgabe" in "Aufgaben".
    private func createLocalTask(_ title: String) {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        typeIn("Titel", text: title)
        tapButton("Hinzufügen")
        // A task without a due date sits at the end of the list, which builds its rows only when scrolled to; callers scroll to it.
        waitUntilGone(app.textFields["Titel"].firstMatch)
    }

    /// The title of a row of the plan's list that is on screen (the capsule shows the same title, but outside a list row).
    private func hittableRow(_ title: String) -> XCUIElement? {
        app.cells.staticTexts.matching(NSPredicate(format: "label == %@", title)).allElementsBoundByIndex
            .first { $0.exists && $0.isHittable }
    }

    /// Scrolls the day list until the row with this title is on screen; tasks without a time sit below the timeline.
    private func scrollToRow(_ title: String, message: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.cells.staticTexts.matching(NSPredicate(format: "label == %@", title)).firstMatch
        // The list preloads off-screen rows. Both runs found the title at y=877 on an 874 pt screen.
        // Allow a restored row to reappear, then scroll until its title can actually be pressed.
        for _ in 0..<8 {
            if hittableRow(title) != nil { return }
            if row.waitForExistence(timeout: 1), hittableRow(title) != nil { return }
            let towardsTop = row.exists && row.frame.midY < app.frame.midY
            dragPage(towardsTop: towardsTop)
        }
        eventually(message, file: file, line: line) { self.hittableRow(title) != nil }
    }

    /// The plan of tomorrow as a list (the grid hides tasks without a time). The toggle is waited for, because it is not hittable while
    /// the page is still moving to the next day.
    ///
    /// The toggle is tapped only once its whole frame lies between the bars: `isHittable` is already true when a sliver of the button
    /// shows, and the tap then goes to its middle, which the navigation bar covers (see `isClearOfBars`). In CI runs 48941402178,
    /// 48949330838 and 48970944589 (2 of 8) the tap had no effect, the page stayed a grid ("Als Liste zeigen" in the tree of the failure),
    /// and the test dragged the grid eight times for a row that only the list shows ("The planned task is not on tomorrow's page");
    /// in run 48977341999 four taps in a row on the same spot did nothing, with no drag in between. The tap is repeated until the button
    /// has turned into "Als Stundenraster zeigen".
    private func showTomorrowInThePlan() {
        tab("Planen")
        if !app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH[c] 'Morgen'")).allElementsBoundByIndex.contains(where: \.isHittable) {
            tapButton("Nächster Tag")
        }
        waitForDayCaption("Morgen")
        // The grid starts scrolled to the current time, which can leave the toggle above the screen: scroll back to it.
        let toggle = app.buttons["Als Liste zeigen"].firstMatch
        let listShown = app.buttons["Als Stundenraster zeigen"].firstMatch
        guard toggle.waitForExistence(timeout: 5) else { return }
        for attempt in 1...4 {
            _ = try? Self.unstableElements(of: app, timeout: 4)
            var drags = 0
            while !isClearOfBars(toggle), !listShown.exists, drags < 8 {
                dragPage(towardsTop: toggle.exists ? toggle.frame.midY < app.frame.midY : true, inUpperHalf: true)
                drags += 1
            }
            if isClearOfBars(toggle) { toggle.tap() }
            // The list counts once it has stayed: the page must not fall back to the grid when it has finished arriving.
            if listShown.waitForExistence(timeout: 3) {
                _ = try? Self.unstableElements(of: app, timeout: 4)
                if listShown.exists { return }
            }
            print("The day did not switch to the list after tap \(attempt) of 4, trying again")
        }
    }

    /// Drags the open menu of a plan row up by itself. The menu opens above or below the row, wherever there is room, and is cut off
    /// at its lower edge, so a drag at a fixed place on the screen can start beside it and move the list behind it instead: in CI run
    /// 48228281998 the menu ended at 598 pt of 874 pt and the drag started at 612 pt, six times, in both attempts. The drag starts on
    /// the lowest entry of the menu that can be hit. Returns `false` when no menu is found, so the caller can fall back to the page.
    private func dragOpenMenuUp() -> Bool {
        // "Ausplanen" is in the menu of a planned row only, not in the day list behind it.
        let menu = app.collectionViews.containing(NSPredicate(format: "label == %@", "Ausplanen")).firstMatch
        guard menu.exists else { return false }
        let lowest = menu.buttons.allElementsBoundByIndex.filter { $0.exists && $0.isHittable }.max { $0.frame.midY < $1.frame.midY }
        guard let lowest else { return false }
        let distance = min(250, lowest.frame.midY - menu.frame.minY - 20)
        guard distance > 40 else { return false }
        let start = lowest.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)))
        return true
    }

    /// The owner's case: a task planned for a day, ticked off in "Planen" with the menu of its row. The capsule shows, the row is gone,
    /// and "Rückgängig" puts the task back on that day.
    func testCompletingAPlannedTaskInThePlanOffersUndoAndBringsItBackToItsDay() {
        createLocalTask("UI-Test Plan Erledigt")
        // The menu of the row plans it for tomorrow; the source stays unchanged.
        let created = app.descendants(matching: .any)[AccessibilityID.Tasks.row("UI-Test Plan Erledigt")]
        scrollClearOfTabBar(created).press(forDuration: 1.0)
        onScreen(label: "Morgen").tap()

        tab("Planen")
        waitFor("Sprechstunde")
        showTomorrowInThePlan()
        scrollToRow("UI-Test Plan Erledigt", message: "The planned task is not on tomorrow's page")

        hittableRow("UI-Test Plan Erledigt")?.press(forDuration: 1.0)
        // The menu of a plan row is taller than the screen: its last entry starts below the lower edge (CI diagnostics: frame
        // y 849 on an 874 pt screen) and is reached by scrolling the menu.
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        var drags = 0
        while drags < 6 {
            let entry = app.buttons.matching(NSPredicate(format: "label == %@", "Erledigt")).allElementsBoundByIndex
                .first { $0.exists && $0.frame.width > 100 }
            if let entry, entry.isHittable {
                entry.tap()
                break
            }
            if !dragOpenMenuUp() { dragPage(towardsTop: false) }
            drags += 1
        }
        XCTAssertLessThan(drags, 6, "The entry \"Erledigt\" of the row menu could not be scrolled into reach")
        XCTAssertTrue(undoButtons.firstMatch.waitForExistence(timeout: Self.timeout), "No capsule with \"Rückgängig\" after ticking off in the plan")
        eventually("The ticked task is still in the day list") { self.hittableRow("UI-Test Plan Erledigt") == nil }

        undoButtons.firstMatch.tap()
        scrollToRow("UI-Test Plan Erledigt", message: "The task did not come back to the day it was planned for")
        XCTAssertTrue(undoButtons.firstMatch.waitForNonExistence(timeout: Self.timeout), "The capsule stayed after \"Rückgängig\"")
    }

    /// The owner's second case: a repeating reminder moves on to its next date when it is ticked off; "Rückgängig" puts the earlier
    /// date back. In the same run, exactly one capsule serves all tabs: after changing to "Planen" there is one button, not two.
    func testUndoOfARepeatingReminderRestoresItsDueDate_andOneCapsuleServesAllTabs() {
        tab("Aufgaben")
        let row = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Karteikarten")].firstMatch
        // The row can sit behind the floating tab bar after a fresh launch (the entry rows above it take the space): a swipe there
        // would hit the bar. Scroll it clear of the bar first.
        _ = scrollClearOfTabBar(row)
        XCTAssertTrue(row.label.contains("fällig heute"), "The reminder is not due today: \(row.label)")

        row.swipeRight()
        tapButton("Erledigt")
        XCTAssertTrue(undoButtons.firstMatch.waitForExistence(timeout: Self.timeout), "No capsule after ticking off")

        // One capsule on the topmost surface, whichever tab is shown.
        tab("Planen")
        eventually("There is not exactly one \"Rückgängig\" after changing the tab") { self.undoButtons.count == 1 }
        tab("Aufgaben")
        eventually("There is not exactly one \"Rückgängig\" back in the task list") { self.undoButtons.count == 1 }

        undoButtons.firstMatch.tap()
        let restored = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Karteikarten")].firstMatch
        scrollTo(restored)
        eventually("The due date did not come back: \(restored.label)") { restored.label.contains("fällig heute") }
    }

    /// The search sheet stays open after "Erledigt" of a hit: the capsule belongs inside it, and "Rückgängig" opens the task again.
    func testCompletingAHitInTheSearchOffersUndoInsideTheSheet() throws {
        createLocalTask("UI-Test Suche Erledigt")
        openSearch(typing: "Suche Erledigt")
        let hit = app.descendants(matching: .any)[AccessibilityID.Tasks.row("UI-Test Suche Erledigt")].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 20), "The task is not among the hits")
        hit.press(forDuration: 1.0)
        onScreen(label: "Erledigt").tap()

        let undo = undoButtons.firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: Self.timeout), "No capsule inside the search sheet")
        XCTAssertTrue(undo.isHittable, "The capsule is hidden behind the search sheet")
        try Self.exportLayout(app, screen: "Suche › Rückgängig")
        undo.tap()
        XCTAssertTrue(undoButtons.firstMatch.waitForNonExistence(timeout: Self.timeout), "The capsule stayed after \"Rückgängig\"")

        // The task is open again: its menu offers "Erledigt" once more.
        hit.press(forDuration: 1.0)
        _ = onScreen(label: "Erledigt")
    }

    /// "Erledigt" in the sheet of a time block leaves the sheet open: the capsule shows inside it, and "Rückgängig" brings the task back
    /// into the sheet.
    func testCompletingTheLinkedTaskInTheTimeBlockSheetOffersUndoInsideTheSheet() {
        // A time block through the task editor, "Geplant" › "Zeitblock hinzufügen" (like PlanUITests).
        waitFor("Sprechstunde")
        tab("Aufgaben")
        let task = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Literatur sichten")]
        XCTAssertTrue(task.waitForExistence(timeout: Self.timeout), "The task row is missing")
        dragPage(towardsTop: false)
        let save = app.buttons["Sichern"].firstMatch
        var attempts = 0
        while !save.exists && attempts < 3 {
            if !task.isHittable { dragPage(towardsTop: false) }
            if task.isHittable { task.tap() }
            _ = save.waitForExistence(timeout: Self.timeout / 2)
            attempts += 1
        }
        XCTAssertTrue(save.exists, "The task editor did not open")
        let addBlock = app.buttons["Zeitblock hinzufügen"].firstMatch
        scrollTo(addBlock)
        addBlock.tap()
        tapButton("Sichern")
        tab("Planen")

        let block = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Literatur sichten, ")).firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: Self.timeout), "The time block is not in the day")
        block.tap()
        let done = app.buttons["Erledigt"].firstMatch
        scrollTo(done)
        done.tap()

        let undo = undoButtons.firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: Self.timeout), "No capsule inside the sheet of the time block")
        XCTAssertTrue(undo.isHittable, "The capsule is hidden behind the sheet")
        undo.tap()
        XCTAssertTrue(app.buttons["Aufgabe zeigen"].firstMatch.waitForExistence(timeout: Self.timeout),
                      "The task did not come back into the sheet of the block")
    }
}
