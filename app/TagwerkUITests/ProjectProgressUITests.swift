import XCTest

/// Shared steps of the project progress UI tests. The tests are split over two classes (`ProjectProgressUITests`: overview, project
/// page contents and the "+"; `ProjectProgressPageUITests`: time, status history and period of the project page) so the shards of
/// the UI test job can balance them (`ui-test-durations.txt`).
@MainActor
class ProjectProgressUITestCase: UITestCase {
    func openOverview(file: StaticString = #filePath, line: UInt = #line) {
        tab("Aufgaben", file: file, line: line)
        let entry = app.buttons[AccessibilityID.ProjectProgress.entryRow].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: Self.timeout), "The row Projektfortschritt is missing", file: file, line: line)
        entry.tap()
        XCTAssertTrue(app.navigationBars["Projektfortschritt"].waitForExistence(timeout: Self.timeout),
                      "The overview did not open", file: file, line: line)
    }

    func row(_ title: String) -> XCUIElement {
        app.descendants(matching: .any)[AccessibilityID.ProjectProgress.row(title)].firstMatch
    }

    /// Waits for an element whose label or value contains the text (a sentence of the page is one element with more words).
    func waitForText(containing text: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)
        let element = app.descendants(matching: .any).matching(predicate).firstMatch
        // The list creates rows near the screen only: scroll in small steps until the sentence is there.
        var swipes = 0
        while !element.waitForExistence(timeout: 2), swipes < 10 {
            dragPage(towardsTop: false)
            swipes += 1
        }
        XCTAssertTrue(element.exists, "\(text) did not appear", file: file, line: line)
    }

    func openProject(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let project = row(title)
        scrollTo(project, what: "The project \(title)", file: file, line: line)
        project.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: Self.timeout), "The page of \(title) did not open",
                      file: file, line: line)
    }

    /// Project tests normally start at the top or visit sections in page order.
    func scrollTo(_ element: XCUIElement, position: ScrollTargetPosition = .below, what: String,
                  file: StaticString = #filePath, line: UInt = #line) {
        dragUntilExistsAndHittable(element, position: position, what: what, file: file, line: line)
    }
}

/// The project progress (#332): the overview in "Aufgaben", the contents of the page of one project and the "+" on it. The UI test mode serves fixed projects
/// (`ProjectProgressSources.demo`): "Beispiel-Projekt" (GitHub), "Privat & Haushalt" and "Studium" (reminder lists) and "Lokal";
/// "Studium" has had no movement for three weeks.
final class ProjectProgressUITests: ProjectProgressUITestCase {
    override var extraLaunchArguments: [String] {
        name.contains("DeadlineForecast") ? ["-TagwerkUITestForecast", "-TagwerkUITestNow", "2026-12-14T09:30"] : []
    }

    func testDeadlineForecastUsesProjectItemsAndStandardDurationOnlyOnRequest() {
        openOverview()
        openProject("Beispiel-Projekt")
        let entry = app.buttons[AccessibilityID.Forecast.entry].firstMatch
        scrollTo(entry, what: "Project forecast")
        eventually("Project demand should include both estimates and one unknown issue") {
            entry.label.contains("6 h") && entry.label.contains("Fehlende Schätzungen · 1")
        }
        entry.tap()
        let summary = app.descendants(matching: .any)[AccessibilityID.Forecast.summary].firstMatch
        XCTAssertTrue(summary.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(summary.label.contains("Beispiel-Projekt"))
        let simulate = app.switches[AccessibilityID.Forecast.simulation].firstMatch
        scrollTo(simulate, what: "Missing estimate simulation")
        XCTAssertEqual(simulate.value as? String, "0")
        tapSettingsSwitch(simulate)
        eventually("The overdue issue should now show a shortfall") {
            summary.label.contains("30 min") && summary.label.contains("Simulation mit Standarddauer")
        }
        tapButton("Schließen")
        waitUntilGone(app.navigationBars["Fristenprognose"])
        eventually("Closing the sheet should reset the simulation") {
            entry.label.contains("6 h") && !entry.label.contains("Simulation mit Standarddauer")
        }

        entry.tap()
        XCTAssertTrue(summary.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(summary.label.contains("6 h") && !summary.label.contains("Simulation mit Standarddauer"), summary.label)
        scrollTo(simulate, what: "Simulation after reopening the forecast")
        XCTAssertEqual(simulate.value as? String, "0")
    }

    func testOverviewOpensFromTasksAndListsEverySource() {
        openOverview()
        for title in ["Lokal", "Beispiel-Projekt", "Privat & Haushalt", "Studium"] {
            // The overview sorts by activity, independently of the order checked here.
            scrollTo(row(title), position: .unknown, what: "The project \(title)")
        }
    }

    func testSourceFilterNarrowsTheList() {
        openOverview()
        XCTAssertTrue(row("Beispiel-Projekt").waitForExistence(timeout: Self.timeout))
        selectSegment("Erinnerungen")
        XCTAssertTrue(row("Studium").waitForExistence(timeout: Self.timeout), "A reminder list vanished with the filter Erinnerungen")
        waitUntilGone(row("Beispiel-Projekt"))
        XCTAssertFalse(row("Lokal").exists, "The local tasks must not show under Erinnerungen")
        selectSegment("Remote")
        XCTAssertTrue(row("Beispiel-Projekt").waitForExistence(timeout: Self.timeout))
        waitUntilGone(row("Studium"))
        selectSegment("Alle")
        scrollTo(row("Studium"), what: "The reminder list after clearing the filter")
    }

    func testOverviewSearchCombinesWithTheSelectedSource() {
        openOverview()
        selectSegment("Erinnerungen")
        let field = adaptiveListSearchField
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("studium\n")
        XCTAssertTrue(row("Studium").waitForExistence(timeout: Self.timeout))
        waitUntilGone(row("Privat & Haushalt"))
        replaceText(of: field, with: "Beispiel\n")
        waitUntilGone(row("Studium"))
        XCTAssertFalse(row("Beispiel-Projekt").exists)
        selectSegment("Alle")
        XCTAssertTrue(row("Beispiel-Projekt").waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(row("Lokal").exists)
    }

    func testOverviewSearchRespectsSourceFilter() {
        openOverview()
        selectSegment("Erinnerungen")
        let field = adaptiveListSearchField
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout), "The projects have no search field")
        field.tap()
        field.typeText("beispiel\n")

        let empty = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "beispiel")).firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: Self.timeout), "The empty search does not show the query")
        XCTAssertFalse(row("Beispiel-Projekt").exists, "Search showed a project from another source")

        replaceText(of: field, with: "studium\n")
        XCTAssertTrue(row("Studium").waitForExistence(timeout: Self.timeout), "Search did not find the matching reminder list")
        XCTAssertFalse(row("Privat & Haushalt").exists, "Search showed a project whose name does not match")
        XCTAssertFalse(empty.exists, "The empty search message stayed after a match")
    }

    func testProjectWithoutMovementIsMarkedAsResting() {
        openOverview()
        let active = row("Beispiel-Projekt")
        scrollTo(active, what: "The active project")
        XCTAssertFalse(active.label.contains("ruht"), "An active project is marked as resting")
        let studies = row("Studium")
        scrollTo(studies, what: "The resting project")
        XCTAssertTrue(studies.label.contains("ruht seit"), "The resting project does not say so: \(studies.label)")
    }

    func testProjectPageShowsChartCountsAndOpenItems() {
        openOverview()
        openProject("Beispiel-Projekt")
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.ProjectProgress.figures].firstMatch.waitForExistence(timeout: Self.timeout),
                      "The figures are missing")
        let chart = app.descendants(matching: .any)[AccessibilityID.ProjectProgress.chart].firstMatch
        scrollTo(chart, what: "The weekly chart")
        waitUntilScreenIsStable()
        let shortcut = app.buttons["project.showOpen"]
        dragUntilClearOfBars(shortcut, towardsTopWhileAbsent: true, what: "The shortcut to open items")
        shortcut.tap()
        let blocked = app.descendants(matching: .any)["App-Sperre im Fokus-Modus"].firstMatch
        eventually("The shortcut did not reach the blocked issue") { blocked.exists && blocked.isHittable }
        XCTAssertTrue(app.staticTexts["Blockiert"].firstMatch.exists || app.staticTexts["BLOCKIERT"].firstMatch.exists,
                      "The group of blocked items is missing")
    }

    func testProjectPageOfAReminderListHasItsFootnote() {
        openOverview()
        openProject("Studium")
        waitForText(containing: "Gelöschte Erinnerungen fehlen im Verlauf")
    }

    // MARK: "+" on the project page (#348)

    private var newTaskButton: XCUIElement { app.buttons[AccessibilityID.ProjectProgress.newTask].firstMatch }

    func testProjectPageOfTheLocalTasksCreatesALocalTask() {
        openOverview()
        openProject("Lokal")
        XCTAssertTrue(newTaskButton.waitForExistence(timeout: Self.timeout), "The page has no \"+\"")
        XCTAssertEqual(newTaskButton.label, "Aufgabe anlegen")
        newTaskButton.tap()
        XCTAssertTrue(app.navigationBars["Neue Aufgabe"].waitForExistence(timeout: Self.timeout), "\"Neue Aufgabe\" did not open")
        XCTAssertTrue(app.buttons["Lokal"].firstMatch.isSelected, "The sheet does not start with the source \"Lokal\"")
    }

    func testProjectPageOfAReminderListCreatesAReminder() {
        openOverview()
        openProject("Studium")
        XCTAssertTrue(newTaskButton.waitForExistence(timeout: Self.timeout), "The page has no \"+\"")
        XCTAssertEqual(newTaskButton.label, "Aufgabe anlegen")
        newTaskButton.tap()
        XCTAssertTrue(app.navigationBars["Neue Aufgabe"].waitForExistence(timeout: Self.timeout), "\"Neue Aufgabe\" did not open")
        XCTAssertTrue(app.buttons["Erinnerung"].firstMatch.isSelected, "The sheet does not start with the source \"Erinnerung\"")
    }

    func testProjectPageOfAGitHubProjectHasNoPlusWithoutAGitHubAccount() {
        // The UI test mode has no GitHub account, so no issue can be created: the page offers no "+" at all.
        openOverview()
        openProject("Beispiel-Projekt")
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.ProjectProgress.figures].firstMatch.waitForExistence(timeout: Self.timeout),
                      "The page did not load")
        XCTAssertFalse(newTaskButton.exists, "A page that cannot create an issue shows a \"+\"")
    }
}


extension UITestCase {
    enum ScrollTargetPosition { case above, below, unknown }

    /// Use the expected position only until the lazy list supplies a frame. Lists with a restored offset
    /// (such as the reading plan) can start on either side of the target.
    func dragUntilExistsAndHittable(_ element: XCUIElement, position: ScrollTargetPosition = .unknown, what: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let screen = app.frame
        // For an unknown starting offset, search below, retrace those steps, then search equally far above.
        let searchRadius = 8
        let maxDrags = 3 * searchRadius
        for step in 0...maxDrags {
            let frame = element.exists ? element.frame : .null
            // A prefetched row outside the window has no safe activation point yet.
            if !frame.isEmpty, screen.intersects(frame), element.isHittable { return }
            guard step < maxDrags else { break }
            let towardsTop: Bool
            if !frame.isEmpty {
                towardsTop = frame.midY < screen.midY
            } else {
                switch position {
                case .above: towardsTop = true
                case .below: towardsTop = false
                case .unknown: towardsTop = step >= searchRadius
                }
            }
            dragPage(towardsTop: towardsTop)
        }
        XCTFail("\(what) is not reachable by scrolling", file: file, line: line)
    }

    /// Drags the page in small steps until no text or row is covered by less than half by the navigation bar or the tab bar. The
    /// contrast check measures a line that straddles the edge of a bar partly against the glass of the bar and reports a real failure;
    /// only text that a bar covers by half or more is accepted (`SystemBarOverlap`). Where a list happens to stop after the drags depends
    /// on timing, so the part of the page the audit looks at is moved until the row at each edge is mostly under the bar or clear of it.
    /// The page is dragged up first; when a step does not move it (the list stands at its end), the steps go down instead.
    /// Only texts and rows lower than `tallestElement` count (120 pt; containers such as the list are as high as the screen). The day list
    /// at AX5 passes half the screen height, as its rows reach about 400 pt there ("Literatur sichten": 125 pt, run 48381120357). The project
    /// page keeps 120 pt: with half the screen its large rows at AX5 counted as well, and in both attempts of UI shard 2 of run 48524299425
    /// the status history could no longer be reached by scrolling afterwards.
    /// Pass the lower edge of any controls below the navigation bar when they also cover the scrolling content.
    func scrollPageClearOfBarEdges(tallestElement: CGFloat = 120, topOverlayBottom: CGFloat? = nil,
                                   keepingVisible anchor: XCUIElement? = nil) {
        let screen = app.windows.firstMatch.frame
        let top = max(app.navigationBars.firstMatch.frame.maxY, topOverlayBottom ?? screen.minY)
        let topOverlay = CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: top - screen.minY)
        let tabBar = app.tabBars.firstMatch.frame
        var towardsEnd = true
        var previous: CGRect?
        for _ in 0..<16 {
            guard let snapshot = try? app.snapshot(),
                  let covered = Self.partlyCoveredFrame(in: snapshot, bars: [topOverlay, tabBar], screen: screen, tallestElement: tallestElement)
            else { return }
            // The same element at the same place after a step: the list did not follow, so it stands at its end.
            if let previous, abs(previous.minY - covered.minY) < 1, abs(previous.height - covered.height) < 1 { towardsEnd.toggle() }
            previous = covered
            if let anchor {
                // Inertia after a short flick can move the list by several full rows.
                let room = towardsEnd ? anchor.frame.minY - top : tabBar.minY - anchor.frame.maxY
                guard room > 8 else { return }
                dragPageSlowly(by: min(24, room - 4) * (towardsEnd ? -1 : 1))
                waitUntilScreenIsStable()
                continue
            }
            let (from, to): (CGFloat, CGFloat) = towardsEnd ? (0.7, 0.66) : (0.66, 0.7)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
            waitUntilScreenIsStable()
        }
    }

    /// The frame of the first text or row that a bar covers by more than nothing and less than half; `nil` when there is none.
    private static func partlyCoveredFrame(in snapshot: XCUIElementSnapshot, bars: [CGRect], screen: CGRect, tallestElement: CGFloat) -> CGRect? {
        for child in snapshot.children {
            let frame = child.frame
            if frame.width > 0, frame.height > 0, frame.height < tallestElement, [.staticText, .cell].contains(child.elementType),
               bars.contains(where: {
                   let share = SystemBarOverlap.coveredShare(of: frame, by: $0, within: screen)
                   return share > 0 && share < SystemBarOverlap.minimumCoveredShare
               }) { return frame }
            if let frame = partlyCoveredFrame(in: child, bars: bars, screen: screen, tallestElement: tallestElement) { return frame }
        }
        return nil
    }

    /// Chooses a column of the board: an entry of the bar (it scrolls sideways and keeps the chosen entry in the middle, so an entry outside
    /// the screen is brought into view first), or at accessibility text sizes the entry of the picker "Spalte".
    func chooseBoardColumn(_ id: String, pickerEntry: String, file: StaticString = #filePath, line: UInt = #line) {
        let picker = app.descendants(matching: .any)[AccessibilityID.ProjectBoard.columnPicker].firstMatch
        let entry = app.descendants(matching: .any)[AccessibilityID.ProjectBoard.column(id)].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 2) || entry.waitForExistence(timeout: Self.timeout),
                      "The board has neither the bar nor the picker of the columns", file: file, line: line)
        if picker.exists {
            picker.tap()
            let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND identifier == ''", pickerEntry)).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: Self.timeout), "The picker has no entry \(pickerEntry)", file: file, line: line)
            item.tap()
            return
        }
        let bar = app.descendants(matching: .any)[AccessibilityID.ProjectBoard.columnBar].firstMatch
        let screen = app.windows.firstMatch.frame
        var drags = 0
        while !screen.insetBy(dx: 8, dy: 0).contains(entry.frame), drags < 6 {
            let towardsRight = entry.frame.minX < 0
            bar.coordinate(withNormalizedOffset: CGVector(dx: towardsRight ? 0.2 : 0.8, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: bar.coordinate(withNormalizedOffset: CGVector(dx: towardsRight ? 0.8 : 0.2, dy: 0.5)))
            drags += 1
        }
        entry.tap()
        eventually("The column \(id) was not chosen", file: file, line: line) { entry.isSelected }
    }

    /// The overview of the project progress and the page of its first project, in the two screens the audits cover.
    func auditProjectProgress(_ audit: (String) throws -> Void) throws {
        tab("Aufgaben")
        // An earlier part of the audit left a page open in this tab (the list of the notes): back to the list of the tasks.
        var pops = 0
        while !app.navigationBars["Aufgaben"].exists, pops < 4 {
            app.navigationBars.buttons.firstMatch.tap()
            pops += 1
        }
        let entry = app.buttons[AccessibilityID.ProjectProgress.entryRow].firstMatch
        dragUntilExistsAndHittable(entry, what: "The row Projektfortschritt")
        entry.tap()
        XCTAssertTrue(app.navigationBars["Projektfortschritt"].waitForExistence(timeout: Self.timeout), "The overview did not open")
        waitUntilScreenIsStable()
        try audit("Projektfortschritt")
        let project = app.descendants(matching: .any)[AccessibilityID.ProjectProgress.row("Beispiel-Projekt")].firstMatch
        dragUntilExistsAndHittable(project, position: .below, what: "The demo project")
        project.tap()
        // The title of the page, not the chart: at the largest text size the chart lies below the fold of the lazy list.
        XCTAssertTrue(app.navigationBars["Beispiel-Projekt"].waitForExistence(timeout: Self.timeout), "The page of the project did not open")
        waitUntilScreenIsStable()
        try audit("Projektseite")
        // The time section lies below the chart: scroll to it and audit that part of the page as well.
        let planned = app.descendants(matching: .any)[AccessibilityID.ProjectProgress.timeRow("planned")].firstMatch
        dragUntilExistsAndHittable(planned, position: .below, what: "The time section of the project page")
        scrollPageClearOfBarEdges()
        waitUntilScreenIsStable()
        try audit("Projektseite Zeit")
        // The status history follows the time section: the third part of the page the audits cover.
        let changes = app.descendants(matching: .any)[AccessibilityID.ProjectProgress.statusRow("changes")].firstMatch
        dragUntilExistsAndHittable(changes, position: .below, what: "The status history of the project page")
        scrollPageClearOfBarEdges()
        waitUntilScreenIsStable()
        try audit("Projektseite Änderungen")
        // The board of the project: the row "Board" lies at the head of the page, the chosen column "Erledigt" shows the cards with a check mark.
        let boardRow = app.descendants(matching: .any)[AccessibilityID.ProjectBoard.entryRow].firstMatch
        // The page is scrolled down: a tap on the status bar brings it back to the head in one step (dragging back took 19 to 41 steps of
        // 252 pt, depending on where the lazy list had put the earlier rows, and 40 steps are not always enough). The row follows the
        // figures, so from the head it takes a few drags up. The whole row has to lie between the bars: at 406 pt it is "hittable" while
        // its middle is still behind the navigation bar, and the tap on that middle does not reach it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.012)).tap()
        let figures = app.descendants(matching: .any)[AccessibilityID.ProjectProgress.figures].firstMatch
        XCTAssertTrue(figures.waitForExistence(timeout: Self.timeout) && figures.isHittable, "The tap on the status bar did not bring the page back to its head")
        waitUntilScreenIsStable()
        dragUntilClearOfBars(boardRow, towardsTopWhileAbsent: false, what: "The row Board of the project page")
        boardRow.tap()
        XCTAssertTrue(app.navigationBars["Board"].waitForExistence(timeout: Self.timeout), "The board did not open")
        waitUntilScreenIsStable()
        let retry = app.buttons[AccessibilityID.ProjectProgress.retry].firstMatch
        if retry.exists {
            XCTAssertGreaterThanOrEqual(retry.frame.width, 43.5)
            XCTAssertGreaterThanOrEqual(retry.frame.height, 43.5)
            XCTAssertEqual(retry.label, "Erneut laden")
        }
        try audit("Projekt-Board")
        chooseBoardColumn("option:O_done", pickerEntry: "Done (4)")
        waitUntilScreenIsStable()
        try audit("Projekt-Board Erledigt")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Beispiel-Projekt"].waitForExistence(timeout: Self.timeout), "The project page did not come back")
        // Back to the overview, then the page of the local tasks: its toolbar shows the "+" (a GitHub project has none without an account).
        app.navigationBars.buttons.firstMatch.tap()
        let local = app.descendants(matching: .any)[AccessibilityID.ProjectProgress.row("Lokal")].firstMatch
        dragUntilExistsAndHittable(local, what: "The local tasks")
        local.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.ProjectProgress.newTask].firstMatch.waitForExistence(timeout: Self.timeout),
                      "The page of the local tasks has no \"+\"")
        waitUntilScreenIsStable()
        // Only what the "+" can get wrong: its name, its hit area and whether it is found at all. Contrast and Dynamic Type of this page are
        // those of "Projektseite" (the chart legend and its notes, covered by the entries of that screen).
        try AuditAllowlist.audit(app, screen: "Projektseite Lokal (Knopf)",
                                 for: [.sufficientElementDescription, .hitRegion, .elementDetection, .trait, .textClipped])
        // Back to "Aufgaben": the next audit starts from the list.
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
    }
}
