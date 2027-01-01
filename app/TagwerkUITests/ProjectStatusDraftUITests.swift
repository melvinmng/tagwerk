import XCTest

@MainActor
final class ProjectStatusDraftUITests: ProjectProgressUITestCase {
    override var extraLaunchArguments: [String] {
        let clock = ["-TagwerkUITestNow", "2026-12-24T09:30"]
        if name.contains("English") {
            return clock + ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestTextSize", "accessibility5"]
        }
        return clock
    }

    func testProjectDraftControlsAndExplicitSave() {
        openOverview()
        openProject("Beispiel-Projekt")
        let entry = app.buttons["statusDraft.open"].firstMatch
        scrollTo(entry, what: "Status draft entry")
        XCTAssertEqual(entry.label, "Status-Entwurf erstellen")
        entry.tap()
        onScreen(label: "Ausgabeformat").tap()
        onScreen(label: "Markdown").tap()
        for name in ["title", "numbers"] {
            let toggle = app.switches["statusDraft." + name].firstMatch
            scrollTo(toggle, what: name)
            XCTAssertEqual(toggle.value as? String, "0")
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        let active = app.switches["statusDraft.inProgress"].firstMatch
        scrollTo(active, what: "In progress toggle")
        XCTAssertEqual(active.label, "In Arbeit")
        active.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let time = app.switches["statusDraft.time"].firstMatch
        scrollTo(time, what: "Time toggle")
        XCTAssertEqual(time.value as? String, "0")
        time.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let preview = app.staticTexts["statusDraft.preview"].firstMatch
        scrollTo(preview, what: "Markdown preview")
        XCTAssertTrue(preview.label.hasPrefix("# Projektstatus"))
        XCTAssertTrue(preview.label.contains("## Blocker/Warten"))
        XCTAssertTrue(preview.label.contains(##"Beispiel\-Projekt"##))
        XCTAssertTrue(preview.label.contains(##"\#236"##))
        XCTAssertTrue(preview.label.contains("240 min"))
        XCTAssertFalse(preview.label.contains("In Arbeit"))
        XCTAssertFalse(preview.label.contains("Zugangsdaten"))
        let copy = app.buttons["statusDraft.copy"].firstMatch
        scrollTo(copy, what: "Copy")
        copy.tap()
        let save = app.buttons["statusDraft.save"].firstMatch
        scrollTo(save, what: "Save as note")
        XCTAssertTrue(app.buttons["statusDraft.share"].firstMatch.exists)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        eventually("Save did not finish") { save.exists && !save.isEnabled }
    }

    func testEnglishWeeklyDraftAtAX5UsesSelectedWeekAndAccessibleLabels() throws {
        tab("Log")
        onScreen(label: "Weekly review").tap()
        onScreen(label: "Previous week").tap()
        let entry = app.buttons["statusDraft.open"].firstMatch
        dragUntilClearOfBars(entry, towardsTopWhileAbsent: false, what: "Weekly status draft entry")
        XCTAssertEqual(entry.label, "Create status draft")
        entry.tap()
        let completed = app.switches["statusDraft.completed"].firstMatch
        dragUntilClearOfBars(completed, towardsTopWhileAbsent: false, what: "Completed toggle")
        XCTAssertEqual(completed.label, "Completed during the period")
        XCTAssertEqual(completed.value as? String, "1")
        try AuditAllowlist.audit(app, screen: "Weekly status draft AX5", for: [.textClipped, .elementDetection])
        let preview = app.staticTexts["statusDraft.preview"].firstMatch
        scrollTo(preview, maxSwipes: 18)
        XCTAssertTrue(preview.label.contains("2026-12-14 – 2026-12-20"), preview.label)
        XCTAssertTrue(preview.label.contains("Upcoming deadlines"))
        XCTAssertFalse(preview.label.contains("Time spent"))
        XCTAssertFalse(preview.label.contains("kcal"))
        XCTAssertFalse(preview.label.contains("Local"))
        XCTAssertFalse(app.buttons["statusDraft.shorten"].exists)
        let copy = app.buttons["statusDraft.copy"].firstMatch
        scrollTo(copy, maxSwipes: 18)
        XCTAssertEqual(copy.label, "Copy")
        try AuditAllowlist.audit(app, screen: "Weekly status draft actions AX5", for: [.textClipped])
    }
}
