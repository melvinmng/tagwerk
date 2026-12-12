import XCTest

/// Shared steps of the friends UI tests (#427). The tests are split over several classes (`FriendsUITests`: list and capturing;
/// `FriendsManageUITests`: person page, taking people over, settings; `FriendsLargeTextUITests`: the audits at the largest text size)
/// so the shards of the UI test job can balance them (`ui-test-durations.txt`). Every audit is one test with a fresh start and the fixed
/// clock: a combined run would hit the time limit of the audit.
///
/// The demo data holds ten invented friends (`-TagwerkUITestFriends`, see `DemoData.seedFriends`); with the standard circles four of
/// them are red (Jonas, David, Ben and Nina), two yellow (Opa Karl, Lea), two green (Paul, Tim), one is open (Sophie) and one paused
/// (Mara). The tests check identifiers and the beginning of texts, never a date.
@MainActor
class FriendsUITestCase: UITestCase {
    /// The audits run with the fixed clock, like the other audit classes (the weekday and the time of day change the screens).
    var auditLaunchArguments: [String] { name.contains("Audit") ? AuditAllowlist.fixedClockArguments : [] }

    /// The friends of the demo data. A test of the empty state ("Empty" in its name) starts without them.
    var friendsArguments: [String] { name.contains("Empty") ? [] : ["-TagwerkUITestFriends"] }

    override var extraLaunchArguments: [String] { friendsArguments + auditLaunchArguments }

    /// The row "Freunde" at the head of "Aufgaben".
    var entryRow: XCUIElement { app.buttons[AccessibilityID.Friends.entryRow].firstMatch }

    /// The row of a person on the page "Freunde", named by the first name.
    func row(_ name: String) -> XCUIElement { app.buttons[AccessibilityID.Friends.row(name)].firstMatch }

    /// The button "Heute gesehen" of a row that has no date yet.
    func seenTodayButton(_ name: String) -> XCUIElement { app.buttons[AccessibilityID.Friends.seenToday(name)].firstMatch }

    /// Aufgaben › Freunde.
    func openFriends(file: StaticString = #filePath, line: UInt = #line) {
        tab("Aufgaben", file: file, line: line)
        XCTAssertTrue(entryRow.waitForExistence(timeout: Self.timeout), "The row \"Freunde\" is missing", file: file, line: line)
        entryRow.tap()
        XCTAssertTrue(app.navigationBars["Freunde"].waitForExistence(timeout: Self.timeout), "The page \"Freunde\" did not open",
                      file: file, line: line)
    }

    /// The value of the entry row: the subtitle and, for VoiceOver, how many people are waiting.
    var entryValue: String { entryRow.value as? String ?? "" }
}

final class FriendsUITests: FriendsUITestCase {
    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    func testEntryRowNamesTheMostUrgentAndCounts() {
        tab("Aufgaben")
        XCTAssertTrue(entryRow.waitForExistence(timeout: Self.timeout), "The row \"Freunde\" is missing")
        XCTAssertTrue(entryValue.hasPrefix("Jonas, David"), "The subtitle does not name the most urgent people: \(entryValue)")
        XCTAssertTrue(entryValue.contains("4 Personen warten"), "The row does not count the four red people: \(entryValue)")
    }

    func testListShowsSectionsAndCapsNowAtThree() {
        openFriends()
        XCTAssertTrue(app.staticTexts["Jetzt melden"].waitForExistence(timeout: Self.timeout), "The section \"Jetzt melden\" is missing")
        for name in ["Jonas", "David", "Ben"] {
            XCTAssertTrue(row(name).waitForExistence(timeout: Self.timeout), "\(name) is not among the first three")
        }
        XCTAssertFalse(row("Nina").exists, "The fourth red person shows before \"weitere zeigen\"")
        let more = app.buttons[AccessibilityID.Friends.showMore]
        XCTAssertTrue(more.waitForExistence(timeout: Self.timeout), "\"1 weitere zeigen\" is missing")
        XCTAssertTrue(more.label.hasPrefix("1 weitere"), "The button does not count the hidden person: \(more.label)")
        more.tap()
        XCTAssertTrue(row("Nina").waitForExistence(timeout: Self.timeout), "Nina did not show after \"weitere zeigen\"")
        XCTAssertFalse(more.exists, "\"weitere zeigen\" stays after it was used")
        for header in ["Bald", "Alles gut", "Noch offen", "Pausiert"] {
            scrollTo(app.staticTexts[header])
        }
    }

    func testLampHasTextNotOnlyColour() {
        openFriends()
        // In the order of the list, so every scroll goes down. The label of a row is what VoiceOver reads: it names the level.
        for (name, level) in [("Jonas", "Melde dich"), ("Opa Karl", "Bald melden"), ("Tim", "Alles gut"), ("Sophie", "Noch offen"),
                              ("Mara", "Pausiert")] {
            let element = row(name)
            scrollTo(element)
            XCTAssertTrue(element.label.contains(level), "The row of \(name) does not say \"\(level)\": \(element.label)")
        }
    }

    func testCallCountsInFull() {
        openFriends()
        // Opa Karl was called five days ago; a call counts like a meeting, so his week-long rhythm ends in two days: yellow, not red.
        let karl = row("Opa Karl")
        scrollTo(karl)
        XCTAssertTrue(karl.label.contains("Bald melden"), "A call five days ago does not hold the rhythm of a week: \(karl.label)")
        XCTAssertTrue(karl.label.contains("noch 2 Tage"), "The row does not count the days left: \(karl.label)")
        XCTAssertTrue((karl.value as? String ?? "").hasPrefix("Telefoniert am"), "The row does not name the call: \(karl.value ?? "")")
    }

    func testEmptyStateWithoutFriends() {
        tab("Aufgaben")
        XCTAssertTrue(entryRow.waitForExistence(timeout: Self.timeout), "The row \"Freunde\" is missing")
        XCTAssertEqual(entryValue, "Freunde hinzufügen")
        entryRow.tap()
        XCTAssertTrue(app.staticTexts["Noch keine Freunde"].waitForExistence(timeout: Self.timeout), "The empty state is missing")
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.emptyAddFromContacts].exists, "The empty state has no way to add people")
    }

    func testFriendsListAudit() throws {
        openFriends()
        XCTAssertTrue(row("Jonas").waitForExistence(timeout: Self.timeout))
        try audit("Freunde")
    }
}
