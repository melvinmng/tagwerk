import XCTest

/// Shared steps of the tests of the question "Wen hast du heute gesehen?" in the evening wrap-up (#431). The clock is pinned to the
/// evening (19:30) for every test, so the routine day is the same day at every hour of a run, also shortly after midnight; the demo
/// data holds the ten invented friends of `FriendsUITestCase` (with the standard circles Jonas, David, Ben and Nina are red, Opa Karl
/// and Lea yellow, Paul and Tim green, Sophie open and Mara paused). The tests check identifiers and the beginning of texts, never a
/// date.
@MainActor
class FriendsEveningUITestCase: FriendsUITestCase {
    override var extraLaunchArguments: [String] { friendsArguments + UITestCase.eveningClockArguments }

    /// A chip of the question, named by the given name.
    func chip(_ name: String) -> XCUIElement { app.buttons[AccessibilityID.FriendsEvening.chip(name)].firstMatch }

    /// The chip "Andere …".
    var otherChip: XCUIElement { app.buttons[AccessibilityID.FriendsEvening.other].firstMatch }

    /// Erfassen › Tagesabschluss. The entry lies below the fold of the list at the largest text size, so the list is scrolled until a
    /// match can be tapped.
    func openEvening(file: StaticString = #filePath, line: UInt = #line) {
        tab("Erfassen", file: file, line: line)
        let entries = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Tagesabschluss.*"))
        var opened = false
        for _ in 0..<12 where !opened {
            if let entry = entries.allElementsBoundByIndex.first(where: { $0.isHittable }) {
                entry.tap()
                opened = true
            } else {
                dragPage(towardsTop: false)
            }
        }
        XCTAssertTrue(opened, "The entry Tagesabschluss is not reachable by scrolling", file: file, line: line)
        XCTAssertTrue(app.navigationBars["Tagesabschluss"].fastWaitForExistence(timeout: Self.timeout), "The evening sheet did not open",
                      file: file, line: line)
    }

    /// Scrolls the sheet until the chip can be tapped. The question lies below the checklist, so at the largest text size it takes
    /// several drags.
    func scrollToChip(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        scrollTo(chip(name), maxSwipes: 20, file: file, line: line)
    }

    /// Scrolls the chip into the upper part of the screen. `scrollToChip` stops as soon as the chip can be hit, which at the largest text
    /// size is the moment its top edge appears at the bottom of the screen (run 49011528758: frame y 864 of 874 pt); an audit of the
    /// contrast takes its colours from the pixels of the element, so it must lie completely on screen.
    func scrollChipIntoView(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        scrollToChip(name, file: file, line: line)
        var drags = 0
        while chip(name).frame.maxY > app.frame.height * 0.75, drags < 6 {
            dragPage(towardsTop: false)
            drags += 1
        }
    }

    /// Scrolls the list "Freunde" until the row of a person can be hit, wherever the list stands. The page keeps its scroll position
    /// while another tab is shown, and a person who turns red moves up to "Melde dich", above the fold; `scrollTo` only drags down.
    func scrollToRowFromAnywhere(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = row(name)
        var drags = 0
        while !(element.exists && element.isHittable), drags < 6 {
            dragPage(towardsTop: true)
            drags += 1
        }
        scrollTo(element, maxSwipes: 16, file: file, line: line)
    }

    /// The value of a chip: "eingetragen" or "nicht eingetragen".
    func chipValue(_ name: String) -> String { chip(name).value as? String ?? "" }

    /// Closes the wrap-up with "Abschließen".
    func closeEvening(file: StaticString = #filePath, line: UInt = #line) {
        let finish = app.buttons["Abschließen"].firstMatch
        XCTAssertTrue(finish.fastWaitForExistence(timeout: Self.timeout), "The button \"Abschließen\" is missing", file: file, line: line)
        finish.tap()
        waitUntilGone(app.navigationBars["Tagesabschluss"])
    }
}

final class FriendsEveningUITests: FriendsEveningUITestCase {
    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    func testEveningAsksWhoYouSaw() {
        openEvening()
        scrollToChip("Jonas")
        XCTAssertTrue(app.staticTexts["Wen hast du heute gesehen?"].exists, "The heading of the question is missing")
        XCTAssertEqual(chipValue("Jonas"), "nicht eingetragen", "Jonas starts marked")
        let chips = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", AccessibilityID.FriendsEvening.chipPrefix))
        XCTAssertEqual(chips.element(boundBy: 0).identifier, AccessibilityID.FriendsEvening.chip("Jonas"),
                       "The most urgent person is not the first chip")
        // Eight chips in the order of urgency: the four red, the two yellow, the two green. Sophie (open) is the ninth, Mara is paused.
        XCTAssertEqual(chips.count, 8, "The question does not show eight chips")
        for name in ["David", "Ben", "Nina", "Opa Karl", "Lea", "Paul", "Tim"] {
            XCTAssertTrue(chip(name).exists, "The chip of \(name) is missing")
        }
        XCTAssertFalse(chip("Sophie").exists, "A ninth chip shows")
        XCTAssertFalse(chip("Mara").exists, "A paused person has a chip")
        XCTAssertTrue(otherChip.exists, "The chip \"Andere …\" is missing")
    }

    func testTapLogsMeetingAndSecondTapRemovesIt() {
        openEvening()
        scrollToChip("Jonas")
        chip("Jonas").tap()
        eventually("The chip of Jonas is not marked after the tap") { self.chipValue("Jonas") == "eingetragen" }
        closeEvening()

        openFriends()
        // Jonas is green now and stands in "Alles gut" below the fold, where the list has not built the row yet.
        scrollTo(row("Jonas"), maxSwipes: 16)
        XCTAssertTrue(row("Jonas").exists, "Jonas is missing in the list")
        XCTAssertTrue(row("Jonas").label.contains("Alles gut"), "The meeting of the evening did not turn Jonas green: \(row("Jonas").label)")

        // The wrap-up shows the entry again as a marked chip; a second tap takes it away.
        openEvening()
        scrollToChip("Jonas")
        XCTAssertEqual(chipValue("Jonas"), "eingetragen", "The entry of the evening is not shown as a marked chip")
        chip("Jonas").tap()
        eventually("The chip of Jonas is still marked after the second tap") { self.chipValue("Jonas") == "nicht eingetragen" }
        closeEvening()

        openFriends()
        scrollToRowFromAnywhere("Jonas")
        XCTAssertTrue(row("Jonas").label.contains("Melde dich"), "Jonas did not come back to red: \(row("Jonas").label)")
    }

    func testUndoRestoresTheMarkedChipInTheEveningSheet() {
        openEvening()
        scrollChipIntoView("Jonas")
        chip("Jonas").tap()
        eventually("Meeting missing") { self.chipValue("Jonas") == "eingetragen" }
        chip("Jonas").tap()
        eventually("Meeting still marked") { self.chipValue("Jonas") == "nicht eingetragen" }
        XCTAssertTrue(undoButton.fastWaitForExistence(timeout: Self.timeout))
        undoButton.tap()
        eventually("Undo did not restore the meeting") { self.chipValue("Jonas") == "eingetragen" }
    }

    func testChipStaysInPlaceWhileItIsTapped() {
        openEvening()
        scrollToChip("Jonas")
        let before = chip("Jonas").frame
        chip("Jonas").tap()
        eventually("The chip of Jonas is not marked after the tap") { self.chipValue("Jonas") == "eingetragen" }
        let chips = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", AccessibilityID.FriendsEvening.chipPrefix))
        XCTAssertEqual(chips.element(boundBy: 0).identifier, AccessibilityID.FriendsEvening.chip("Jonas"),
                       "The tapped chip moved away from the first place")
        XCTAssertEqual(chip("Jonas").frame.minY, before.minY, accuracy: 2, "The tapped chip moved to another line")
    }

    func testLongPressOffersCallAndMessage() {
        openEvening()
        scrollToChip("David")
        chip("David").press(forDuration: 1.2)
        let call = app.buttons["Telefoniert"].firstMatch
        XCTAssertTrue(call.fastWaitForExistence(timeout: Self.timeout), "The context menu has no \"Telefoniert\"")
        XCTAssertTrue(app.buttons["Geschrieben"].firstMatch.exists, "The context menu has no \"Geschrieben\"")
        call.tap()
        eventually("The chip of David is not marked after \"Telefoniert\"") { self.chipValue("David") == "eingetragen" }
        closeEvening()

        // A call counts in full (the same weight as a meeting), so David leaves "Jetzt melden".
        openFriends()
        scrollTo(row("David"), maxSwipes: 16)
        XCTAssertTrue(row("David").label.contains("Alles gut"), "The call did not turn David green: \(row("David").label)")
    }

    func testOtherOpensFriendsPage() {
        openEvening()
        scrollTo(otherChip, maxSwipes: 20)
        otherChip.tap()
        XCTAssertTrue(app.navigationBars["Freunde"].fastWaitForExistence(timeout: Self.timeout), "The page \"Freunde\" did not open")
        XCTAssertFalse(app.navigationBars["Tagesabschluss"].exists, "The wrap-up stays open behind the page")
    }

    func testNoQuestionWithTheSwitchOff() {
        openFriendsSettings()
        let toggle = app.switches[AccessibilityID.Friends.settingsEvening].firstMatch
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "1", "The switch \"In der Abendroutine fragen\" starts off")
        // The element spans the row; only the switch at its trailing edge toggles.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        eventually("The switch stays on") { (toggle.value as? String) == "0" }
        openEvening()
        XCTAssertTrue(app.staticTexts["Zeit mit Gott"].fastWaitForExistence(timeout: Self.timeout), "The wrap-up did not load")
        XCTAssertFalse(app.staticTexts["Wen hast du heute gesehen?"].exists, "The question shows with the switch off")
        XCTAssertFalse(chip("Jonas").exists, "A chip shows with the switch off")
    }

    func testEmptyEveningHasNoQuestion() {
        openEvening()
        XCTAssertTrue(app.staticTexts["Zeit mit Gott"].fastWaitForExistence(timeout: Self.timeout), "The wrap-up did not load")
        XCTAssertFalse(app.staticTexts["Wen hast du heute gesehen?"].exists, "The question shows without friends")
    }

    func testSearchFindsFriendAndOpensPage() {
        openSearch(typing: "Jonas")
        let hit = app.descendants(matching: .any)[AccessibilityID.FriendsSearch.hit("Jonas Weber")].firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: 20), "The friend is not among the hits")
        XCTAssertTrue(app.staticTexts["Freunde, 1"].exists, "The section \"Freunde\" with its count is missing")
        hit.tap()
        // The page of the person opens in "Aufgaben", over the list "Freunde".
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.detailLogContact].fastWaitForExistence(timeout: Self.timeout), "The page of Jonas did not open")
        XCTAssertFalse(app.textFields["Suchen"].exists, "The search sheet is still open")
    }

    func testSearchDoesNotFindFriendsByTheirCircle() {
        openSearch(typing: "Enge Freunde")
        XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.FriendsSearch.hit("Jonas Weber")].firstMatch.waitForExistence(timeout: 3),
                       "A friend is found by the name of the circle")
    }

    func testEveningSectionAudit() throws {
        openEvening()
        scrollChipIntoView("Jonas")
        try audit("Tagesabschluss (Abend)")
    }
}

/// The question in the largest text size (AX5) and dark mode: clipped text and contrast. Nightly only (`nightly-only.txt`).
final class FriendsEveningLargeTextUITests: FriendsEveningUITestCase {
    override var extraLaunchArguments: [String] { super.extraLaunchArguments + ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] }

    func testAuditEveningSectionLargestTextAndDark() throws {
        openEvening()
        scrollChipIntoView("Jonas")
        waitUntilScreenIsStable()
        // The last row can straddle the screen edge even when the first row is fully visible.
        let last = chip("Paul")
        scrollToChip("Paul")
        waitUntilScreenIsStable()
        if last.frame.maxY > app.frame.maxY - 60 {
            dragPageSlowly(by: app.frame.maxY - 100 - last.frame.maxY)
            waitUntilScreenIsStable()
        }
        XCTAssertTrue(last.isHittable && last.frame.maxY < app.frame.maxY)
        try AuditAllowlist.audit(app, screen: "AX5/dark Tagesabschluss (Abend)", for: [.textClipped, .contrast])
    }

    func testChipsAreReachableAtTheLargestTextSize() {
        openEvening()
        scrollToChip("Jonas")
        XCTAssertGreaterThanOrEqual(chip("Jonas").frame.height, Self.minimumTapTarget, "The chip is smaller than 44 pt")
        chip("Jonas").tap()
        eventually("The chip of Jonas is not marked after the tap") { self.chipValue("Jonas") == "eingetragen" }
    }
}
