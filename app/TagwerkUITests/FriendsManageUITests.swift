import XCTest

/// The page of a person, taking people over, and deleting (#427, S2). Shared steps and the demo data: `FriendsUITestCase`.
final class FriendsManageUITests: FriendsUITestCase {
    override var friendsArguments: [String] {
        super.friendsArguments + (name.contains("testHistorySearch") ? ["-TagwerkUITestFriendsHistorySearch"] : [])
    }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    private var historyRows: XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: AccessibilityID.Friends.historyRow)
    }

    private var statusText: XCUIElement { app.staticTexts[AccessibilityID.Friends.detailStatus] }

    private var historySearch: XCUIElement {
        app.descendants(matching: .any)[AccessibilityID.Friends.historySearch].firstMatch
    }

    private var historySearchClear: XCUIElement { app.buttons[AccessibilityID.Friends.historyClearSearch] }

    private func searchHistory(for query: String) {
        dragUntilClearOfBars(historySearch, towardsTopWhileAbsent: true, what: "Contact history search")
        historySearch.tap()
        historySearch.typeText(query + "\n")
    }

    func testContactPickerListsTheDemoContacts() throws {
        openFriends()
        let add = app.buttons[AccessibilityID.Friends.addMenu]
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout))
        add.tap()
        tapButton(AccessibilityID.Friends.addFromContacts)
        XCTAssertTrue(app.navigationBars["Kontakte"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Mia Sommer"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Noah Berg"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Lea Hoffmann-Berg"].firstMatch.exists)
        try AuditAllowlist.audit(app, screen: "Freunde › Kontakte", for: [.textClipped])
    }

    func testContactPickerReviewsAndClearsSelectionsAcrossSearches() {
        openFriends()
        tapButton(AccessibilityID.Friends.addMenu)
        tapButton(AccessibilityID.Friends.addFromContacts)

        let search = app.textFields["contacts.search"].firstMatch
        let count = app.staticTexts["contacts.selectionCount"].firstMatch
        let selectedOnly = app.switches["contacts.selectedOnly"].firstMatch
        let done = app.buttons["contacts.confirm"].firstMatch
        let mia = app.buttons["Mia Sommer"].firstMatch
        let noah = app.buttons["Noah Berg"].firstMatch
        let lea = app.buttons["Lea Hoffmann-Berg"].firstMatch

        XCTAssertTrue(mia.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(count.label, "0 ausgewählt")
        XCTAssertFalse(done.isEnabled)

        search.tap()
        search.typeText("somm")
        tapButton("Mia Sommer")
        XCTAssertEqual(count.label, "1 ausgewählt")
        tapButton("contacts.clear")
        search.tap()
        search.typeText("berg")
        tapButton("Noah Berg")
        XCTAssertFalse(mia.exists)
        XCTAssertEqual(count.label, "2 ausgewählt")
        XCTAssertTrue(done.isEnabled)

        tapSettingsSwitch(selectedOnly)
        XCTAssertTrue(mia.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(noah.isSelected)
        XCTAssertTrue(mia.isSelected)
        XCTAssertFalse(lea.exists)

        tapSettingsSwitch(selectedOnly)
        XCTAssertTrue(lea.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(mia.exists)
        XCTAssertEqual(search.value as? String, "berg")
        XCTAssertEqual(count.label, "2 ausgewählt")

        tapSettingsSwitch(selectedOnly)
        tapButton("Noah Berg")
        XCTAssertTrue(noah.fastWaitForNonExistence(timeout: Self.timeout))
        XCTAssertEqual(count.label, "1 ausgewählt")
        XCTAssertTrue(done.isEnabled)
        tapButton("Mia Sommer")
        XCTAssertTrue(app.staticTexts["Keine Kontakte ausgewählt"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(count.label, "0 ausgewählt")
        XCTAssertFalse(done.isEnabled)
    }

    func testAddPersonWithoutContact() {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addWithoutContact)
        let givenName = app.textFields[AccessibilityID.Friends.addGivenName]
        XCTAssertTrue(givenName.fastWaitForExistence(timeout: Self.timeout), "The sheet \"Neue Person\" did not open")
        XCTAssertFalse(app.buttons[AccessibilityID.Friends.addSave].isEnabled, "\"Anlegen\" is on without a name")
        givenName.tap()
        givenName.typeText("Anna")
        app.buttons[AccessibilityID.Friends.addSave].tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.addSave].fastWaitForNonExistence(timeout: Self.timeout), "The sheet stayed open")
        let anna = row("Anna")
        scrollTo(anna)
        XCTAssertTrue(anna.label.contains("Noch offen"), "A person without an entry is not \"Noch offen\": \(anna.label)")
    }

    func testMatchingNameShowsExistingCircleAndAllowsCreation() {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addWithoutContact)
        let given = app.textFields[AccessibilityID.Friends.addGivenName]
        XCTAssertTrue(given.fastWaitForExistence(timeout: Self.timeout))
        given.tap()
        given.typeText("Jonas")
        let warning = app.staticTexts[AccessibilityID.Friends.addNameWarning]
        XCTAssertFalse(warning.exists)
        let family = app.textFields[AccessibilityID.Friends.addFamilyName]
        family.tap()
        family.typeText("Weber")
        XCTAssertTrue(warning.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(warning.label.contains("Enge Freunde"))
        family.typeText("s")
        XCTAssertTrue(warning.fastWaitForNonExistence(timeout: Self.timeout))
        family.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(warning.fastWaitForExistence(timeout: Self.timeout))
        let save = app.buttons[AccessibilityID.Friends.addSave]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(save.fastWaitForNonExistence(timeout: Self.timeout))
    }

    func testImportAddsTwoAndUpdatesOne() {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addFromContacts)
        let confirm = app.buttons[AccessibilityID.Friends.importConfirm]
        XCTAssertTrue(confirm.fastWaitForExistence(timeout: Self.timeout), "The import sheet did not open")
        confirm.tap()
        XCTAssertTrue(text(beginningWith: "2 übernommen, 1 aktualisiert").fastWaitForExistence(timeout: Self.timeout),
                      "The notice does not say what the import did")
        // Lea was in the list under another name: the name changes, the history stays.
        let lea = row("Lea")
        scrollTo(lea)
        XCTAssertTrue(lea.label.hasPrefix("Lea Hoffmann-Berg"), "Lea did not take the new name: \(lea.label)")
        XCTAssertTrue((lea.value as? String ?? "").contains("Zuletzt gesehen"), "Lea lost her history: \(lea.value ?? "")")
        for name in ["Mia", "Noah"] {
            let element = row(name)
            scrollTo(element)
            XCTAssertTrue(element.label.contains("Noch offen"), "\(name) is not \"Noch offen\": \(element.label)")
        }
    }

    func testDetailShowsHistoryAndDeletesAnEntry() throws {
        openFriends()
        openFriend("Jonas")
        let before = statusText.label
        XCTAssertTrue(before.contains("vor 3 Wochen"), "The status does not name the last meeting: \(before)")
        // The reminder actions and note precede the history. Let the list load the entire short history.
        scrollTo(historyRows.element(boundBy: 2))
        waitUntilScreenIsStable()
        XCTAssertEqual(historyRows.count, 3, "The history of Jonas does not show his three entries")
        XCTAssertFalse(app.buttons[AccessibilityID.Friends.detailShowAll].exists, "\"Alle n Einträge\" shows for three entries")
        dragUntilClearOfBars(historyRows.firstMatch, towardsTopWhileAbsent: true, what: "The most recent meeting")
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "Freunde › Verlauf")
        fullSwipeLeft(historyRows.firstMatch)
        eventually("The full swipe did not delete just the newest meeting") { self.historyRows.count == 2 && self.undoButton.exists }
        dragUntilClearOfBars(statusText, towardsTopWhileAbsent: true, what: "Contact status")
        XCTAssertTrue(statusText.label.contains("vor 6 Wochen"), "The status does not name the meeting before: \(statusText.label)")
        undoButton.tap()
        eventually("Undo did not restore the previous status") { self.statusText.label == before }
        scrollTo(historyRows.element(boundBy: 2))
        waitUntilScreenIsStable()
        XCTAssertEqual(historyRows.count, 3, "Undo did not restore the meeting")
    }

    func testContactNoteSurvivesSwipeAndCancelAndDiscardKeepsSavedText() {
        openFriends()
        openFriend("Jonas")
        openContactSheet()
        let save = app.buttons[AccessibilityID.Friends.contactSave]
        let note = app.descendants(matching: .any)[AccessibilityID.Friends.contactNote].firstMatch
        typeIn(AccessibilityID.Friends.contactNote, text: "Umzug besprochen")
        app.navigationBars.containing(.button, identifier: AccessibilityID.Friends.contactSave).firstMatch.swipeDown()
        XCTAssertTrue(save.exists)
        tapButton(AccessibilityID.Friends.contactCancel)
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(note.value as? String, "Umzug besprochen")
        save.tap()
        waitUntilGone(save)

        let entry = historyRows.firstMatch
        scrollClearOfNotice(entry)
        dragUntilClearOfBars(entry, towardsTopWhileAbsent: true, what: "The saved contact")
        XCTAssertTrue(entry.label.contains("Umzug besprochen"))
        entry.tap()
        XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout))
        tapButton(AccessibilityID.Friends.contactCancel)
        waitUntilGone(save)

        entry.tap()
        XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout))
        replaceText(of: note, with: "Termin geplant")
        tapButton(AccessibilityID.Friends.contactCancel)
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(note.value as? String, "Termin geplant")
        tapButton(AccessibilityID.Friends.contactCancel)
        tapButton("Verwerfen")
        waitUntilGone(save)
        XCTAssertTrue(entry.label.contains("Umzug besprochen"))
    }

    func testDetailEditsAnExistingContactAndCanCancel() {
        openFriends()
        openFriend("Jonas")
        let entry = historyRows.firstMatch
        scrollTo(entry)
        dragUntilClearOfBars(entry, towardsTopWhileAbsent: true, what: "The most recent meeting")
        let originalLabel = entry.label
        let save = app.buttons[AccessibilityID.Friends.contactSave]
        let kind = app.segmentedControls[AccessibilityID.Friends.contactKind]
        entry.tap()
        XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout), "The contact editor did not open")
        XCTAssertTrue(kind.buttons["Getroffen"].isSelected)
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.Friends.contactDate].firstMatch.exists)
        XCTAssertTrue(save.isEnabled, "The entry was treated as a duplicate of itself")
        kind.buttons["Telefoniert"].tap()
        tapButton(AccessibilityID.Friends.contactCancel)
        waitUntilGone(save)
        XCTAssertEqual(entry.label, originalLabel)

        entry.tap()
        XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout))
        kind.buttons["Telefoniert"].tap()
        tapButton(AccessibilityID.Friends.contactWhen)
        tapButton("Heute")
        typeIn(AccessibilityID.Friends.contactNote, text: "Umzug besprochen")
        save.tap()
        waitUntilGone(save)
        dragUntilClearOfBars(entry, towardsTopWhileAbsent: true, what: "The edited call")
        XCTAssertTrue(entry.label.contains("Telefoniert") && entry.label.contains("Umzug besprochen"))
        scrollTo(historyRows.element(boundBy: 2))
        XCTAssertEqual(historyRows.count, 3, "Editing changed the number of entries")
        dragUntilClearOfBars(statusText, towardsTopWhileAbsent: true, what: "Contact status")
        XCTAssertTrue(statusText.label.contains("Heute telefoniert"))
    }

    func testHistorySearchFindsHiddenNoteAndOpensItsEditor() {
        openFriends()
        openFriend("Jonas")
        let showAll = app.buttons[AccessibilityID.Friends.detailShowAll]
        let olderEntry = historyRows.matching(NSPredicate(format: "label CONTAINS %@", "Übergabe am Bahnhof")).firstMatch
        scrollTo(showAll)
        XCTAssertFalse(olderEntry.exists)

        searchHistory(for: "UBERGABE")
        XCTAssertTrue(olderEntry.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(historyRows.count, 1, "The search also included another person's contact")
        XCTAssertFalse(showAll.exists)

        dragUntilClearOfBars(olderEntry, towardsTopWhileAbsent: false, what: "The older search result")
        olderEntry.tap()
        let save = app.buttons[AccessibilityID.Friends.contactSave]
        XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout))
        let kind = app.segmentedControls[AccessibilityID.Friends.contactKind]
        XCTAssertTrue(kind.buttons["Telefoniert"].isSelected)
        let note = app.descendants(matching: .any)[AccessibilityID.Friends.contactNote].firstMatch
        scrollTo(note)
        XCTAssertEqual(note.value as? String, "Übergabe am Bahnhof")
        tapButton(AccessibilityID.Friends.contactCancel)
        waitUntilGone(save)

        dragUntilClearOfBars(historySearchClear, towardsTopWhileAbsent: true, what: "Clear history search")
        historySearchClear.tap()
        scrollTo(showAll)
        XCTAssertFalse(olderEntry.exists, "Clearing the search expanded the collapsed history")
    }

    func testHistorySearchMatchesContactKindAndRestoresExpandedHistory() {
        openFriends()
        openFriend("Jonas")
        let showAll = app.buttons[AccessibilityID.Friends.detailShowAll]
        scrollTo(showAll)
        showAll.tap()
        let olderEntry = historyRows.matching(NSPredicate(format: "label CONTAINS %@", "Übergabe am Bahnhof")).firstMatch
        scrollTo(olderEntry)

        searchHistory(for: "Zugfahrt")
        let empty = app.staticTexts["Keine Kontakteinträge gefunden"]
        XCTAssertTrue(empty.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(historyRows.count, 0)
        dragUntilClearOfBars(historySearchClear, towardsTopWhileAbsent: true, what: "Clear history search")
        historySearchClear.tap()

        searchHistory(for: "telefon")
        XCTAssertTrue(olderEntry.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(historyRows.count, 1)
        dragUntilClearOfBars(historySearchClear, towardsTopWhileAbsent: true, what: "Clear history search")
        historySearchClear.tap()
        scrollTo(olderEntry)
        XCTAssertFalse(showAll.exists, "Clearing the search collapsed the expanded history")
    }

    func testCustomRhythmChangesTheLamp() {
        openFriends()
        let lea = row("Lea")
        scrollTo(lea)
        XCTAssertTrue(lea.label.contains("Bald melden"), "Lea does not start yellow: \(lea.label)")
        lea.tap()
        let edit = app.buttons["friends.editRhythm"]
        XCTAssertTrue(edit.fastWaitForExistence(timeout: Self.timeout))
        edit.tap()
        let toggle = app.switches[AccessibilityID.Friends.detailCustomToggle]
        scrollTo(toggle)
        // The element spans the row; only the switch at its trailing edge toggles.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1", "The switch \"Eigener Rhythmus\" did not turn on")
        let stepper = app.descendants(matching: .any)[AccessibilityID.Friends.detailCustomStepper].firstMatch
        dragUntilClearOfBars(stepper, towardsTopWhileAbsent: false, what: "Custom contact interval")
        waitUntilScreenIsStable()
        replaceStepperValue(stepper, text: "14")
        eventually("The interval did not change to two weeks") { (stepper.value as? String)?.contains("2 Wochen") == true }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Freunde"].fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        // The red row moved up from "Bald" while the list retained its scroll offset.
        dragUntilClearOfBars(row("Lea"), towardsTopWhileAbsent: true, what: "Lea in the due section")
        XCTAssertTrue(row("Lea").label.contains("Melde dich"), "Lea is not red with a rhythm of two weeks: \(row("Lea").label)")
    }

    func testDeleteFriendAsksAndRemoves() {
        openFriends()
        let mara = row("Mara")
        scrollTo(mara)
        mara.tap()
        let delete = app.buttons[AccessibilityID.Friends.detailDelete]
        scrollTo(delete)
        delete.tap()
        let confirm = app.buttons["Löschen"].firstMatch
        XCTAssertTrue(confirm.fastWaitForExistence(timeout: Self.timeout), "Deleting does not ask first")
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Freunde"].fastWaitForExistence(timeout: Self.timeout), "The list did not come back after deleting")
        // Mara was the only paused person: the end of the list holds neither her nor the section.
        for _ in 0..<4 { dragPage(towardsTop: false) }
        XCTAssertFalse(row("Mara").exists, "Mara is still in the list")
        XCTAssertFalse(app.staticTexts["Pausiert"].exists, "The section \"Pausiert\" stays without a person")
    }

    func testDetailAudit() throws {
        openFriends()
        openFriend("Jonas")
        try audit("Person")
    }

    func testImportSheetAudit() throws {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addFromContacts)
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.importConfirm].fastWaitForExistence(timeout: Self.timeout))
        let circle = app.buttons[AccessibilityID.Friends.importCircle].firstMatch
        XCTAssertEqual(circle.label, "Kreis für alle")
        XCTAssertEqual(circle.value as? String, "Freunde · alle 4 Wochen")
        XCTAssertEqual(app.buttons.matching(identifier: AccessibilityID.Friends.importCircle).count, 1)
        XCTAssertGreaterThanOrEqual(circle.frame.height, Self.minimumTapTarget)
        XCTAssertGreaterThan(circle.frame.width, min(280, app.frame.width * 0.7))
        XCTAssertTrue(isClearOfBars(circle))
        try Self.exportLayout(app, screen: "Personen übernehmen › Standardkreis")
        circle.tap()
        let close = app.buttons["Enge Freunde · alle 2 Wochen"].firstMatch
        guard close.fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("The circle menu did not offer the configured two-week rhythm")
        }
        close.tap()
        eventually("The import must show the rhythm of the new circle before saving") {
            circle.value as? String == "Enge Freunde · alle 2 Wochen"
        }
        // The longer selection is the one that is most likely to truncate.
        try audit("Personen übernehmen")
        XCTAssertEqual(circle.value as? String, "Enge Freunde · alle 2 Wochen")
        // Test the leading title and trailing value as well as the centre of the menu.
        for (x, choice) in [(0.15, "Freunde · alle 4 Wochen"), (0.8, "Enge Freunde · alle 2 Wochen")] {
            circle.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
            let option = app.buttons[choice].firstMatch
            guard option.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("The menu did not open at \(x)") }
            option.tap()
            eventually("The import did not show \(choice)") { circle.value as? String == choice }
        }
        app.buttons[AccessibilityID.Friends.importCancel].firstMatch.tap()
        XCTAssertTrue(circle.fastWaitForNonExistence(timeout: Self.timeout))
    }

    func testAddSheetAudit() throws {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addWithoutContact)
        XCTAssertTrue(app.textFields[AccessibilityID.Friends.addGivenName].fastWaitForExistence(timeout: Self.timeout))
        try audit("Neue Person")
    }

    // MARK: Later, pause, birthday and task (S3)

    // Crossing midnight changes the overdue fractions and swaps the third and fourth rows.
    override var extraLaunchArguments: [String] {
        let arguments = super.extraLaunchArguments
        return name.contains("testLaterMovesFriendOutOfNow") ? arguments + Self.morningClockArguments : arguments
    }

    func testLaterMovesFriendOutOfNow() {
        openFriends()
        XCTAssertFalse(row("Nina").exists, "Nina shows before anybody moved out of \"Jetzt melden\"")
        let jonas = row("Jonas")
        XCTAssertTrue(jonas.fastWaitForExistence(timeout: Self.timeout), "Jonas is missing")
        jonas.swipeLeft()
        let later = app.buttons["Später"].firstMatch
        XCTAssertTrue(later.fastWaitForExistence(timeout: Self.timeout), "The swipe offers no \"Später\"")
        later.tap()
        // Jonas leaves the top of the list and says until when; Nina, the fourth red person, moves into the three places.
        eventually("Nina did not move up into \"Jetzt melden\"") { self.row("Nina").exists }
        XCTAssertFalse(app.buttons[AccessibilityID.Friends.showMore].exists, "\"weitere zeigen\" stays with three red people left")
        scrollTo(row("Jonas"))
        XCTAssertTrue(row("Jonas").label.contains("Alles gut"), "Jonas is not green after \"Später\": \(row("Jonas").label)")
        XCTAssertTrue((row("Jonas").value as? String ?? "").contains("Später bis"), "The row does not say until when")
    }

    func testCancelPostponementUpdatesTheOpenDetail() {
        openFriends()
        openFriend("Jonas")
        dragUntilClearOfBars(statusText, towardsTopWhileAbsent: true, what: "Contact status")
        let originalStatus = statusText.label
        let later = app.buttons[AccessibilityID.Friends.detailLater]
        let cancel = app.buttons[AccessibilityID.Friends.detailCancelPostponement]
        dragUntilClearOfBars(later, towardsTopWhileAbsent: false, what: "Postpone button")
        XCTAssertFalse(cancel.exists)
        later.tap()

        dragUntilClearOfBars(cancel, towardsTopWhileAbsent: false, what: "Cancel postponement button")
        XCTAssertFalse(later.exists)
        dragUntilClearOfBars(statusText, towardsTopWhileAbsent: true, what: "Postponed contact status")
        XCTAssertTrue(statusText.label.contains("Später bis"))
        dragUntilClearOfBars(cancel, towardsTopWhileAbsent: false, what: "Cancel postponement button")
        cancel.tap()

        dragUntilClearOfBars(later, towardsTopWhileAbsent: false, what: "Restored postpone button")
        XCTAssertFalse(cancel.exists)
        dragUntilClearOfBars(statusText, towardsTopWhileAbsent: true, what: "Restored contact status")
        XCTAssertEqual(statusText.label, originalStatus)
    }

    func testPauseAndResume() {
        openFriends()
        let jonas = row("Jonas")
        XCTAssertTrue(jonas.fastWaitForExistence(timeout: Self.timeout), "Jonas is missing")
        dragUntilClearOfBars(jonas, towardsTopWhileAbsent: false, what: "Active contact")
        jonas.swipeLeft()
        let pause = app.buttons["Pausieren"].firstMatch
        XCTAssertTrue(pause.fastWaitForExistence(timeout: Self.timeout), "The swipe offers no \"Pausieren\"")
        pause.tap()
        // Pausing moves the row to another section. A partially visible row can
        // send a horizontal swipe to the tab bar instead of the contact.
        waitUntilScreenIsStable()
        dragUntilClearOfBars(jonas, towardsTopWhileAbsent: false, what: "Paused contact")
        eventually("Jonas is not paused") { self.row("Jonas").label.contains("Pausiert") }
        jonas.swipeLeft()
        let resume = app.buttons["Fortsetzen"].firstMatch
        XCTAssertTrue(resume.fastWaitForExistence(timeout: Self.timeout), "The swipe offers no \"Fortsetzen\"")
        resume.tap()
        for _ in 0..<8 where !(row("Jonas").exists && row("Jonas").isHittable && row("Jonas").label.contains("Melde dich")) {
            dragPage(towardsTop: true)
        }
        XCTAssertTrue(row("Jonas").label.contains("Melde dich"), "Jonas is not red after \"Fortsetzen\": \(row("Jonas").label)")
    }

    func testSeenTodayEndsLater() {
        openFriends()
        openFriend("Jonas")
        let later = app.buttons[AccessibilityID.Friends.detailLater]
        scrollTo(later)
        later.tap()
        eventually("The status does not say \"Später bis\"") { self.statusText.label.contains("Später bis") }
        let seenToday = app.buttons[AccessibilityID.Friends.detailSeenToday]
        scrollTo(seenToday)
        seenToday.tap()
        eventually("\"Heute gesehen\" did not end \"Später\"") { !self.statusText.label.contains("Später bis") }
        XCTAssertFalse(app.buttons[AccessibilityID.Friends.detailLater].exists, "\"Später\" is offered for a person who is not due")
    }

    func testBirthdayMarkLeadsTheSection() {
        openFriends()
        let paul = row("Paul")
        scrollTo(paul)
        XCTAssertTrue((paul.value as? String ?? "").hasPrefix("Geburtstag"), "The row of Paul does not lead with the birthday: \(paul.value ?? "")")
        // Paul and Tim are both green; the birthday puts Paul first although Tim is due earlier.
        let tim = row("Tim")
        XCTAssertTrue(tim.exists, "Tim is not next to Paul")
        XCTAssertLessThan(paul.frame.minY, tim.frame.minY, "The birthday does not lead the section")
    }

    func testSetBirthdayByHand() {
        openFriends()
        openFriend("Lea")
        let toggle = app.switches[AccessibilityID.Friends.detailBirthdayToggle]
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "0", "Lea starts with a birthday")
        // The element spans the row; only the switch at its trailing edge toggles.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1", "The switch \"Geburtstag eintragen\" did not turn on")
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.detailBirthdayMonth].fastWaitForExistence(timeout: Self.timeout),
                      "The month of the birthday cannot be chosen")
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.detailBirthdayDay].exists, "The day of the birthday cannot be chosen")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let lea = row("Lea")
        scrollTo(lea)
        // The new birthday is today: the row leads with it.
        XCTAssertTrue((lea.value as? String ?? "").hasPrefix("Geburtstag heute"), "The row does not lead with the birthday: \(lea.value ?? "")")
    }

    func testDetailTakesTheFriendOverAsATaskOnce() {
        openFriends()
        openFriend("David")
        let adopt = app.buttons[AccessibilityID.Friends.detailAdopt]
        scrollTo(adopt)
        adopt.tap()
        let open = app.descendants(matching: .any)[AccessibilityID.Friends.detailTaskOpen].firstMatch
        XCTAssertTrue(open.fastWaitForExistence(timeout: Self.timeout), "The page does not say that the task exists")
        XCTAssertFalse(adopt.exists, "The page offers a second task for the same person")
    }

    // MARK: Settings

    func testCircleRhythmChangesTheLamp() {
        openFriends()
        // David (circle "Freunde") was met 41 days ago: with four weeks he is red.
        XCTAssertTrue(row("David").label.contains("Melde dich"), "David does not start red: \(row("David").label)")
        openFriendsSettings()
        let friends = app.buttons[AccessibilityID.Friends.settingsCircle("friends")].firstMatch
        XCTAssertTrue(friends.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        XCTAssertTrue(isClearOfBars(friends))
        friends.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.5)).tap()
        let sixWeeks = app.buttons["alle 6 Wochen"].firstMatch
        XCTAssertTrue(sixWeeks.fastWaitForExistence(timeout: Self.timeout), "The circle offers no \"alle 6 Wochen\"")
        sixWeeks.tap()
        // The page "Freunde" stays on the stack of "Aufgaben" while the settings are open.
        tab("Plugins")
        XCTAssertTrue(app.navigationBars["Freunde"].fastWaitForExistence(timeout: Self.timeout), "The list \"Freunde\" is not open")
        XCTAssertTrue(row("David").fastWaitForExistence(timeout: Self.timeout), "David is missing")
        eventually("David is not yellow with a rhythm of six weeks") { self.row("David").label.contains("Bald melden") }
    }

    func testDeleteAllFriends() throws {
        openFriendsSettings()
        let deleteAll = app.buttons[AccessibilityID.Friends.settingsDeleteAll]
        scrollTo(deleteAll)
        deleteAll.tap()
        let confirm = app.buttons["Alle löschen"].firstMatch
        XCTAssertTrue(confirm.fastWaitForExistence(timeout: Self.timeout), "Deleting everybody does not ask first")
        confirm.tap()
        eventually("The button stays on after everybody is gone") { !deleteAll.isEnabled }
        XCTAssertTrue(undoButton.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(undoButton.isHittable)
        try Self.exportLayout(app, screen: "Einstellungen › Freunde › Alle gelöscht")
        tab("Plugins")
        XCTAssertTrue(entryRow.fastWaitForExistence(timeout: Self.timeout), "The row \"Freunde\" is missing")
        eventually("The row \"Freunde\" still names people") { self.entryValue == "Freunde hinzufügen" }
        undoButton.tap()
        eventually("The plugin did not show the restored friends") { self.entryValue.contains("4 Personen warten") }
        scrollClearOfNotice(entryRow)
        entryRow.tap()
        XCTAssertTrue(app.navigationBars["Freunde"].fastWaitForExistence(timeout: Self.timeout))
        openFriend("Jonas")
        XCTAssertTrue(statusText.label.contains("vor 3 Wochen"), "Undo must restore the meeting history too")
    }

    func testFriendsSettingsAudit() throws {
        openFriendsSettings()
        try audit("Einstellungen › Freunde")
    }
}
