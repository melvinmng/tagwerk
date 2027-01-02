import XCTest

/// Each run uses in-memory services and starts with a new account and issue set.
final class JiraRemoteUITests: ProjectBoardUITestCase {
    override var extraLaunchArguments: [String] {
        let jira = name.contains("GitHubOnly") ? [] : ["-TagwerkUITestJiraTasks"]
        let github = name.contains("JiraOnly") ? [] : ["-TagwerkUITestGitHubTasks"]
        let clock = name.contains("TimeBlock") || name.contains("AvailableProjectAndType") ? Self.morningClockArguments : []
        let noDueField = name.contains("NoDueField") ? ["-TagwerkUITestJiraNoDueField"] : []
        let failure = name.contains("FailedComment") ? ["-TagwerkUITestGitHubCommentFailure"] : []
        let stages = name.contains("GitHubOnlyProject") ? ["-TagwerkUITestGitHubStages"] : []
        return jira + github + clock + noDueField + failure + stages
    }

    private var jiraRow: XCUIElement { app.buttons[AccessibilityID.Tasks.row("Beispielvorgang")].firstMatch }
    private var githubRow: XCUIElement { app.buttons[AccessibilityID.Tasks.row("Sprachmodell wechseln")].firstMatch }
    private var service: XCUIElement { app.descendants(matching: .any)["remote.service"].firstMatch }

    private func openRemote() {
        tab("Aufgaben")
        selectSegment("Remote")
    }

    func testGitHubOnlyTaskMenuOffersGitHubAndCopyLink() {
        openRemote()
        checkIssueMenu(of: githubRow, openTitle: "Auf GitHub öffnen", excludedTitle: "In Jira öffnen")
    }

    func testJiraOnlyTaskMenuOffersJiraAndCopyLink() {
        openRemote()
        checkIssueMenu(of: jiraRow, openTitle: "In Jira öffnen", excludedTitle: "Auf GitHub öffnen")
    }

    private func checkIssueMenu(of row: XCUIElement, openTitle: String, excludedTitle: String) {
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        scrollClearOfTabBar(row).press(forDuration: 1.0)
        XCTAssertTrue(onScreen(label: openTitle).isEnabled)
        XCTAssertFalse(app.buttons[excludedTitle].firstMatch.exists)
        // Exercise copy without opening a browser or reading another process's pasteboard.
        let copy = onScreen(label: "Link kopieren")
        copy.tap()
        waitUntilGone(copy)
        XCTAssertTrue(row.exists)
    }

    private var comment: XCUIElement { app.descendants(matching: .any)[AccessibilityID.Tasks.editorComment].firstMatch }

    private func enterComment() {
        scrollTo(comment, maxSwipes: 12)
        comment.tap()
        comment.typeText("Noch offen")
        tapButton("Tastatur ausblenden")
        waitUntilGone(app.keyboards.firstMatch)
        XCTAssertEqual(comment.value as? String, "Noch offen")
    }

    func testJiraOnlyDiscardingCommentSavesTheEditedTask() {
        openRemote()
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        jiraRow.tap()
        let title = app.descendants(matching: .any)[AccessibilityID.Tasks.editorTitle].firstMatch
        eventually("The Jira title must be editable") { title.exists && title.isEnabled && title.isHittable }
        replaceText(of: title, with: "Prüfung läuft")
        tapButton("Tastatur ausblenden")
        waitUntilGone(app.keyboards.firstMatch)
        enterComment()

        tapButton("Sichern")
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(comment.value as? String, "Noch offen")
        tapButton("Sichern")
        tapButton("Kommentar verwerfen und sichern")
        waitUntilGone(app.navigationBars["Aufgabe"].firstMatch)
        XCTAssertTrue(app.buttons[AccessibilityID.Tasks.row("Prüfung läuft")].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testJiraOnlyCommentSurvivesSwipeAndCancelUntilExplicitSend() {
        openRemote()
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        jiraRow.tap()
        let editor = app.navigationBars["Aufgabe"].firstMatch
        XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
        enterComment()
        editor.swipeDown()
        XCTAssertTrue(editor.exists)
        tapButton("Abbrechen")
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(comment.value as? String, "Noch offen")

        let send = app.buttons["Jetzt in Jira senden"].firstMatch
        scrollTo(send)
        send.tap()
        waitFor("Kommentar gesendet")
        tapButton("Abbrechen")
        waitUntilGone(editor)
    }

    func testJiraOnlyOpeningTheDayPlanRequiresDiscardingTheComment() {
        openRemote()
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        jiraRow.tap()
        let editor = app.navigationBars["Aufgabe"].firstMatch
        XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
        let workday = app.switches["Arbeitstag"].firstMatch
        scrollTo(workday, maxSwipes: 12)
        if workday.value as? String != "1" { tapSettingsSwitch(workday) }
        let showDay = app.buttons["Zum Tag in „Planen“"].firstMatch
        scrollTo(showDay)
        enterComment()

        // The comment field follows the planning section. Scroll back if the keyboard moved the link off screen.
        for _ in 0..<8 {
            if showDay.exists && showDay.isHittable { break }
            dragPage(towardsTop: true)
        }
        XCTAssertTrue(showDay.exists && showDay.isHittable)
        showDay.tap()
        tapButton("Weiter bearbeiten")
        XCTAssertTrue(editor.exists)
        // A second navigation attempt must still ask. The draft must not be discarded by the first prompt.
        showDay.tap()
        tapButton("Verwerfen und Tag öffnen")
        waitUntilGone(editor)
        eventually("The day plan did not open") { self.app.tabBars.buttons["Planen"].isSelected }
    }

    func testGitHubOnlyFailedCommentStaysProtectedUntilDiscard() {
        openRemote()
        XCTAssertTrue(githubRow.fastWaitForExistence(timeout: Self.timeout))
        githubRow.tap()
        let editor = app.navigationBars["Aufgabe"].firstMatch
        XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
        enterComment()
        let send = app.buttons["Jetzt auf GitHub senden"].firstMatch
        scrollTo(send)
        send.tap()
        waitFor("Erneut auf GitHub senden")
        XCTAssertEqual(comment.value as? String, "Noch offen")
        tapButton("Abbrechen")
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(comment.value as? String, "Noch offen")
        tapButton("Abbrechen")
        tapButton("Verwerfen und schließen")
        waitUntilGone(editor)
        XCTAssertTrue(githubRow.exists)
    }

    func testJiraOnlyOpensAnIssueAndSavesTheTitle() throws {
        openRemote()
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(jiraRow.label.contains("APP-42"), jiraRow.label)
        XCTAssertFalse(service.exists)
        XCTAssertFalse(app.buttons["github.inbox"].exists)
        try Self.exportLayout(app, screen: "Remote › Jira")
        jiraRow.tap()
        let title = app.descendants(matching: .any)[AccessibilityID.Tasks.editorTitle].firstMatch
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "Remote › Jira › Aufgabe")
        replaceText(of: title, with: "Prüfung abgeschlossen")
        tapButton("Sichern")
        waitUntilGone(title)
        XCTAssertTrue(app.buttons[AccessibilityID.Tasks.row("Prüfung abgeschlossen")].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(jiraRow.exists)
    }

    func testJiraOnlyCompletesAndReopensTheIssueThroughTheWorkflow() {
        openRemote()
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        tapButton(AccessibilityID.Tasks.completion("Beispielvorgang"))
        waitUntilGone(jiraRow)
        tapButton("Rückgängig")
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
    }

    func testJiraOnlyCreatesAnIssueWithTheAvailableProjectAndType() throws {
        openRemote()
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Neue Aufgabe")
        let sheet = app.navigationBars["Neue Aufgabe"]
        XCTAssertTrue(sheet.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Jira-Vorgang"].firstMatch.isSelected)
        typeIn("Titel", text: "Neue Prüfung")
        let add = app.buttons["Hinzufügen"].firstMatch
        eventually("The project and issue type must be loaded before saving") { add.exists && add.isEnabled }
        try Self.exportLayout(app, screen: "Remote › Jira › Neuer Vorgang")
        sheet.staticTexts["Neue Aufgabe"].firstMatch.tap()
        let tomorrow = app.buttons[AccessibilityID.Tasks.dueTomorrow].firstMatch
        scrollTo(tomorrow)
        tomorrow.tap()
        let due = app.switches["Fällig"].firstMatch
        eventually("Tomorrow did not enable the Jira due date") { due.value as? String == "1" }
        XCTAssertFalse(app.switches["Uhrzeit"].firstMatch.exists)
        add.tap()
        waitUntilGone(sheet)
        let created = app.buttons[AccessibilityID.Tasks.row("Neue Prüfung")].firstMatch
        scrollTo(created)
        XCTAssertTrue(created.label.contains("APP-43"), created.label)
        XCTAssertTrue(created.label.contains("fällig morgen"), created.label)
        XCTAssertTrue(jiraRow.exists)
    }

    func testJiraOnlyHidesDueShortcutsWhenTheCreateFormHasNoDueField() {
        openRemote()
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Neue Aufgabe")
        typeIn("Titel", text: "Vorgang ohne Fälligkeit")
        let add = app.buttons["Hinzufügen"].firstMatch
        eventually("The project and issue type must be loaded before inspecting the form") { add.exists && add.isEnabled }
        app.navigationBars["Neue Aufgabe"].staticTexts["Neue Aufgabe"].firstMatch.tap()

        // Inspect the end of the form too: the due controls would follow the Jira fields.
        scrollTo(app.descendants(matching: .any)["Wiederholen"].firstMatch)
        for id in [AccessibilityID.Tasks.dueToday, AccessibilityID.Tasks.dueTomorrow, AccessibilityID.Tasks.dueNextMonday] {
            XCTAssertFalse(app.buttons[id].firstMatch.exists, id)
        }
        XCTAssertFalse(app.switches["Fällig"].firstMatch.exists)
    }

    func testJiraOnlyProjectBoardOpensTheSameIssue() throws {
        openRemote()
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        openOverview()
        selectSegment("Remote")
        openProject("APP · Entwicklung")
        let entry = app.descendants(matching: .any)[AccessibilityID.ProjectBoard.entryRow].firstMatch
        scrollTo(entry, what: "Jira board entry")
        entry.tap()
        XCTAssertTrue(app.navigationBars["Board"].fastWaitForExistence(timeout: Self.timeout))
        let issue = card("APP-42 Beispielvorgang")
        XCTAssertTrue(issue.fastWaitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Remote › Jira › Board")
        issue.tap()
        let title = app.descendants(matching: .any)[AccessibilityID.Tasks.editorTitle].firstMatch
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(title.value as? String, "Beispielvorgang")
    }

    func testJiraOnlyTimeBlockCarriesTheIssueKeyIntoTheDayPlan() throws {
        openRemote()
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        jiraRow.tap()
        let addBlock = app.buttons["Zeitblock hinzufügen"].firstMatch
        scrollTo(addBlock)
        addBlock.tap()
        tapButton("Sichern")
        tab("Planen")
        let block = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "APP-42 Beispielvorgang")).firstMatch
        XCTAssertTrue(block.fastWaitForExistence(timeout: Self.timeout), "The day plan is missing the Jira block or its issue key")
        try Self.exportLayout(app, screen: "Remote › Jira › Zeitblock")
    }

    func testJiraOnlyWorkflowActionDoesNotSelectTask() {
        openRemote()
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        app.navigationBars["Aufgaben"].buttons["Auswählen"].firstMatch.tap()
        let count = app.staticTexts[AccessibilityID.Tasks.selectionSummary].firstMatch
        XCTAssertTrue(count.fastWaitForExistence(timeout: Self.timeout))
        let action = app.descendants(matching: .any)[AccessibilityID.Tasks.completion("Beispielvorgang")].firstMatch
        scrollClearOfTabBar(action).tap()
        let workflow = app.descendants(matching: .any)["jira.workflow"].firstMatch
        scrollTo(workflow)
        tapButton("Abbrechen")
        XCTAssertTrue(count.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(count.label.hasPrefix("0 ausgewählt"), count.label)
    }

    func testJiraOnlyWorkflowPickerClosesTheIssueAndKeepsUndoAvailable() throws {
        openRemote()
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        jiraRow.tap()
        let workflow = app.descendants(matching: .any)["jira.workflow"].firstMatch
        scrollTo(workflow)
        workflow.tap()
        tapButton("Fertig")
        try Self.exportLayout(app, screen: "Remote › Jira › Statuswechsel")
        tapButton("Sichern")
        waitUntilGone(app.navigationBars["Aufgabe"].firstMatch)
        waitUntilGone(jiraRow)
        tapButton("Rückgängig")
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
    }

    func testGitHubOnlyProjectLongPressDraft() {
        openRemote()
        scrollClearOfTabBar(githubRow).press(forDuration: 1)
        XCTAssertTrue(onScreen(label: "Zuweisen").isEnabled)
        XCTAssertTrue(onScreen(label: "Als erledigt schließen").isEnabled)
        onScreen(label: "Als nicht geplant schließen").tap()
        let state = app.descendants(matching: .any)["github.issue.state"].firstMatch
        XCTAssertTrue(state.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue((state.value as? String ?? "").contains("nicht geplant") || state.label.contains("nicht geplant"))
        tapButton("Abbrechen")
        XCTAssertTrue(githubRow.waitForExistence(timeout: Self.timeout))
    }

    func testGitHubOnlyProjectDetailActions() {
        openRemote()
        XCTAssertTrue(githubRow.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(service.exists)
        XCTAssertFalse(jiraRow.exists)
        githubRow.tap()
        let actions = app.buttons["github.issue.actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: Self.timeout))
        actions.tap()
        XCTAssertTrue(onScreen(label: "Zuweisen").isEnabled)
        XCTAssertTrue(onScreen(label: "Erledigt in Beispiel-Projekt").isEnabled)
        onScreen(label: "Beispiel-Projekt").tap()
        onScreen(label: "Review").tap()
        tapButton("Sichern")
        waitUntilGone(actions)
        githubRow.tap()
        let state = app.descendants(matching: .any)["github.issue.state"].firstMatch
        scrollTo(state)
        let project = app.descendants(matching: .any)["github.project.status.PVT_demo_tagwerk"].firstMatch
        scrollTo(project)
        XCTAssertTrue((project.value as? String ?? "").contains("Review") || project.label.contains("Review"))
        state.tap()
        XCTAssertTrue(onScreen(label: "Als erledigt schließen").isEnabled)
        onScreen(label: "Als nicht geplant schließen").tap()
        tapButton("Sichern")
        waitUntilGone(githubRow)
        XCTAssertFalse(app.descendants(matching: .any)["jira.workflow"].firstMatch.exists)
    }

    func testMixedCreationFollowsTheFilterAndCanSwitchService() throws {
        openRemote()
        XCTAssertTrue(service.fastWaitForExistence(timeout: Self.timeout))
        service.tap()
        tapButton("Jira")
        waitUntilGone(githubRow)
        tapButton("Neue Aufgabe")
        XCTAssertTrue(app.navigationBars["Neue Aufgabe"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Jira"].firstMatch.isSelected)
        try Self.exportLayout(app, screen: "Remote › Beide Dienste › Neue Aufgabe")
        selectSegment("GitHub")
        selectSegment("Jira")
        tapButton("Abbrechen")
        XCTAssertTrue(jiraRow.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(githubRow.exists)
    }

    private func verifyMixedRows() {
        // The list creates further issues lazily below the project and inbox links.
        dragUntilClearOfBars(jiraRow, towardsTopWhileAbsent: false, what: "Jira issue")
        dragUntilClearOfBars(githubRow, towardsTopWhileAbsent: false, what: "GitHub issue")
        dragUntilClearOfBars(service, towardsTopWhileAbsent: true, what: "Service filter")
    }

    func testMixedSourcesCanBeFilteredSeparately() throws {
        openRemote()
        XCTAssertTrue(service.fastWaitForExistence(timeout: Self.timeout))
        verifyMixedRows()
        try Self.exportLayout(app, screen: "Remote › Beide Dienste")
        service.tap()
        tapButton("Jira")
        waitUntilGone(githubRow)
        XCTAssertTrue(jiraRow.exists)
        XCTAssertTrue(app.buttons["github.inbox"].firstMatch.exists)
        service.tap()
        tapButton("GitHub")
        waitUntilGone(jiraRow)
        dragUntilClearOfBars(githubRow, towardsTopWhileAbsent: false, what: "Filtered GitHub issue")
        dragUntilClearOfBars(service, towardsTopWhileAbsent: true, what: "Service filter")
        service.tap()
        tapButton("Beide Dienste")
        verifyMixedRows()
    }

    func testMixedBulkDueMenuShowsEligibleCountBeforeChoosingADate() {
        openRemote()
        verifyMixedRows()
        tapButton("Auswählen")
        let summary = app.staticTexts[AccessibilityID.Tasks.selectionSummary].firstMatch
        scrollClearOfTabBar(jiraRow, above: summary).tap()
        eventually("Jira issue should be selected") { summary.label.hasPrefix("1 ausgewählt") }
        scrollClearOfTabBar(githubRow, above: summary).tap()
        eventually("Both issues should be selected") { summary.label.hasPrefix("2 ausgewählt") }

        tapButton("Aktionen")
        tapButton("Fälligkeit verschieben · 2 Aufgaben")
        tapButton("Datum wählen …")
        let dateSheet = app.navigationBars["Fällig am"].firstMatch
        XCTAssertTrue(dateSheet.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Abbrechen")
        waitUntilGone(dateSheet)
        XCTAssertTrue(summary.label.hasPrefix("2 ausgewählt"))
    }
}
