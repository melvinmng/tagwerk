import XCTest

@MainActor
final class FocusProfileUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let english = ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestTextSize", "accessibility5"]
        return Self.morningClockArguments + (name.contains("English") ? english : [])
    }

    private func openEditor(name: String) {
        tapButton("focus.profile.choose")
        tapButton("focus.profile.new")
        let field = app.descendants(matching: .any)["focus.profile.name"].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["focus.profile.save"].firstMatch.isEnabled)
        typeIn("focus.profile.name", text: name)
        eventually("The editor did not accept the profile name") { field.value as? String == name }
    }

    private func save(_ name: String) {
        tapButton("focus.profile.save")
        let picker = app.buttons["focus.profile.choose"].firstMatch
        eventually("The chosen profile was not applied") { picker.exists && picker.value as? String == name }
    }

    private func toggleSource(_ source: String) {
        let row = app.buttons["focus.profile.source.\(source)"].firstMatch
        dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: "Source \(source)")
        let selected = row.isSelected
        row.tap()
        eventually("The source selection did not change") { row.isSelected != selected }
    }

    func testCreateEditSwitchAndStartFromTaskWithFilteredChoices() {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        let title = "Profiltest"
        typeIn("Titel", text: title)
        tapButton("Hinzufügen")
        let row = app.descendants(matching: .any)[AccessibilityID.Tasks.row(title)].firstMatch
        scrollClearOfTabBar(row).press(forDuration: 1)
        onScreen(label: "Fokus starten · 25 min").tap()

        openEditor(name: "Listen")
        let bar = app.navigationBars["Fokusprofil"]
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitUntilGone(app.keyboards.firstMatch)
        tapSettingsSwitch(app.switches["focus.profile.pomodoro"].firstMatch)
        toggleSource("reminders")
        save("Listen")
        XCTAssertTrue(app.buttons[AccessibilityID.Focus.presetDuration(25)].firstMatch.isSelected)
        XCTAssertTrue(app.staticTexts["focus.profile.excluded"].firstMatch.exists)
        tapButton("focus.profile.tasks")
        let choices = app.buttons.matching(identifier: "focus.profile.task")
        XCTAssertTrue(choices.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(choices.allElementsBoundByIndex.contains { $0.label.contains(title) })
        tapButton("Ohne Aufgabe")

        tapButton("focus.profile.edit")
        XCTAssertTrue(app.navigationBars["Fokusprofil"].fastWaitForExistence(timeout: Self.timeout))
        toggleSource("reminders")
        toggleSource("local")
        save("Listen")
        tapButton("focus.profile.choose")
        tapButton("focus.profile.none")
        XCTAssertTrue(app.buttons["focus.profile.edit"].firstMatch.waitForNonExistence(timeout: Self.timeout))
        XCTAssertEqual(app.switches[AccessibilityID.Focus.pomodoro].firstMatch.value as? String, "1")
        tapButton("focus.profile.choose")
        tapButton("focus.profile.item")
        tapButton("focus.profile.tasks")
        let matching = choices.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        scrollTo(matching)
        matching.tap()
        tapButton(AccessibilityID.Focus.startSheetStart)
        let active = app.descendants(matching: .any)["focus.profile.running"].firstMatch
        XCTAssertTrue(active.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(active.label.contains("Listen"))
        XCTAssertTrue(onScreen(.staticText, label: title).exists)
        XCTAssertTrue(app.buttons[AccessibilityID.Focus.done].firstMatch.exists)
        tapButton("Schließen")
        let summary = app.descendants(matching: .any)["tasks.focus.filter"].firstMatch
        dragUntilClearOfBars(summary, towardsTopWhileAbsent: true, what: "Active task filter")
        XCTAssertTrue(summary.label.contains("Aufgabenfilter · Listen"))
        XCTAssertTrue(summary.label.contains("Quellen · Lokal"))
        XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.Tasks.sourceFilter].firstMatch.exists)
        let reminder = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Bericht überarbeiten")].firstMatch
        XCTAssertFalse(reminder.exists)
        _ = scrollClearOfTabBar(row)
        tapButton(AccessibilityID.Focus.bar)
        tapButton(AccessibilityID.Focus.done)
        waitUntilGone(app.buttons[AccessibilityID.Focus.done].firstMatch)
        let manual = app.segmentedControls[AccessibilityID.Tasks.sourceFilter].buttons["Alle"].firstMatch
        dragUntilClearOfBars(manual, towardsTopWhileAbsent: true, what: "Manual task filter")
        XCTAssertTrue(manual.isSelected)
        XCTAssertFalse(summary.exists)
        _ = scrollClearOfTabBar(reminder)
    }

    func testEnglishDefaultAtAX5AppliesToTheNextFreeStartOnly() throws {
        tab("Log")
        let start = app.buttons["Start without a task"].firstMatch
        dragUntilClearOfBars(start, towardsTopWhileAbsent: false, what: "Free start")
        start.tap()
        let name = "Review meeting notes"
        openEditor(name: name)
        save(name)
        tapButton("focus.profile.choose")
        tapButton("focus.profile.none")
        let picker = app.buttons["focus.profile.choose"].firstMatch
        eventually("The current draft still has a profile") { picker.exists && picker.value as? String == "No profile" }
        picker.tap()
        let defaults = app.buttons["focus.profile.preference"].firstMatch
        dragUntilClearOfBars(defaults, towardsTopWhileAbsent: false, what: "Default profile")
        XCTAssertEqual(defaults.label, "Select default profile")
        XCTAssertEqual(defaults.value as? String, "No profile")
        defaults.tap()
        let row = app.buttons["focus.preference.item"].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(row.label, name)
        XCTAssertGreaterThanOrEqual(row.frame.height, Self.minimumTapTarget)
        row.tap()
        eventually("The profile was not selected") { row.isSelected }
        XCTAssertFalse(app.buttons["focus.preference.none"].firstMatch.isSelected)
        try AuditAllowlist.audit(app, screen: "Default profile AX5", for: [.textClipped, .elementDetection])
        app.navigationBars["Select default profile"].buttons.element(boundBy: 0).tap()
        eventually("The default profile is missing from the picker") { defaults.exists && defaults.value as? String == name }
        tapButton("Close")
        eventually("The default replaced the open draft") { picker.exists && picker.value as? String == "No profile" }
        tapButton("Close")
        XCTAssertTrue(picker.waitForNonExistence(timeout: Self.timeout))
        dragUntilClearOfBars(start, towardsTopWhileAbsent: false, what: "Free start")
        start.tap()
        eventually("The new start did not use the default profile") { picker.exists && picker.value as? String == name }
    }

    func testEnglishFreeStartAtAX5ExposesTheProfileNameAndActions() throws {
        tab("Log")
        let start = app.buttons["Start without a task"].firstMatch
        dragUntilClearOfBars(start, towardsTopWhileAbsent: false, what: "Free start")
        start.tap()
        let picker = app.buttons["focus.profile.choose"].firstMatch
        XCTAssertTrue(picker.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(picker.label, "Choose focus profile")
        XCTAssertEqual(picker.value as? String, "No profile")
        let name = "Reading and reviewing a long report"
        openEditor(name: name)
        app.navigationBars["Focus profile"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitUntilGone(app.keyboards.firstMatch)
        toggleSource("local")
        save(name)
        let edit = app.buttons["focus.profile.edit"].firstMatch
        dragUntilClearOfBars(edit, towardsTopWhileAbsent: false, what: "Edit profile")
        XCTAssertEqual(edit.label, "Edit profile")
        XCTAssertGreaterThanOrEqual(edit.frame.height, Self.minimumTapTarget)
        XCTAssertTrue(app.buttons[AccessibilityID.Focus.startSheetStart].isHittable)
        try AuditAllowlist.audit(app, screen: "Focus profile AX5", for: [.textClipped, .elementDetection])
        let preview = app.descendants(matching: .any)["focus.profile.filter"].firstMatch
        XCTAssertTrue(preview.label.contains("Sources · Local"))
        tapButton(AccessibilityID.Focus.startSheetStart)
        XCTAssertTrue(app.buttons[AccessibilityID.Focus.pause].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Close")
        tab("Tasks")
        let summary = app.descendants(matching: .any)["tasks.focus.filter"].firstMatch
        XCTAssertTrue(summary.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(summary.label.contains("Task filter · " + name))
        XCTAssertTrue(summary.label.contains("Sources · Local"))
        XCTAssertTrue(summary.label.contains("manual selection"))
        try AuditAllowlist.audit(app, screen: "Task filter AX5", for: [.textClipped, .elementDetection])
    }
}
