import XCTest

/// The planner fixture supplies a read-only event. No sign-in or participant data is needed.
final class MeetingPreparationUITests: DayPlannerUITestCase {
    override var extraLaunchArguments: [String] {
        let appearance = name.contains("English")
            ? ["-TagwerkUITestTextSize", "accessibility5", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
            : []
        return Self.plannerDayArguments + ["-TagwerkUITestMeetingPreparation", "-TagwerkUITestPlannerWaiting"] + appearance
    }

    func testReadOnlyMeetingStartsGermanNote() throws {
        try startNote(english: false, headings: ["Agenda", "Entscheidungen", "Offene Punkte"])
    }

    func testEnglishMeetingWithLargestText() throws {
        try startNote(english: true, headings: ["Agenda", "Decisions", "Open items"])
    }

    private func startNote(english: Bool, headings: [String]) throws {
        openPlannerDay(english: english)
        let event = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Team-Jour-fixe")).firstMatch
        guard revealInDayView(event, english: english) else { return }
        // The trailing focus action overlaps the midpoint at accessibility sizes.
        event.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        let prepare = app.buttons[AccessibilityID.Meeting.prepare].firstMatch
        XCTAssertTrue(app.staticTexts["entry.title"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        scrollTo(prepare)
        XCTAssertEqual(prepare.label, english ? "Prepare" : "Vorbereiten")
        prepare.tap()
        let note = app.buttons[AccessibilityID.Meeting.note].firstMatch
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Team-Jour-fixe …"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        waitUntilGone(app.staticTexts["entry.title"].firstMatch)
        // The planner behind the sheet still exposes the original event title.
        let briefing = app.collectionViews.containing(.button, identifier: AccessibilityID.Meeting.note).firstMatch
        XCTAssertTrue(briefing.exists)
        XCTAssertTrue(briefing.staticTexts["Team-Jour-fixe …"].exists)
        XCTAssertFalse(briefing.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", "@example.invalid")).firstMatch.exists)
        scrollTo(note)
        XCTAssertEqual(note.label, english ? "Open meeting note" : "Meeting-Notiz öffnen")
        XCTAssertGreaterThanOrEqual(note.frame.height, Self.minimumTapTarget)
        if !english {
            XCTAssertTrue(app.staticTexts["Angebot Müller prüfen"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        }
        // The pushed page can expose its controls while its sheet is still expanding.
        let bar = app.navigationBars[english ? "Prepare" : "Vorbereiten"].firstMatch
        // The medium sheet has side margins. Its navigation bar and list
        // should be aligned with each other once the push has completed.
        eventually("The briefing and note action have not settled inside the sheet") {
            bar.exists && briefing.exists && note.isHittable &&
                abs(bar.frame.midX - self.app.frame.midX) < 2 &&
                abs(briefing.frame.midX - bar.frame.midX) < 2 &&
                briefing.frame.contains(note.frame)
        }
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Plan › Meeting preparation", for: [.textClipped, .sufficientElementDescription])
        note.tap()
        let editor = app.textViews.firstMatch
        eventually("The meeting template did not open for editing") {
            guard editor.exists, let text = editor.value as? String else { return false }
            return !text.contains("@") && headings.allSatisfy { text.contains("## " + $0) }
        }
    }
}
