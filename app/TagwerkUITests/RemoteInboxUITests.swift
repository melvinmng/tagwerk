import XCTest

/// Enter through Tasks. All writes stay in the simulator's in-memory services.
final class RemoteInboxUITests: ProjectBoardUITestCase {
    override var extraLaunchArguments: [String] {
        if name.contains("GroupedEntries") {
            let appearance = name.contains("Dark") ? ["-TagwerkUITestDark"] : []
            let size = name.contains("Large") ? ["-TagwerkUITestTextSize", "accessibility3"] : []
            return ["-TagwerkUITestPersonalInbox", "-TagwerkUITestJiraTasks", "-TagwerkUITestJiraInbox"] + appearance + size
        }
        if name.contains("CombinedUndated") {
            return ["-TagwerkUITestPersonalInbox", "-TagwerkUITestJiraTasks", "-TagwerkUITestJiraInbox"]
        }
        if name.contains("EnglishLarge") {
            return ["-TagwerkUITestTextSize", "accessibility3", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        }
        if name.contains("ReminderUndated") { return [] }
        if name.contains("Personal") {
            return ["-TagwerkUITestPersonalInbox"] + (name.contains("Revoked") ? ["-TagwerkUITestRevokeClose"] : [])
        }
        if name.contains("Jira") {
            let delay = name.contains("Delayed") ? ["-TagwerkUITestJiraDelayedInbox"] : []
            let denial = name.contains("Denied") ? ["-TagwerkUITestJiraDeniedClaim"] : []
            return ["-TagwerkUITestJiraTasks"] + (name.contains("Empty") ? [] : ["-TagwerkUITestJiraInbox"]) + delay + denial
        }
        return ["-TagwerkUITestGitHubTasks"] + (name.contains("Offline") ? ["-TagwerkUITestGitHubOffline"] : [])
    }

    private func openInbox(_ id: String) {
        tab("Aufgaben")
        let entry = app.buttons[id].firstMatch
        XCTAssertTrue(entry.fastWaitForExistence(timeout: Self.timeout))
        scrollTo(entry)
        entry.tap()
    }

    private func pressRow(_ id: String) {
        let row = app.buttons[id].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        scrollClearOfTabBar(row).press(forDuration: 1.0)
    }

    private func returnToTasks() {
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.ProjectProgress.entryRow].firstMatch.waitForExistence(timeout: Self.timeout))
    }

    func testGroupedEntries() throws { try checkGroupedEntries("default") }
    func testGroupedEntriesDark() throws { try checkGroupedEntries("dark") }
    func testGroupedEntriesDarkLarge() throws { try checkGroupedEntries("dark-large") }

    private func checkGroupedEntries(_ appearance: String) throws {
        tab("Aufgaben")
        let project = app.buttons[AccessibilityID.ProjectProgress.entryRow].firstMatch
        XCTAssertTrue(project.fastWaitForExistence(timeout: Self.timeout))
        let inbox = app.buttons["tasks.undated"].firstMatch
        scrollTo(inbox)
        waitUntilScreenIsStable()
        XCTAssertTrue(inbox.isHittable)
        try Self.exportLayout(app, screen: "task-entries-\(appearance)")
        inbox.tap()
        let reminder = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'undated.reminders:'")).firstMatch
        XCTAssertTrue(reminder.waitForExistence(timeout: Self.timeout))
        scrollTo(reminder)
        XCTAssertGreaterThanOrEqual(reminder.frame.height, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "undated-entries-\(appearance)")
    }

    func testCombinedUndatedShowsAllThreeSourcesOnce() {
        openInbox("tasks.undated")
        let prefix = "undated.jira:11111111-2222-3333-4444-555555555555:"
        let reminder = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'undated.reminders:'")).firstMatch
        XCTAssertTrue(reminder.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(reminder.value as? String, "Erinnerungen")
        for (id, source) in [("undated.github:I_701", "GitHub"), (prefix + "42", "Jira")] {
            let rows = app.buttons.matching(identifier: id)
            let row = rows.firstMatch
            scrollTo(row)
            XCTAssertTrue(row.waitForExistence(timeout: Self.timeout))
            XCTAssertEqual(rows.count, 1)
            XCTAssertEqual(row.value as? String, source)
        }
        XCTAssertFalse(app.buttons[prefix + "81"].exists)
    }

    func testPersonalUndated() {
        openInbox("tasks.undated")
        let row = app.buttons["undated.github:I_701"].firstMatch
        pressRow("undated.github:I_701")
        XCTAssertTrue(onScreen(label: "Zuweisen").isEnabled)
        XCTAssertTrue(onScreen(label: "Als nicht geplant schließen").isEnabled)
        XCTAssertFalse(app.buttons["Löschen …"].exists)
        onScreen(label: "Fälligkeit festlegen").tap()
        let due = app.switches["Fälligkeit"].firstMatch
        XCTAssertTrue(due.waitForExistence(timeout: Self.timeout))
        setSwitchByDragging(due, to: true)
        tapButton("In Aufgaben übernehmen")
        waitUntilGone(app.navigationBars["Persönliche Planung"].firstMatch)
        XCTAssertFalse(row.exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'undated.reminders:'")).firstMatch.exists)
        returnToTasks()
        XCTAssertTrue(app.buttons["github.personalInbox"].exists)
        XCTAssertFalse(app.buttons["github.inbox"].exists)
    }

    func testPersonalUndatedCloseAndReopen() {
        openInbox("tasks.undated")
        pressRow("undated.github:I_701")
        onScreen(label: "Als nicht geplant schließen").tap()
        tapButton("Sichern")
        let closed = app.buttons["Geschlossenes Issue öffnen"].firstMatch
        XCTAssertTrue(closed.waitForExistence(timeout: Self.timeout))
        let row = app.buttons["undated.github:I_701"].firstMatch
        XCTAssertFalse(row.exists)
        closed.tap()
        let picker = app.descendants(matching: .any)["github.issue.state"].firstMatch
        scrollTo(picker)
        picker.tap()
        onScreen(label: "Wieder öffnen").tap()
        tapButton("Sichern")
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(closed.exists)
    }

    func testPersonalUndatedRevoked() {
        openInbox("tasks.undated")
        pressRow("undated.github:I_701")
        onScreen(label: "Als nicht geplant schließen").tap()
        tapButton("Sichern")
        let denied = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Kein Zugriff auf diese Quelle."))
        XCTAssertTrue(denied.firstMatch.waitForExistence(timeout: Self.timeout))
        tapButton("Abbrechen")
        XCTAssertTrue(app.buttons["undated.github:I_701"].firstMatch.waitForExistence(timeout: Self.timeout))
    }

    func testJiraUndated() {
        openInbox("tasks.undated")
        let prefix = "undated.jira:11111111-2222-3333-4444-555555555555:"
        XCTAssertFalse(app.buttons[prefix + "81"].exists)
        pressRow(prefix + "42")
        XCTAssertTrue(onScreen(label: "Zuweisen").isEnabled)
        XCTAssertTrue(onScreen(label: "Fertig").isEnabled)
        XCTAssertTrue(onScreen(label: "In Jira öffnen").isEnabled)
        XCTAssertFalse(app.buttons["Löschen …"].exists)
        onScreen(label: "Fälligkeit festlegen").tap()
        XCTAssertTrue(app.navigationBars["Aufgabe"].waitForExistence(timeout: Self.timeout))
        let due = app.switches["Fällig"].firstMatch
        scrollTo(due)
        eventually("The editor should prepare a date after checking permissions") { due.value as? String == "1" }
        tapButton("Sichern")
        waitUntilGone(app.navigationBars["Aufgabe"].firstMatch)
        XCTAssertFalse(app.buttons[prefix + "42"].exists)
    }

    func testReminderUndated() {
        openInbox("tasks.undated")
        let reminder = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'undated.reminders:' AND label CONTAINS 'Einkaufen'")).firstMatch
        XCTAssertTrue(reminder.waitForExistence(timeout: Self.timeout))
        reminder.press(forDuration: 1)
        XCTAssertTrue(onScreen(label: "Erledigt").isEnabled)
        XCTAssertTrue(onScreen(label: "Löschen …").isEnabled)
        XCTAssertFalse(app.buttons["Zuweisen"].exists)
        onScreen(label: "Fälligkeit festlegen").tap()
        XCTAssertTrue(app.navigationBars["Aufgabe"].waitForExistence(timeout: Self.timeout))
        tapButton("Sichern")
        waitUntilGone(app.navigationBars["Aufgabe"].firstMatch)
        XCTAssertFalse(reminder.exists)
        XCTAssertTrue(app.descendants(matching: .any)["undated.empty"].firstMatch.waitForExistence(timeout: Self.timeout))
        returnToTasks()
        XCTAssertFalse(app.buttons["tasks.undated"].exists)
    }

    func testReminderUndatedCompletionUndo() {
        openInbox("tasks.undated")
        let reminder = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'undated.reminders:'")).firstMatch
        XCTAssertTrue(reminder.waitForExistence(timeout: Self.timeout))
        reminder.press(forDuration: 1)
        onScreen(label: "Erledigt").tap()
        let undo = app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")).firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: Self.timeout))
        undo.tap()
        XCTAssertTrue(reminder.waitForExistence(timeout: Self.timeout))
    }

    func testReminderUndatedEnglishLarge() {
        tab("Tasks")
        let entry = app.buttons["tasks.undated"].firstMatch
        scrollTo(entry)
        XCTAssertTrue(entry.label.contains("No due date"))
        entry.tap()
        let reminder = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'undated.reminders:'")).firstMatch
        XCTAssertTrue(reminder.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(reminder.value as? String, "Reminders")
        XCTAssertGreaterThanOrEqual(reminder.frame.height, Self.minimumTapTarget)
        reminder.press(forDuration: 1)
        XCTAssertTrue(onScreen(label: "Set due date").isEnabled)
        XCTAssertTrue(onScreen(label: "Done").isEnabled)
        onScreen(label: "Delete …").tap()
        let delete = onScreen(label: "Delete")
        let backdrop = app.otherElements["PopoverDismissRegion"].firstMatch
        if backdrop.exists {
            let outside = backdrop.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.75))
            guard !delete.frame.contains(outside.screenPoint) else {
                return XCTFail("The dismissal point overlaps the destructive action")
            }
            outside.tap()
        } else {
            tapButton("Cancel")
        }
        waitUntilGone(delete)
        XCTAssertTrue(reminder.waitForExistence(timeout: Self.timeout))
    }

    func testGitHubUndatedOffline() {
        openInbox("tasks.undated")
        let warning = app.descendants(matching: .any)["undated.warning.github"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["undated.github:t10"].exists)
        pressRow("undated.github:t7")
        XCTAssertTrue(onScreen(label: "Auf GitHub öffnen").isEnabled)
        XCTAssertFalse(app.buttons["Als erledigt schließen"].exists)
        XCTAssertFalse(app.buttons["Zuweisen"].exists)
    }

    func testGitHubClaimViaLongPress() {
        openInbox("github.inbox")
        pressRow("github.inbox.issue.t10")
        XCTAssertTrue(onScreen(label: "Zuweisen").isEnabled)
        XCTAssertTrue(onScreen(label: "Als erledigt schließen").isEnabled)
        XCTAssertTrue(onScreen(label: "Als nicht geplant schließen").isEnabled)
        onScreen(label: "Mir zuweisen").tap()
        XCTAssertTrue(app.descendants(matching: .any)["github.inbox.empty"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["github.inbox.issue.t10"].exists)
        returnToTasks()
        XCTAssertFalse(app.buttons["github.inbox"].exists)
        XCTAssertTrue(app.buttons["tasks.undated"].exists)
    }

    func testPersonalFilterKeepsSearchWhenShowingUnplannedIssues() throws {
        openInbox("github.personalInbox")
        let planned = app.switches["Nur persönlich geplant"].firstMatch
        setSwitchByDragging(planned, to: true)
        let include = app.buttons["Auch ungeplante anzeigen"].firstMatch
        XCTAssertTrue(include.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["Suche leeren"].exists)
        let field = adaptiveListSearchField
        field.tap()
        field.typeText("#701\n")
        XCTAssertTrue(include.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Suche leeren"].exists)
        try Self.exportLayout(app, screen: "GitHub › Persönlicher Planungsfilter")
        include.tap()
        XCTAssertTrue(app.buttons["github.personalInbox.edit"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(field.value as? String, "#701")
        XCTAssertEqual(planned.value as? String, "0")

        setSwitchByDragging(planned, to: true)
        field.tap()
        field.typeText("9\n")
        XCTAssertTrue(app.buttons["Suche leeren"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(include.exists)
        tapButton("Suche leeren")
        XCTAssertTrue(include.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(planned.value as? String, "1")
    }

    func testPersonalMenuOpensLocalPlanning() {
        openInbox("github.personalInbox")
        pressRow("github.personalInbox.edit")
        XCTAssertTrue(onScreen(label: "Auf GitHub öffnen").isEnabled)
        XCTAssertTrue(onScreen(label: "Zuweisen").isEnabled)
        XCTAssertTrue(onScreen(label: "Als erledigt schließen").isEnabled)
        onScreen(label: "Persönlich planen").tap()
        XCTAssertTrue(app.navigationBars["Persönliche Planung"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.switches["Startdatum"].firstMatch.exists)
        XCTAssertTrue(app.switches["Fälligkeit"].firstMatch.exists)
    }

    func testPersonalMenuAddsAnotherAssigneeAndReadsBackTheResult() {
        openInbox("github.personalInbox")
        pressRow("github.personalInbox.edit")
        onScreen(label: "Zuweisen").tap()
        XCTAssertTrue(app.navigationBars["Zugewiesen"].fastWaitForExistence(timeout: Self.timeout))
        onScreen(label: "sam").tap()
        tapButton("Fertig")
        waitUntilGone(app.navigationBars["Zugewiesen"].firstMatch)
        tapButton("Sichern")
        waitUntilGone(app.navigationBars["Aufgabe"].firstMatch)
        app.buttons["github.personalInbox.edit"].firstMatch.tap()
        let assigned = app.buttons["Zugewiesen"].firstMatch
        eventually("GitHub must return both people after saving") {
            guard assigned.exists, let value = assigned.value as? String else { return false }
            return value.contains("sam") && value.contains("Ich")
        }
    }

    func testPersonalDetailCloseWithReasonAndReopen() {
        openInbox("github.personalInbox")
        let row = app.buttons["github.personalInbox.edit"].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        row.tap()
        let picker = app.descendants(matching: .any)["github.issue.state"].firstMatch
        scrollTo(picker)
        picker.tap()
        XCTAssertTrue(onScreen(label: "Als erledigt schließen").isEnabled)
        onScreen(label: "Als nicht geplant schließen").tap()
        tapButton("Sichern")
        let closed = app.buttons["Geschlossenes Issue öffnen"].firstMatch
        XCTAssertTrue(closed.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(row.exists)
        closed.tap()
        scrollTo(picker)
        XCTAssertTrue((picker.value as? String ?? "").contains("Nicht geplant") || picker.label.contains("Nicht geplant"))
        picker.tap()
        onScreen(label: "Wieder öffnen").tap()
        tapButton("Sichern")
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(closed.exists)
    }

    func testPersonalCloseRevokedAtSaveKeepsTheIssueOpen() {
        openInbox("github.personalInbox")
        pressRow("github.personalInbox.edit")
        onScreen(label: "Als erledigt schließen").tap()
        tapButton("Sichern")
        let error = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Kein Zugriff auf diese Quelle."))
        XCTAssertTrue(error.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.navigationBars["Aufgabe"].exists)
        tapButton("Abbrechen")
        XCTAssertTrue(app.buttons["github.personalInbox.edit"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["Geschlossenes Issue öffnen"].exists)
    }

    func testPersonalMenuClosureRequiresSave() {
        openInbox("github.personalInbox")
        pressRow("github.personalInbox.edit")
        onScreen(label: "Als erledigt schließen").tap()
        let picker = app.descendants(matching: .any)["github.issue.state"].firstMatch
        scrollTo(picker)
        XCTAssertTrue((picker.value as? String ?? "").contains("Als erledigt schließen") || picker.label.contains("Als erledigt schließen"))
        tapButton("Abbrechen")
        XCTAssertTrue(app.buttons["github.personalInbox.edit"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["Geschlossenes Issue öffnen"].exists)
    }

    func testJiraAutomaticEmptyAndManualBoard() {
        openInbox("jira.inbox.check")
        let empty = app.staticTexts["jira.inbox.empty"].firstMatch
        XCTAssertTrue(empty.fastWaitForExistence(timeout: Self.timeout))
        let picker = app.descendants(matching: .any)["jira.inbox.source"].firstMatch
        picker.tap()
        XCTAssertTrue(onScreen(label: "Alle Projekte").isEnabled)
        XCTAssertTrue(onScreen(label: "Filter · Wichtig").isEnabled)
        onScreen(label: "Board · Sprint").tap()
        eventually("The board must stay selected") {
            (picker.value as? String ?? "").contains("Sprint") || picker.label.contains("Sprint")
        }
        XCTAssertTrue(empty.fastWaitForExistence(timeout: Self.timeout))
    }

    func testJiraLongPressOffersPermittedWorkflow() {
        openInbox("jira.inbox.check")
        pressRow("jira.inbox.issue.81")
        XCTAssertTrue(onScreen(label: "Mir zuweisen").isEnabled)
        XCTAssertTrue(onScreen(label: "Zuweisen").isEnabled)
        XCTAssertTrue(onScreen(label: "In Jira öffnen").isEnabled)
        XCTAssertFalse(app.buttons["Als nicht geplant schließen"].exists)
        onScreen(label: "Status ändern").tap()
        let picker = app.descendants(matching: .any)["jira.inbox.workflow"].firstMatch
        XCTAssertTrue(picker.fastWaitForExistence(timeout: Self.timeout))
        picker.tap()
        onScreen(label: "Fertig").tap()
        tapButton("Status ändern")
        XCTAssertTrue(app.staticTexts["jira.inbox.empty"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["jira.inbox.issue.81"].exists)
    }

    func testJiraDelayedClaimLabelsReadsAndWrites() throws { try checkDelayedClaim(denied: false) }
    func testJiraDelayedDeniedClaimKeepsIssue() throws { try checkDelayedClaim(denied: true) }

    private func checkDelayedClaim(denied: Bool) throws {
        openInbox("jira.inbox.check")
        let refresh = app.descendants(matching: .any)["Vorgänge werden aktualisiert …"].firstMatch
        let claiming = app.descendants(matching: .any)["Vorgang wird übernommen …"].firstMatch
        XCTAssertTrue(refresh.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(claiming.exists)
        pressRow("jira.inbox.issue.81")
        onScreen(label: "Mir zuweisen").tap()
        XCTAssertTrue(claiming.fastWaitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Jira › Übernahme")
        if denied {
            let alert = app.alerts["Zuweisung fehlgeschlagen"].firstMatch
            XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout))
            alert.buttons["OK"].tap()
            XCTAssertFalse(claiming.exists)
            XCTAssertTrue(app.buttons["jira.inbox.issue.81"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
            XCTAssertFalse(app.staticTexts["jira.inbox.empty"].exists)
        } else {
            XCTAssertTrue(refresh.fastWaitForExistence(timeout: Self.timeout))
            XCTAssertTrue(app.staticTexts["jira.inbox.empty"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        }
        XCTAssertFalse(claiming.exists)
    }

    func testJiraLongPressClaim() {
        openInbox("jira.inbox.check")
        pressRow("jira.inbox.issue.81")
        onScreen(label: "Mir zuweisen").tap()
        XCTAssertTrue(app.staticTexts["jira.inbox.empty"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["jira.inbox.issue.81"].exists)
        returnToTasks()
        XCTAssertFalse(app.buttons["jira.inbox"].exists)
    }
}
