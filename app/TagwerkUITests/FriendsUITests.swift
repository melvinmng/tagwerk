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

    /// The friends tile on the plugins page.
    var entryRow: XCUIElement { app.buttons[AccessibilityID.Friends.entryRow].firstMatch }

    /// The row of a person on the page "Freunde", named by the first name.
    func row(_ name: String) -> XCUIElement { app.buttons[AccessibilityID.Friends.row(name)].firstMatch }

    /// The button "Heute gesehen" of a row that has no date yet.
    func seenTodayButton(_ name: String) -> XCUIElement { app.buttons[AccessibilityID.Friends.seenToday(name)].firstMatch }

    var circleFilter: XCUIElement { app.buttons[AccessibilityID.Friends.circleFilter].firstMatch }

    func chooseCircle(_ name: String) {
        XCTAssertTrue(circleFilter.waitForExistence(timeout: Self.timeout))
        circleFilter.tap()
        let option = app.buttons[name].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: Self.timeout))
        option.tap()
        eventually("The selected circle did not change") { self.circleFilter.value as? String == name }
    }

    /// Plugins › Freunde.
    func openFriends(file: StaticString = #filePath, line: UInt = #line) {
        tab("Plugins", file: file, line: line)
        // The tab keeps its navigation stack: after a trip to another tab the page is still open, and the entry row lies below it.
        if app.navigationBars["Freunde"].exists { return }
        // In the largest text size the head of the list pushes the row below the fold, where the list has not built it yet.
        scrollClearOfNotice(entryRow, file: file, line: line)
        entryRow.tap()
        XCTAssertTrue(app.navigationBars["Freunde"].fastWaitForExistence(timeout: Self.timeout), "The page \"Freunde\" did not open",
                      file: file, line: line)
    }

    /// The value of the entry row: the subtitle and, for VoiceOver, how many people are waiting.
    var entryValue: String { entryRow.value as? String ?? "" }

    /// A text of the screen that begins with `prefix` (a footer or a capsule line has no identifier of its own).
    func text(beginningWith prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// The button "Rückgängig" of the capsule.
    var undoButton: XCUIElement { app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")).firstMatch }

    /// Opens the page of a person from the list "Freunde".
    func openFriend(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = row(name)
        scrollTo(element)
        XCTAssertTrue(element.fastWaitForExistence(timeout: Self.timeout), "The row of \(name) is missing", file: file, line: line)
        element.tap()
        // At the largest text size the header fills the screen; the list builds the buttons below it only once they are scrolled to.
        let logContact = app.buttons[AccessibilityID.Friends.detailLogContact]
        var swipes = 0
        while !logContact.fastWaitForExistence(timeout: swipes == 0 ? Self.timeout : 1), swipes < 12 {
            dragPage(towardsTop: false)
            swipes += 1
        }
        XCTAssertTrue(logContact.exists, "The page of \(name) did not open", file: file, line: line)
    }

    /// The "+" menu of the list › one of its entries.
    func openAddMenu(_ entry: String, file: StaticString = #filePath, line: UInt = #line) {
        let menu = app.buttons[AccessibilityID.Friends.addMenu]
        XCTAssertTrue(menu.fastWaitForExistence(timeout: Self.timeout), "The \"+\" menu is missing", file: file, line: line)
        menu.tap()
        let item = app.buttons[entry]
        XCTAssertTrue(item.fastWaitForExistence(timeout: Self.timeout), "The menu has no entry \(entry)", file: file, line: line)
        item.tap()
        if entry == AccessibilityID.Friends.addFromContacts {
            let search = app.textFields["contacts.search"].firstMatch
            XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
            search.tap()
            search.typeText("somm")
            tapButton("Mia Sommer")
            XCTAssertFalse(app.buttons["Noah Berg"].exists)
            tapButton("contacts.clear")
            search.tap()
            search.typeText("berg")
            tapButton("Noah Berg")
            tapButton("Lea Hoffmann-Berg")
            tapButton("contacts.confirm")
        }
    }

    /// Einstellungen › Freunde.
    func openFriendsSettings(file: StaticString = #filePath, line: UInt = #line) {
        tab("Einstellungen")
        openSettingsRow("Freunde", fromTop: false, file: file, line: line)
        XCTAssertTrue(app.navigationBars["Freunde"].fastWaitForExistence(timeout: Self.timeout), "The settings page \"Freunde\" did not open",
                      file: file, line: line)
    }

    /// The page of a person › the sheet "Kontakt festhalten".
    func openContactSheet(file: StaticString = #filePath, line: UInt = #line) {
        let logContact = app.buttons[AccessibilityID.Friends.detailLogContact]
        scrollTo(logContact, maxSwipes: 12, file: file, line: line)
        logContact.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.contactSave].fastWaitForExistence(timeout: Self.timeout),
                      "The sheet \"Kontakt festhalten\" did not open", file: file, line: line)
    }
}

final class FriendsUITests: FriendsUITestCase {
    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    func testEntryRowNamesTheMostUrgentAndCounts() {
        tab("Plugins")
        XCTAssertTrue(entryRow.fastWaitForExistence(timeout: Self.timeout), "The row \"Freunde\" is missing")
        XCTAssertTrue(entryValue.hasPrefix("Jonas, David"), "The subtitle does not name the most urgent people: \(entryValue)")
        XCTAssertTrue(entryValue.contains("4 Personen warten"), "The row does not count the four red people: \(entryValue)")
    }

    func testListShowsSectionsAndCapsNowAtThree() {
        openFriends()
        XCTAssertTrue(app.staticTexts["Jetzt melden"].fastWaitForExistence(timeout: Self.timeout), "The section \"Jetzt melden\" is missing")
        for name in ["Jonas", "David", "Ben"] {
            XCTAssertTrue(row(name).fastWaitForExistence(timeout: Self.timeout), "\(name) is not among the first three")
        }
        XCTAssertFalse(row("Nina").exists, "The fourth red person shows before \"weitere zeigen\"")
        let more = app.buttons[AccessibilityID.Friends.showMore]
        XCTAssertTrue(more.fastWaitForExistence(timeout: Self.timeout), "The disclosure for the remaining person is missing")
        XCTAssertEqual(more.label, "1 weitere Person zeigen")
        more.tap()
        XCTAssertTrue(row("Nina").fastWaitForExistence(timeout: Self.timeout), "Nina did not show after \"weitere zeigen\"")
        XCTAssertFalse(more.exists, "\"weitere zeigen\" stays after it was used")
        for header in ["Bald", "Alles gut", "Noch offen", "Pausiert"] {
            scrollTo(app.staticTexts.matching(NSPredicate(format: "label == %@", header)).firstMatch, maxSwipes: 16)
        }
    }

    func testCircleAndNameSearchResetFromNoMatches() {
        openFriends()
        XCTAssertTrue(circleFilter.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(circleFilter.label, "Kreis")
        XCTAssertEqual(circleFilter.value as? String, "Alle")
        chooseCircle("Enge Freunde")
        XCTAssertTrue(row("Nina").waitForExistence(timeout: Self.timeout))
        waitUntilGone(row("David"))
        let field = adaptiveListSearchField
        field.tap()
        field.typeText("roth")
        waitUntilGone(row("Jonas"))
        XCTAssertTrue(row("Nina").exists)
        replaceText(of: field, with: "aksoy")
        let reset = app.buttons[AccessibilityID.Friends.resetFilters].firstMatch
        XCTAssertTrue(reset.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(row("David").exists)
        reset.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.showMore].waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(circleFilter.value as? String, "Alle")
        XCTAssertTrue(row("David").exists)
        XCTAssertFalse(row("Nina").exists)
    }

    func testNameSearchFindsCollapsedFriendAndRestoresList() {
        openFriends()
        let more = app.buttons[AccessibilityID.Friends.showMore]
        let nina = row("Nina")
        XCTAssertTrue(more.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(nina.exists)

        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        let surname = "roth"
        field.typeText(surname)
        XCTAssertTrue(nina.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Jetzt melden"].exists)
        waitUntilGone(row("Jonas"))
        waitUntilGone(more)

        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: surname.count))
        XCTAssertTrue(more.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(row("Jonas").exists)
        waitUntilGone(nina)
    }

    func testNameSearchShowsNoResultsThenOpensPausedFriend() {
        openFriends()
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("xyzzy")
        let noResults = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "xyzzy")).firstMatch
        XCTAssertTrue(noResults.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts["Noch keine Freunde"].exists)

        replaceText(of: field, with: "vogel")
        XCTAssertTrue(row("Mara").fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Pausiert"].exists)
        waitUntilGone(noResults)
        openFriend("Mara")
        XCTAssertTrue(app.navigationBars["Mara Vogel"].fastWaitForExistence(timeout: Self.timeout))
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
        tab("Plugins")
        XCTAssertTrue(entryRow.fastWaitForExistence(timeout: Self.timeout), "The row \"Freunde\" is missing")
        XCTAssertEqual(entryValue, "Freunde hinzufügen")
        entryRow.tap()
        XCTAssertTrue(app.staticTexts["Noch keine Freunde"].fastWaitForExistence(timeout: Self.timeout), "The empty state is missing")
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.emptyAddFromContacts].exists, "The empty state has no way to add people")
    }

    func testSeenTodayMovesFriendToFineAndUndoBringsItBack() {
        openFriends()
        let jonas = row("Jonas")
        XCTAssertTrue(jonas.fastWaitForExistence(timeout: Self.timeout), "Jonas is missing")
        XCTAssertTrue(jonas.label.contains("Melde dich"), "Jonas does not start red: \(jonas.label)")
        jonas.swipeRight()
        let seenToday = app.buttons["Heute gesehen"].firstMatch
        XCTAssertTrue(seenToday.fastWaitForExistence(timeout: Self.timeout), "The swipe offers no \"Heute gesehen\"")
        seenToday.tap()
        XCTAssertTrue(undoButton.fastWaitForExistence(timeout: Self.timeout), "The capsule with \"Rückgängig\" is missing")
        // The row leaves the top of the list; its new place is further down.
        eventually("Jonas stays in \"Jetzt melden\"") { !self.row("Jonas").exists || !self.row("Jonas").label.contains("Melde dich") }
        scrollTo(row("Jonas"))
        XCTAssertTrue(row("Jonas").label.contains("Alles gut"), "Jonas did not move to \"Alles gut\": \(row("Jonas").label)")
        undoButton.tap()
        for _ in 0..<8 where !(row("Jonas").exists && row("Jonas").isHittable && row("Jonas").label.contains("Melde dich")) {
            dragPage(towardsTop: true)
        }
        XCTAssertTrue(row("Jonas").label.contains("Melde dich"), "Jonas did not come back to \"Jetzt melden\": \(row("Jonas").label)")
    }

    func testSeenTodayTwiceSaysAlreadyLogged() {
        openFriends()
        openFriend("Jonas")
        let seenToday = app.buttons[AccessibilityID.Friends.detailSeenToday]
        seenToday.tap()
        XCTAssertTrue(undoButton.fastWaitForExistence(timeout: Self.timeout), "The first tap shows no capsule with \"Rückgängig\"")
        seenToday.tap()
        XCTAssertTrue(text(beginningWith: "Schon eingetragen").fastWaitForExistence(timeout: Self.timeout),
                      "The second tap does not say that the meeting is logged already")
        XCTAssertFalse(undoButton.exists, "The capsule of the second tap offers \"Rückgängig\" for an entry it did not write")
    }

    func testContactSheetMessageTurnsRedIntoSoon() {
        openFriends()
        XCTAssertTrue(row("David").label.contains("Melde dich"), "David does not start red: \(row("David").label)")
        openFriend("David")
        openContactSheet()
        app.segmentedControls[AccessibilityID.Friends.contactKind].buttons["Geschrieben"].tap()
        XCTAssertTrue(text(beginningWith: "Wieder dran ab").fastWaitForExistence(timeout: Self.timeout), "The footer names no due day")
        XCTAssertTrue(text(beginningWith: "Eine Nachricht hält ein Viertel").exists, "The footer does not explain what a message is worth")
        app.buttons[AccessibilityID.Friends.contactSave].tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.detailLogContact].fastWaitForExistence(timeout: Self.timeout),
                      "The sheet did not close after \"Sichern\"")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Freunde"].fastWaitForExistence(timeout: Self.timeout))
        // Saving moves David into a later section that the list may not have built yet.
        let david = row("David")
        scrollClearOfNotice(david)
        eventually("David did not move to \"Bald\"") { david.exists && david.label.contains("Bald melden") }
    }

    func testContactSheetAudit() throws {
        openFriends()
        openFriend("Jonas")
        openContactSheet()
        try audit("Kontakt festhalten")
    }

    func testFriendsListAudit() throws {
        openFriends()
        XCTAssertTrue(row("Jonas").fastWaitForExistence(timeout: Self.timeout))
        try audit("Freunde")
    }
}
