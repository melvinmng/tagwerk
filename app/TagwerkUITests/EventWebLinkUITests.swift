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

    func testSearchMenuShowsTheHostAndKeepsSearchOpenAfterCopying() {
        let hit = openSearchMenu("Team-Jour-fixe")
        let open = app.buttons["Link öffnen · meet.conference.example.com"].firstMatch
        let copy = app.buttons["Link kopieren · meet.conference.example.com"].firstMatch
        XCTAssertTrue(open.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(open.isEnabled)
        XCTAssertTrue(copy.fastWaitForExistence(timeout: Self.timeout))
        copy.tap()
        waitUntilGone(copy)
        eventually("Search did not return after copying") { hit.exists && hit.isHittable }
        XCTAssertFalse(app.staticTexts["entry.title"].firstMatch.exists)
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testSearchMenuHidesInternalLink() {
        verifyNoSearchLinkActions("Termin mit internem Link")
    }

    func testSearchMenuIgnoresLinkInNotes() {
        verifyNoSearchLinkActions("Termin mit Link in Notiz")
    }

    private func verifyNoSearchLinkActions(_ title: String) {
        _ = openSearchMenu(title)
        let actions = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@",
                                                        "Link öffnen", "Link kopieren"))
        XCTAssertEqual(actions.count, 0)
    }

    private func openSearchMenu(_ title: String) -> XCUIElement {
        openSearch(typing: title + "\n")
        waitUntilGone(app.keyboards.firstMatch)
        let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Termin, " + title)).firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        hit.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Im Plan zeigen"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        return hit
    }

    private func openEvent(_ title: String, english: Bool = false) {
        // The list announces the start time first, the grid announces the title first.
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        guard revealInDayView(entry, english: english) else { return }
        entry.tap()
        XCTAssertTrue(app.buttons[english ? "Done" : "Fertig"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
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
