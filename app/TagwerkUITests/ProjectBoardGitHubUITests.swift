import XCTest

/// The cards of GitHub issues on the board of "Beispiel-Projekt" (#355, rule 16): what a tap opens, and what completing and reopening
/// an issue does to the board. UI tests have no GitHub account, so the class starts the app with `-TagwerkUITestGitHubTasks`: a GitHub
/// task source with invented issues in memory (`DemoGitHubIssues`, taken from the cards of the board) is registered in the task list,
/// as it is for a connected account. Open cards that are unassigned or assigned to the demo user are tasks of
/// Tagwerk and open in the editor; the completed ones are read from the source by their node ID and open there too, where they can be
/// reopened. No test taps the link "Auf GitHub öffnen", which would leave the app.
final class ProjectBoardGitHubUITests: ProjectBoardUITestCase {
    override var extraLaunchArguments: [String] {
        let display = name.contains("LargeText") ? ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] : []
        let permissions = name.contains("NoAssignment") ? ["-TagwerkUITestGitHubNoAssignment"] : []
        return ["-TagwerkUITestGitHubTasks"] + display + permissions
    }

    func testInboxLargeTextNoAssignmentKeepsLinkActions() throws {
        try copyInboxLink(canAssign: false)
    }

    func testInboxLinkMenuKeepsAssignmentSeparate() throws {
        try copyInboxLink(canAssign: true)
        app.buttons["github.inbox.issue.t10"].firstMatch.tap()
        XCTAssertTrue(app.buttons["github.inbox.claim"].fastWaitForExistence(timeout: Self.timeout))
    }

    private func copyInboxLink(canAssign: Bool) throws {
        tab("Aufgaben")
        let inbox = app.buttons["github.inbox"].firstMatch
        scrollTo(inbox)
        inbox.tap()
        let menu = app.buttons["github.inbox.link.t10"].firstMatch
        scrollTo(menu)
        XCTAssertEqual(menu.label, "Issue-Link für Widget-Größen prüfen")
        XCTAssertGreaterThanOrEqual(menu.frame.width, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(menu.frame.height, Self.minimumTapTarget)
        let assign = app.buttons["github.inbox.issue.t10"].firstMatch
        XCTAssertEqual(assign.exists, canAssign)
        let details = app.buttons["github.inbox.details.t10"].firstMatch
        XCTAssertEqual(details.exists, !canAssign)
        if canAssign {
            XCTAssertLessThanOrEqual(assign.frame.maxX, menu.frame.minX)
        } else {
            XCTAssertLessThanOrEqual(details.frame.maxY, menu.frame.minY)
            try AuditAllowlist.audit(app, screen: "AX3/dark GitHub › Issue-Link", for: [.textClipped])
        }
        menu.tap()
        XCTAssertTrue(onScreen(label: "Auf GitHub öffnen").isEnabled)
        let copy = onScreen(label: "Link kopieren")
        copy.tap()
        waitUntilGone(copy)
        eventually("Copying the link must leave the inbox accessible") { menu.isHittable }
        XCTAssertFalse(app.navigationBars["Zuweisen"].exists)
    }

    func testInboxLargeTextKeepsFiltersAndPeopleSeparate() throws {
        tab("Aufgaben")
        let inbox = app.buttons["github.inbox"].firstMatch
        scrollTo(inbox)
        inbox.tap()
        let project = app.descendants(matching: .any)["github.inbox.project"].firstMatch
        let repository = app.descendants(matching: .any)["github.inbox.repository"].firstMatch
        XCTAssertTrue(repository.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(project.isHittable && repository.isHittable)
        XCTAssertLessThanOrEqual(project.frame.maxY, repository.frame.minY)
        let issue = app.buttons["github.inbox.issue.t10"].firstMatch
        scrollTo(issue)
        try AuditAllowlist.audit(app, screen: "AX3/dark GitHub › Posteingang", for: [.textClipped])
        issue.tap()
        let claim = app.buttons["github.inbox.claim"].firstMatch
        let person = app.buttons["github.inbox.assign.lea-m"].firstMatch
        XCTAssertTrue(claim.fastWaitForExistence(timeout: Self.timeout))
        scrollTo(person)
        XCTAssertLessThanOrEqual(claim.frame.maxY, person.frame.minY)
        XCTAssertGreaterThanOrEqual(person.frame.height, Self.minimumTapTarget)
        try AuditAllowlist.audit(app, screen: "AX3/dark GitHub › Zuweisen", for: [.textClipped])
    }

    func testUnassignedTaskIsVisibleBeforeOpeningInboxAndPickingFilters() throws {
        tab("Aufgaben")
        let task = app.buttons[AccessibilityID.Tasks.row("Widget-Größen prüfen")].firstMatch
        scrollTo(task)
        XCTAssertTrue(task.label.contains("Unzugewiesen"))
        try Self.exportLayout(app, screen: "GitHub › Unzugewiesene Aufgabe")
        let entry = app.buttons["github.inbox"].firstMatch
        for _ in 0..<10 where !entry.isHittable { dragPage(towardsTop: true) }
        XCTAssertTrue(entry.isHittable)
        entry.tap()
        let row = app.buttons["github.inbox.issue.t10"].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "GitHub › Posteingang")
        for (filter, title) in [("project", "Beispiel-Projekt"), ("repository", "melvinmng/tagwerk-beispiel")] {
            let picker = app.descendants(matching: .any)["github.inbox.\(filter)"].firstMatch
            XCTAssertTrue(picker.fastWaitForExistence(timeout: Self.timeout))
            picker.tap()
            let choice = app.buttons[title].firstMatch
            XCTAssertTrue(choice.fastWaitForExistence(timeout: Self.timeout))
            choice.tap()
            eventually("The issue must remain accessible under both filters") { row.isHittable }
        }
        try Self.exportLayout(app, screen: "GitHub › Posteingang gefiltert")
        row.tap()
        let claim = app.buttons["github.inbox.claim"].firstMatch
        XCTAssertTrue(claim.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["github.inbox.assign.lea-m"].exists)
        try Self.exportLayout(app, screen: "GitHub › Zuweisen")
        claim.tap()
        let reset = app.buttons["github.inbox.reset"].firstMatch
        XCTAssertTrue(reset.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.descendants(matching: .any)["github.inbox.repository"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["github.inbox.project"].firstMatch.exists)
        XCTAssertFalse(row.exists)
        try Self.exportLayout(app, screen: "GitHub › Filter ohne offene Issues")
        reset.tap()
        waitUntilGone(reset)
    }

    func testInboxSearchUsesExactIssueNumberAndOpensAssignment() {
        tab("Aufgaben")
        let inbox = app.buttons["github.inbox"].firstMatch
        scrollTo(inbox)
        inbox.tap()

        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("#34")
        let empty = app.descendants(matching: .any)["github.inbox.empty"].firstMatch
        let issue = app.buttons["github.inbox.issue.t10"].firstMatch
        XCTAssertTrue(empty.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(issue.exists)

        field.typeText("1")
        XCTAssertTrue(issue.fastWaitForExistence(timeout: Self.timeout))
        issue.tap()
        XCTAssertTrue(app.navigationBars["Zuweisen"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["github.inbox.claim"].fastWaitForExistence(timeout: Self.timeout))
    }

    private func openInboxIssue() {
        tab("Aufgaben")
        let inbox = app.buttons["github.inbox"].firstMatch
        XCTAssertTrue(inbox.fastWaitForExistence(timeout: Self.timeout))
        inbox.tap()
        let row = app.buttons["github.inbox.issue.t10"].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        row.tap()
        XCTAssertTrue(app.navigationBars["Zuweisen"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testClaimFromInboxKeepsTheTaskWithoutItsBadge() {
        openInboxIssue()
        let claim = app.buttons["github.inbox.claim"].firstMatch
        XCTAssertTrue(claim.fastWaitForExistence(timeout: Self.timeout))
        claim.tap()
        XCTAssertTrue(app.navigationBars["GitHub-Posteingang"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["github.inbox.issue.t10"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        let row = app.buttons[AccessibilityID.Tasks.row("Widget-Größen prüfen")].firstMatch
        scrollTo(row)
        XCTAssertFalse(row.label.contains("Unzugewiesen"))
    }

    func testInboxAssignmentToAnotherPersonCanBeUndone() {
        openInboxIssue()
        let person = app.buttons["github.inbox.assign.lea-m"].firstMatch
        XCTAssertTrue(person.fastWaitForExistence(timeout: Self.timeout))
        person.tap()
        XCTAssertTrue(app.navigationBars["GitHub-Posteingang"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["github.inbox.issue.t10"].exists)
        let undo = undoButtons.firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout))
        undo.tap()
        XCTAssertTrue(app.buttons["github.inbox.issue.t10"].fastWaitForExistence(timeout: Self.timeout))
        app.navigationBars.buttons.firstMatch.tap()
        let row = app.buttons[AccessibilityID.Tasks.row("Widget-Größen prüfen")].firstMatch
        scrollTo(row)
        XCTAssertTrue(row.label.contains("Unzugewiesen"))
    }

    private var undoButtons: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")) }

    private var completedSwitch: XCUIElement { app.switches["Erledigt"].firstMatch }

    private var editorTitle: XCUIElement { app.descendants(matching: .any)[AccessibilityID.Tasks.editorTitle].firstMatch }

    /// Taps a card and waits until the editor of its task is open.
    private func openEditor(of title: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = card(title)
        XCTAssertTrue(target.fastWaitForExistence(timeout: Self.timeout), "The card \(title) is not on the board", file: file, line: line)
        target.tap()
        XCTAssertTrue(editorTitle.fastWaitForExistence(timeout: Self.timeout), "The editor of \(title) did not open\n\(app.debugDescription)",
                      file: file, line: line)
        XCTAssertTrue(completedSwitch.fastWaitForExistence(timeout: Self.timeout), "The editor has no switch Erledigt", file: file, line: line)
    }

    private func isOn(_ toggle: XCUIElement) -> Bool {
        (toggle.value as? String) == "1"
    }

    func testBoardSearchFiltersTheActiveColumnAndClears() {
        openBoard("Beispiel-Projekt")
        let search = adaptiveListSearchField
        let languageModel = card("Sprachmodell wechseln")
        let widgets = card("Widget-Größen prüfen")
        XCTAssertTrue(widgets.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("sprachmodell")
        XCTAssertTrue(languageModel.fastWaitForExistence(timeout: Self.timeout))
        waitUntilGone(widgets)
        XCTAssertTrue(count(of: ready).contains("2"))

        replaceText(of: search, with: "319")
        XCTAssertTrue(app.staticTexts["Keine Karten gefunden."].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(card("Strichcode-Scan").exists)

        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3))
        XCTAssertTrue(languageModel.fastWaitForExistence(timeout: Self.timeout))
        scrollTo(widgets)
    }

    func testBoardSearchOpensACompletedIssueByNumber() {
        openBoard("Beispiel-Projekt")
        choose(done)
        let otherIssue = card("Wochenrückblick")
        XCTAssertTrue(otherIssue.fastWaitForExistence(timeout: Self.timeout))
        let search = adaptiveListSearchField
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("#319")
        waitUntilGone(otherIssue)

        openEditor(of: "Strichcode-Scan")
        XCTAssertTrue(isOn(completedSwitch))
    }

    /// Flips "Erledigt" in the open editor, saves and waits until the editor is closed.
    private func toggleCompletedAndSave(file: StaticString = #filePath, line: UInt = #line) {
        let wasOn = isOn(completedSwitch)
        // The element covers the whole row; a tap in its middle hits the label, which does not switch. The switch sits at the trailing edge.
        // A tap that arrives while the sheet is still settling can be lost on a loaded runner (CI run 48259221499: the switch did not
        // change); a tap that changed nothing is made once more, as a user would, and the log says so.
        for attempt in 1...3 {
            completedSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            let deadline = Date().addingTimeInterval(attempt == 3 ? Self.timeout : 3)
            while Date() < deadline, isOn(completedSwitch) == wasOn { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
            if isOn(completedSwitch) != wasOn { break }
            print("The tap on the switch Erledigt changed nothing (attempt \(attempt) of 3)")
        }
        XCTAssertNotEqual(isOn(completedSwitch), wasOn, "The switch Erledigt did not change", file: file, line: line)
        let save = app.buttons["Sichern"].firstMatch
        XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout), "The editor has no Sichern", file: file, line: line)
        save.tap()
        waitUntilGone(editorTitle, file: file, line: line)
    }

    func testTappingACompletedGitHubCardOpensTheEditorWithALinkToTheIssue() throws {
        openBoard("Beispiel-Projekt")
        choose(done)
        openEditor(of: "Strichcode-Scan")
        XCTAssertTrue(isOn(completedSwitch), "The editor of a completed issue does not show it as completed")
        let link = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Auf GitHub öffnen")).firstMatch
        scrollTo(link)
        try Self.exportLayout(app, screen: "Aufgaben › Erledigtes Issue")
        app.buttons["Abbrechen"].firstMatch.tap()
        waitUntilGone(editorTitle)
        XCTAssertTrue(card("Strichcode-Scan").exists, "The card left Done although nothing was changed")
        XCTAssertTrue(count(of: done).contains("4"), "Done shows another number: \(count(of: done))")
    }

    func testCompletingAnOpenGitHubIssueFromTheBoardOffersUndoAndBringsTheCardBack() {
        openBoard("Beispiel-Projekt")
        openEditor(of: "Sprachmodell wechseln")
        XCTAssertFalse(isOn(completedSwitch), "The editor of an open issue shows it as completed")
        toggleCompletedAndSave()
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "No capsule with \"Rückgängig\" after completing the issue")
        // The board is read again when the editor closes: the card is in Done now.
        waitUntilGone(card("Sprachmodell wechseln"))
        eventually("The entry Ready does not show 1 card") { self.count(of: self.ready).contains("1") }
        eventually("The entry Done does not show 5 cards") { self.count(of: self.done).contains("5") }
        undoButtons.firstMatch.tap()
        XCTAssertTrue(card("Sprachmodell wechseln").fastWaitForExistence(timeout: Self.timeout), "The card did not come back to Ready")
        eventually("The entry Ready does not show 2 cards again") { self.count(of: self.ready).contains("2") }
        eventually("The entry Done does not show 4 cards again") { self.count(of: self.done).contains("4") }
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForNonExistence(timeout: Self.timeout), "The capsule stayed after \"Rückgängig\"")
        XCTAssertFalse(card("Sprachmodell wechseln").label.contains("erledigt"), "The card is still marked as done: \(card("Sprachmodell wechseln").label)")
    }

    func testReopeningACompletedGitHubCardFromTheEditorMovesItToAnOpenColumn() {
        openBoard("Beispiel-Projekt")
        choose(done)
        openEditor(of: "Strichcode-Scan")
        XCTAssertTrue(isOn(completedSwitch))
        toggleCompletedAndSave()
        // The project is read again when the editor closes: the card is open again and has left Done.
        waitUntilGone(card("Strichcode-Scan"))
        eventually("The entry Done does not show 3 cards") { self.count(of: self.done).contains("3") }
        eventually("The entry Ready does not show 3 cards") { self.count(of: self.ready).contains("3") }
        choose(ready)
        let reopened = card("Strichcode-Scan")
        XCTAssertTrue(reopened.fastWaitForExistence(timeout: Self.timeout), "The reopened card is not in Ready")
        XCTAssertFalse(reopened.label.contains("erledigt"), "The reopened issue is still marked as done: \(reopened.label)")
    }

    /// Goes back from the board to the list of tasks, one page at a time: board, project page, overview. Each step waits for the page it
    /// leads to, so a tap never lands on a button of the page after it.
    private func leaveTheBoardToTheTaskList(file: StaticString = #filePath, line: UInt = #line) {
        for (current, previous) in [("Board", "Beispiel-Projekt"), ("Beispiel-Projekt", "Projektfortschritt")] {
            let bar = app.navigationBars[current]
            XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout), "The page \(current) is not open", file: file, line: line)
            bar.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars[previous].fastWaitForExistence(timeout: Self.timeout), "The page \(previous) did not come back",
                          file: file, line: line)
        }
        app.navigationBars["Projektfortschritt"].buttons.element(boundBy: 0).tap()
        let entry = app.buttons[AccessibilityID.ProjectProgress.entryRow].firstMatch
        XCTAssertTrue(entry.fastWaitForExistence(timeout: Self.timeout), "The list of tasks did not come back\n\(app.debugDescription)", file: file, line: line)
    }

    /// A board that was open and is opened again shows what happened to its issues meanwhile, without the minutes the project waits
    /// before it reads again: completing the issue in the list of tasks (swipe) moves its card to Done.
    func testCompletingAnIssueInTheTaskListMovesItsCardWhenTheBoardIsOpenedAgain() {
        openBoard("Beispiel-Projekt")
        XCTAssertTrue(card("Sprachmodell wechseln").fastWaitForExistence(timeout: Self.timeout), "The card is not in Ready")
        XCTAssertTrue(count(of: ready).contains("2"), "The entry Ready does not show 2 cards: \(count(of: ready))")
        leaveTheBoardToTheTaskList()

        let row = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Sprachmodell wechseln")].firstMatch
        // The row must lie clear of the tab bar: a swipe from its middle behind the bar changes the tab instead of opening the actions.
        _ = scrollClearOfTabBar(row)
        row.swipeRight()
        tapButton("Erledigt")
        waitUntilGone(row)
        XCTAssertTrue(undoButtons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "No capsule with \"Rückgängig\" after completing the issue")

        openBoard("Beispiel-Projekt")
        eventually("The entry Done does not show 5 cards: \(count(of: done))") { self.count(of: self.done).contains("5") }
        eventually("The entry Ready does not show 1 card: \(count(of: ready))") { self.count(of: self.ready).contains("1") }
        choose(done)
        let completed = card("Sprachmodell wechseln")
        XCTAssertTrue(completed.fastWaitForExistence(timeout: Self.timeout), "The completed issue is not in Done")
        XCTAssertTrue(completed.label.contains("erledigt"), "The card is not marked as done: \(completed.label)")
    }
}
