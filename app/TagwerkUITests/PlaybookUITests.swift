import XCTest

@MainActor
final class PlaybookUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let clock = Self.morningClockArguments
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
    }
}
