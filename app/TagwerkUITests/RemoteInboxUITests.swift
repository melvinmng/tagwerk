import XCTest

/// Enter through Tasks. All writes stay in the simulator's in-memory services.
final class RemoteInboxUITests: ProjectBoardUITestCase {
    override var extraLaunchArguments: [String] {
        if name.contains("Personal") {
            return ["-TagwerkUITestPersonalInbox"] + (name.contains("Revoked") ? ["-TagwerkUITestRevokeClose"] : [])
        }
        if name.contains("Jira") {
            return ["-TagwerkUITestJiraTasks"] + (name.contains("Empty") ? [] : ["-TagwerkUITestJiraInbox"])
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

    func testGitHubClaimViaLongPress() {
        openInbox("github.inbox")
        pressRow("github.inbox.issue.t10")
        XCTAssertTrue(onScreen(label: "Zuweisen").isEnabled)
        XCTAssertTrue(onScreen(label: "Als erledigt schließen").isEnabled)
        XCTAssertTrue(onScreen(label: "Als nicht geplant schließen").isEnabled)
        onScreen(label: "Mir zuweisen").tap()
        XCTAssertTrue(app.descendants(matching: .any)["github.inbox.empty"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["github.inbox.issue.t10"].exists)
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
        openInbox("jira.inbox")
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
        openInbox("jira.inbox")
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

    func testJiraLongPressClaim() {
        openInbox("jira.inbox")
        pressRow("jira.inbox.issue.81")
        onScreen(label: "Mir zuweisen").tap()
        XCTAssertTrue(app.staticTexts["jira.inbox.empty"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["jira.inbox.issue.81"].exists)
    }
}
