import XCTest

@MainActor
final class PlaybookUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let clock = Self.morningClockArguments
        if name.contains("JumpToFirstMissingApproval") { return clock + ["-TagwerkUITestTextSize", "accessibility5"] }
        if name.contains("Jira") {
            return clock + ["-TagwerkUITestJiraTasks"] + (name.contains("NoDue") ? ["-TagwerkUITestJiraNoDueField"] : [])
        }
        return name.contains("English")
            ? clock + ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestTextSize", "accessibility5"]
            : clock
    }

    private func tap(_ id: String) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.fastWaitForExistence(timeout: Self.timeout), id)
        if !button.isHittable {
            dragUntilClearOfBars(button, towardsTopWhileAbsent: false, what: id)
        }
        button.tap()
    }

    private func createDraft(english: Bool = false) {
        tab(english ? "Tasks" : "Aufgaben")
        let entry = app.buttons["playbooks.open"].firstMatch
        dragUntilClearOfBars(entry, towardsTopWhileAbsent: false, what: "Playbooks")
        XCTAssertEqual(entry.label, "Playbooks")
        entry.tap()
        tap("playbooks.new")
        XCTAssertTrue(app.buttons["playbooks.save"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["playbooks.save"].isEnabled)
        typeIn("playbooks.title", text: "Release")
        XCTAssertFalse(app.buttons["playbooks.save"].isEnabled)
    }

    private func addStep(_ title: String) {
        tap("playbooks.add")
        XCTAssertTrue(app.buttons["playbooks.step.done"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["playbooks.step.done"].isEnabled)
        typeIn("playbooks.step.title", text: title)
        tap("playbooks.step.done")
        waitUntilGone(app.buttons["playbooks.step.done"])
    }

    func testSaveEditReopenChooseDeadlineAndExcludeOneStep() {
        createDraft()
        addStep("Review")
        addStep("Publish")
        tap("playbooks.save")
        let saved = app.buttons["playbooks.template"].firstMatch
        XCTAssertTrue(saved.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(saved.label.contains("Release"))
        saved.tap()
        tap("playbooks.step")
        XCTAssertTrue(app.buttons["playbooks.step.done"].fastWaitForExistence(timeout: Self.timeout))
        let title = app.textFields["playbooks.step.title"].firstMatch
        replaceText(of: title.exists ? title : app.textViews["playbooks.step.title"].firstMatch, with: "Check")
        tap("playbooks.step.done")
        waitUntilGone(app.buttons["playbooks.step.done"])
        tap("playbooks.save")
        tap("playbooks.template")
        tap("playbooks.preview")
        tap("playbooks.events")
        let deadline = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@ AND label CONTAINS %@",
                                                       "playbooks.event", "Frist", "Anmeldung Abschlussarbeit")).firstMatch
        scrollTo(deadline)
        deadline.tap()
        XCTAssertTrue(app.buttons["Datum manuell wählen"].fastWaitForExistence(timeout: Self.timeout))
        let first = app.switches.matching(NSPredicate(format: "label == %@", "Check")).firstMatch
        scrollTo(first)
        setSwitchByDragging(first, to: false)
        let second = app.switches.matching(NSPredicate(format: "label == %@", "Publish")).firstMatch
        scrollTo(second)
        XCTAssertEqual(second.value as? String, "1")
        let count = app.descendants(matching: .any)["playbooks.count"].firstMatch
        dragUntilClearOfBars(count, towardsTopWhileAbsent: true, what: "Selected step count")
        XCTAssertTrue(count.label.lowercased().contains("1 von 2"), count.label)
    }

    private func chooseJira() {
        tap("playbooks.destination")
        tap("playbooks.source")
        onScreen(label: "Jira").tap()
        tap("playbooks.jira.project")
        tap("playbooks.jira.type")
    }

    func testJumpToFirstMissingApprovalDoesNotApproveItAX5() throws {
        createDraft()
        addStep("Alpha")
        addStep("Beta")
        addStep("Local")
        dragUntilClearOfBars(app.buttons["playbooks.preview"].firstMatch, towardsTopWhileAbsent: true, what: "Preview")
        tap("playbooks.preview")
        for title in ["Alpha", "Beta"] {
            let destination = app.buttons.matching(NSPredicate(
                format: "identifier == %@ AND label CONTAINS %@", "playbooks.destination", title)).firstMatch
            scrollTo(destination)
            destination.tap()
            tap("playbooks.source")
            onScreen(label: "Erinnerungen").tap()
            let list = app.buttons.matching(NSPredicate(
                format: "identifier == %@ AND label == %@", "playbooks.list", "Demo Aufgaben")).firstMatch
            scrollTo(list)
            list.tap()
            waitUntilGone(list)
        }
        tap("playbooks.review")
        let second = app.switches.matching(NSPredicate(format: "label CONTAINS %@", "Beta")).firstMatch
        scrollTo(second, maxSwipes: 24)
        setSwitchByDragging(second, to: true)
        let count = app.staticTexts["playbooks.approvedCount"].firstMatch
        scrollTo(count)
        XCTAssertEqual(count.label, "1 von 2 Übertragungen freigegeben")
        let confirm = app.buttons["playbooks.confirm"].firstMatch
        scrollTo(confirm)
        XCTAssertFalse(confirm.isEnabled)
        try Self.exportLayout(app, screen: "Playbooks › Offene Freigabe")
        dragUntilClearOfBars(app.buttons["playbooks.findApproval"].firstMatch, towardsTopWhileAbsent: true, what: "Find approval")
        tap("playbooks.findApproval")
        let first = app.switches.matching(NSPredicate(format: "label CONTAINS %@", "Alpha")).firstMatch
        eventually("Jump did not reveal the first switch") { first.isHittable }
        try Self.exportLayout(app, screen: "Playbooks › Freigabesprung")
        XCTAssertEqual(first.value as? String, "0")
        setSwitchByDragging(first, to: true)
        scrollTo(confirm, maxSwipes: 24)
        XCTAssertTrue(confirm.isEnabled)
        XCTAssertFalse(app.buttons["playbooks.findApproval"].exists)
    }

    func testCancelUnsavedTemplate() {
        createDraft()
        tap("playbooks.cancel")
        XCTAssertTrue(app.buttons["playbooks.new"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["playbooks.template"].exists)
    }

    func testJiraReleaseReopenDuplicateAndUndoOnlyLocalTasks() {
        createDraft()
        addStep("Ticket")
        addStep("Outline")
        tap("playbooks.save")
        tap("playbooks.template")
        tap("playbooks.preview")
        chooseJira()
        waitUntilGone(app.buttons["playbooks.jira.type"])
        tap("playbooks.review")
        let released = app.switches["playbooks.release"].firstMatch
        dragUntilClearOfBars(released, towardsTopWhileAbsent: false, what: "Jira release")
        XCTAssertTrue(released.label.contains("Ticket"), released.label)
        let confirm = app.buttons["playbooks.confirm"].firstMatch
        scrollTo(confirm)
        XCTAssertFalse(confirm.isEnabled)
        dragUntilClearOfBars(released, towardsTopWhileAbsent: true, what: "Jira release")
        setSwitchByDragging(released, to: true)
        scrollTo(confirm)
        XCTAssertTrue(confirm.isEnabled)
        confirm.tap()
        let progress = app.descendants(matching: .any)["playbooks.progress"].firstMatch
        eventually("Both the local and Jira tasks should be created") {
            progress.exists && progress.label.contains("Angelegt: 2")
        }
        tap("playbooks.close")
        let warning = app.descendants(matching: .any)["playbooks.duplicate"].firstMatch
        dragUntilClearOfBars(warning, towardsTopWhileAbsent: true, what: "Duplicate warning")
        tap("playbooks.run")
        let undo = app.buttons["playbooks.undo"].firstMatch
        // The tab bar belongs to the underlying task list, outside this modal.
        scrollTo(undo)
        XCTAssertEqual(undo.label, "Lokale Rücknahme prüfen")
        undo.tap()
        let removal = app.buttons["playbooks.undo.confirm"].firstMatch
        scrollTo(removal)
        // The underlying run still lists both tasks. Inspect only the pending deletion.
        let preview = app.collectionViews.containing(.button, identifier: "playbooks.undo.confirm").firstMatch
        XCTAssertTrue(preview.exists)
        let tasks = preview.descendants(matching: .any).matching(identifier: "playbooks.task")
        XCTAssertEqual(tasks.count, 1)
        XCTAssertTrue(tasks.firstMatch.label.contains("Outline"), tasks.firstMatch.label)
        XCTAssertFalse(tasks.matching(NSPredicate(format: "label CONTAINS %@", "Ticket")).firstMatch.exists)
        removal.tap()
        waitUntilGone(removal)
        let undone = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "playbooks.outcome", "Lokal zurückgenommen")).firstMatch
        scrollTo(undone)
        dragUntilClearOfBars(progress, towardsTopWhileAbsent: true, what: "Remaining tasks")
        XCTAssertTrue(progress.label.contains("Angelegt: 1"), progress.label)
        XCTAssertFalse(app.buttons["playbooks.resume"].exists)
    }

    func testJiraNoDueFieldDoesNotSelectAnIncompatibleTarget() {
        createDraft()
        addStep("Ticket")
        tap("playbooks.preview")
        chooseJira()
        waitFor("Projekt oder Vorgangstyp unterstützt diese Aufgabenfelder nicht. Prüfe die Pflichtfelder in Jira.")
        XCTAssertTrue(app.buttons["playbooks.jira.type"].exists)
    }

    func testReminderUsesOnlyTheSelectedDemoList() {
        createDraft()
        addStep("Call")
        tap("playbooks.preview")
        tap("playbooks.destination")
        tap("playbooks.source")
        onScreen(label: "Erinnerungen").tap()
        let list = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                   "playbooks.list", "Demo Aufgaben")).firstMatch
        scrollTo(list)
        list.tap()
        tap("playbooks.review")
        let released = app.switches["playbooks.release"].firstMatch
        scrollTo(released)
        setSwitchByDragging(released, to: true)
        tap("playbooks.confirm")
        let outcome = app.descendants(matching: .any)["playbooks.outcome"].firstMatch
        eventually("The reminder should have a receipt") { outcome.exists && outcome.label.contains("Angelegt") }
        XCTAssertFalse(app.buttons["playbooks.undo"].exists)
    }

    func testEnglishPreviewAtAX5() throws {
        createDraft(english: true)
        addStep("Review")
        let preview = app.buttons["playbooks.preview"].firstMatch
        dragUntilClearOfBars(preview, towardsTopWhileAbsent: true, what: "Preview")
        XCTAssertEqual(preview.label, "Preview")
        try AuditAllowlist.audit(app, screen: "Playbook editor AX5", for: [.textClipped, .elementDetection])
        preview.tap()
        let events = app.buttons["playbooks.events"].firstMatch
        XCTAssertTrue(events.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(events.label, "Choose calendar event")
        let inclusion = app.switches["playbooks.include"].firstMatch
        dragUntilClearOfBars(inclusion, towardsTopWhileAbsent: false, what: "Step selection")
        XCTAssertEqual(inclusion.label, "Review")
        XCTAssertEqual(inclusion.value as? String, "1")
        try AuditAllowlist.audit(app, screen: "Playbook preview AX5", for: [.textClipped, .elementDetection])
        let review = app.buttons["playbooks.review"].firstMatch
        dragUntilClearOfBars(review, towardsTopWhileAbsent: false, what: "Review tasks")
        XCTAssertEqual(review.label, "Review tasks")
        review.tap()
        let confirm = app.buttons["playbooks.confirm"].firstMatch
        dragUntilClearOfBars(confirm, towardsTopWhileAbsent: false, what: "Confirm creation")
        XCTAssertEqual(confirm.label, "Confirm and create tasks")
        XCTAssertFalse(app.staticTexts["playbooks.approvedCount"].exists)
        try AuditAllowlist.audit(app, screen: "Playbook confirmation AX5", for: [.textClipped, .elementDetection])
        confirm.tap()
        let outcome = app.descendants(matching: .any)["playbooks.outcome"].firstMatch
        dragUntilClearOfBars(outcome, towardsTopWhileAbsent: false, what: "Local receipt")
        eventually("The local task should have a receipt") { outcome.exists && outcome.label.contains("Created") }
        try AuditAllowlist.audit(app, screen: "Playbook receipt AX5", for: [.textClipped, .elementDetection])
    }
}
