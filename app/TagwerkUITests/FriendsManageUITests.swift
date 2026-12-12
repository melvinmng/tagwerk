import XCTest

/// The page of a person, taking people over, and deleting (#427, S2). Shared steps and the demo data: `FriendsUITestCase`.
final class FriendsManageUITests: FriendsUITestCase {
    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    private var historyRows: XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: AccessibilityID.Friends.historyRow)
    }

    private var statusText: XCUIElement { app.staticTexts[AccessibilityID.Friends.detailStatus] }

    private func openAddMenu(_ entry: String, file: StaticString = #filePath, line: UInt = #line) {
        let menu = app.buttons[AccessibilityID.Friends.addMenu]
        XCTAssertTrue(menu.waitForExistence(timeout: Self.timeout), "The \"+\" menu is missing", file: file, line: line)
        menu.tap()
        let item = app.buttons[entry]
        XCTAssertTrue(item.waitForExistence(timeout: Self.timeout), "The menu has no entry \(entry)", file: file, line: line)
        item.tap()
    }

    func testAddPersonWithoutContact() {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addWithoutContact)
        let givenName = app.textFields[AccessibilityID.Friends.addGivenName]
        XCTAssertTrue(givenName.waitForExistence(timeout: Self.timeout), "The sheet \"Neue Person\" did not open")
        XCTAssertFalse(app.buttons[AccessibilityID.Friends.addSave].isEnabled, "\"Anlegen\" is on without a name")
        givenName.tap()
        givenName.typeText("Anna")
        app.buttons[AccessibilityID.Friends.addSave].tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.addSave].waitForNonExistence(timeout: Self.timeout), "The sheet stayed open")
        let anna = row("Anna")
        scrollTo(anna)
        XCTAssertTrue(anna.label.contains("Noch offen"), "A person without an entry is not \"Noch offen\": \(anna.label)")
    }

    func testImportAddsTwoAndUpdatesOne() {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addFromContacts)
        let confirm = app.buttons[AccessibilityID.Friends.importConfirm]
        XCTAssertTrue(confirm.waitForExistence(timeout: Self.timeout), "The import sheet did not open")
        confirm.tap()
        XCTAssertTrue(text(beginningWith: "2 übernommen, 1 aktualisiert").waitForExistence(timeout: Self.timeout),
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

    func testDetailShowsHistoryAndDeletesAnEntry() {
        openFriends()
        openFriend("Jonas")
        XCTAssertEqual(historyRows.count, 3, "The history of Jonas does not show his three entries")
        XCTAssertFalse(app.buttons[AccessibilityID.Friends.detailShowAll].exists, "\"Alle n Einträge\" shows for three entries")
        let before = statusText.label
        XCTAssertTrue(before.contains("vor 3 Wochen"), "The status does not name the last meeting: \(before)")
        // The newest entry is the meeting three weeks ago.
        historyRows.firstMatch.swipeLeft()
        let delete = app.buttons["Löschen"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: Self.timeout), "The swipe offers no \"Löschen\"")
        delete.tap()
        eventually("The status did not change after deleting the newest meeting") { self.statusText.label != before }
        XCTAssertTrue(statusText.label.contains("vor 6 Wochen"), "The status does not name the meeting before: \(statusText.label)")
        XCTAssertEqual(historyRows.count, 2)
    }

    func testCustomRhythmChangesTheLamp() {
        openFriends()
        let lea = row("Lea")
        scrollTo(lea)
        XCTAssertTrue(lea.label.contains("Bald melden"), "Lea does not start yellow: \(lea.label)")
        lea.tap()
        let toggle = app.switches[AccessibilityID.Friends.detailCustomToggle]
        scrollTo(toggle)
        toggle.tap()
        let stepper = app.steppers[AccessibilityID.Friends.detailCustomStepper]
        scrollTo(stepper)
        // The own rhythm starts at the 28 days of the circle; 14 steps down make it two weeks.
        for _ in 0..<14 { stepper.buttons.element(boundBy: 0).tap() }
        XCTAssertTrue(stepper.label.contains("2 Wochen"), "The stepper does not say two weeks: \(stepper.label)")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        scrollTo(row("Lea"))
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
        XCTAssertTrue(confirm.waitForExistence(timeout: Self.timeout), "Deleting does not ask first")
        // "Abbrechen" keeps the person.
        app.buttons["Abbrechen"].firstMatch.tap()
        XCTAssertTrue(delete.waitForExistence(timeout: Self.timeout), "The page closed after \"Abbrechen\"")
        delete.tap()
        app.buttons["Löschen"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Freunde"].waitForExistence(timeout: Self.timeout), "The list did not come back after deleting")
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
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.importConfirm].waitForExistence(timeout: Self.timeout))
        try audit("Personen übernehmen")
    }

    func testAddSheetAudit() throws {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addWithoutContact)
        XCTAssertTrue(app.textFields[AccessibilityID.Friends.addGivenName].waitForExistence(timeout: Self.timeout))
        try audit("Neue Person")
    }

    // MARK: Settings

    private func openFriendsSettings(file: StaticString = #filePath, line: UInt = #line) {
        tab("Einstellungen")
        openSettingsRow("Freunde", fromTop: false, file: file, line: line)
        XCTAssertTrue(app.navigationBars["Freunde"].waitForExistence(timeout: Self.timeout), "The settings page \"Freunde\" did not open",
                      file: file, line: line)
    }

    func testCircleRhythmChangesTheLamp() {
        openFriends()
        // David (circle "Freunde") was met 41 days ago: with four weeks he is red.
        XCTAssertTrue(row("David").label.contains("Melde dich"), "David does not start red: \(row("David").label)")
        openFriendsSettings()
        app.buttons[AccessibilityID.Friends.settingsCircle("friends")].tap()
        let sixWeeks = app.buttons["alle 6 Wochen"].firstMatch
        XCTAssertTrue(sixWeeks.waitForExistence(timeout: Self.timeout), "The circle offers no \"alle 6 Wochen\"")
        sixWeeks.tap()
        // The page "Freunde" stays on the stack of "Aufgaben" while the settings are open.
        tab("Aufgaben")
        XCTAssertTrue(app.navigationBars["Freunde"].waitForExistence(timeout: Self.timeout), "The list \"Freunde\" is not open")
        XCTAssertTrue(row("David").waitForExistence(timeout: Self.timeout), "David is missing")
        eventually("David is not yellow with a rhythm of six weeks") { self.row("David").label.contains("Bald melden") }
    }

    func testDeleteAllFriends() {
        openFriendsSettings()
        let deleteAll = app.buttons[AccessibilityID.Friends.settingsDeleteAll]
        scrollTo(deleteAll)
        deleteAll.tap()
        let confirm = app.buttons["Alle löschen"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: Self.timeout), "Deleting everybody does not ask first")
        confirm.tap()
        eventually("The button stays on after everybody is gone") { !deleteAll.isEnabled }
        tab("Aufgaben")
        XCTAssertTrue(entryRow.waitForExistence(timeout: Self.timeout), "The row \"Freunde\" is missing")
        eventually("The row \"Freunde\" still names people") { self.entryValue == "Freunde hinzufügen" }
    }

    func testFriendsSettingsAudit() throws {
        openFriendsSettings()
        try audit("Einstellungen › Freunde")
    }
}
