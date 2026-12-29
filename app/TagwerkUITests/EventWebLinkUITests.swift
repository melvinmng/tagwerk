import XCTest

final class EventWebLinkUITests: DayPlannerUITestCase {
    override var extraLaunchArguments: [String] {
        let appearance = name.contains("LargestText")
            ? ["-TagwerkUITestTextSize", "accessibility5", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
            : []
        return Self.plannerDayArguments + ["-TagwerkUITestEventLinks"] + appearance
    }

    private var openLink: XCUIElement { app.buttons[AccessibilityID.EventLink.open].firstMatch }
    private var copyLink: XCUIElement { app.buttons[AccessibilityID.EventLink.copy].firstMatch }

    func testReadOnlyEventShowsTheHostAndCopiesOnTap() {
        openPlannerDay()
        openEvent("Team-Jour-fixe")
        verifyLinkActions(open: "Link öffnen", copy: "Link kopieren", copied: "Link kopiert")
    }

    func testLargestTextShowsEnglishLinkActions() throws {
        openPlannerDay(english: true)
        openEvent("Team-Jour-fixe", english: true)
        verifyLinkActions(open: "Open link", copy: "Copy link", copied: "Link copied")
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Plan › Event link (AX5)", for: [.textClipped])
    }

    func testInternalURLAndNotesOnlyDoNotShowLinkActions() {
        openPlannerDay()
        showDayListFromControls()
        let done = app.buttons["Fertig"].firstMatch
        openEvent("Termin mit internem Link")
        verifyNoLinkActions()
        done.tap()
        waitUntilGone(done)

        openEvent("Termin mit Link in Notiz")
        XCTAssertFalse(openLink.exists)
        XCTAssertFalse(copyLink.exists)
        scrollTo(app.staticTexts["https://notes.example.com/room"].firstMatch)
        verifyNoLinkActions()
    }

    private func openEvent(_ title: String, english: Bool = false) {
        // The list announces the start time first, the grid announces the title first.
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        guard revealInDayView(entry, english: english) else { return }
        entry.tap()
        XCTAssertTrue(app.buttons[english ? "Done" : "Fertig"].firstMatch.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(app.staticTexts["entry.title"].firstMatch.label, title)
    }

    private func verifyLinkActions(open: String, copy: String, copied: String) {
        scrollTo(openLink)
        XCTAssertTrue(openLink.isEnabled)
        XCTAssertEqual(openLink.label, open)
        XCTAssertEqual(openLink.value as? String, "meet.conference.example.com")
        XCTAssertGreaterThanOrEqual(openLink.frame.height, Self.minimumTapTarget)

        scrollTo(copyLink)
        let confirmation = app.staticTexts[copied].firstMatch
        XCTAssertFalse(confirmation.exists)
        XCTAssertTrue(copyLink.isEnabled)
        XCTAssertEqual(copyLink.label, copy)
        XCTAssertEqual(copyLink.value as? String, "meet.conference.example.com")
        XCTAssertGreaterThanOrEqual(copyLink.frame.height, Self.minimumTapTarget)
        copyLink.tap()
        scrollTo(confirmation)
        XCTAssertEqual(app.state, .runningForeground)
    }

    private func verifyNoLinkActions() {
        let start = app.datePickers.firstMatch
        for _ in 0..<4 {
            XCTAssertFalse(openLink.exists)
            XCTAssertFalse(copyLink.exists)
            if start.exists && start.isHittable { return }
            dragPage(towardsTop: false)
        }
        XCTFail("Could not reach the time fields of the event")
    }
}
