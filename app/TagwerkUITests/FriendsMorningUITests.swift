import XCTest

/// The suggestion in the morning start, the task "Bei … melden" and the question after it was ticked off (#430, S3). Shared steps and
/// the demo data: `FriendsUITestCase`. Jonas is the first red person, David the second; with the standard circles four people are red.
///
/// The clock is pinned to the morning (09:30), so "Tagesstart" is the card of "Erfassen" at every hour of the day; the audits take the
/// fixed clock of the audit classes.
@MainActor
class FriendsMorningTestCase: FriendsUITestCase {
    override var extraLaunchArguments: [String] {
        friendsArguments + (name.contains("Audit") ? AuditAllowlist.fixedClockArguments : Self.morningClockArguments)
    }

    /// The section "Heute melden bei": its row with the suggested person, and its two buttons.
    var suggestionRow: XCUIElement { app.descendants(matching: .any)[AccessibilityID.Friends.morningRow].firstMatch }
    var adoptButton: XCUIElement { app.buttons[AccessibilityID.Friends.morningAdopt].firstMatch }
    var laterButton: XCUIElement { app.buttons[AccessibilityID.Friends.morningLater].firstMatch }
    var adoptedLine: XCUIElement { app.descendants(matching: .any)[AccessibilityID.Friends.morningAdopted].firstMatch }

    /// The task that "Als Aufgabe übernehmen" creates for a person.
    func taskRow(for name: String) -> XCUIElement { app.descendants(matching: .any)[AccessibilityID.Tasks.row("Bei \(name) melden")] }

    /// Erfassen › Tagesstart.
    func openMorningSheet(file: StaticString = #filePath, line: UInt = #line) {
        tab("Erfassen", file: file, line: line)
        // At the largest text size the card lies below the fold of "Erfassen": drag the page until it can be hit.
        let cards = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Tagesstart.*"))
        var swipes = 0
        while !cards.allElementsBoundByIndex.contains(where: { $0.isHittable }), swipes < 8 {
            dragPage(towardsTop: false)
            swipes += 1
        }
        onScreen(label: "Tagesstart.*", matching: true, file: file, line: line).tap()
        XCTAssertTrue(app.navigationBars["Tagesstart"].fastWaitForExistence(timeout: Self.timeout), "The morning sheet did not open",
                      file: file, line: line)
    }

    /// Closes the morning sheet with "Abschließen".
    func closeMorningSheet(file: StaticString = #filePath, line: UInt = #line) {
        tapButton("Abschließen", file: file, line: line)
        waitUntilGone(app.navigationBars["Tagesstart"], file: file, line: line)
    }

    /// Scrolls the sheet until the section of the friends can be hit.
    func scrollToSuggestion(file: StaticString = #filePath, line: UInt = #line) {
        scrollTo(suggestionRow, maxSwipes: 12, file: file, line: line)
    }

    /// A text of the screen that contains `part` (a footer line has no identifier of its own).
    func text(containing part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    /// Takes the person of the suggestion over as a task and closes the sheet.
    func adoptSuggestionAndClose(file: StaticString = #filePath, line: UInt = #line) {
        openMorningSheet(file: file, line: line)
        scrollToSuggestion(file: file, line: line)
        // At the largest text size the buttons lie below the row and the list builds them only when they come near the screen.
        scrollTo(adoptButton, maxSwipes: 6, file: file, line: line)
        adoptButton.tap()
        XCTAssertTrue(adoptedLine.fastWaitForExistence(timeout: Self.timeout), "The section does not say that the task was created",
                      file: file, line: line)
        closeMorningSheet(file: file, line: line)
    }

    /// Ticks off the task of a person in the list "Aufgaben" with the swipe action, as TaskFlowUITests does.
    func completeTask(for name: String, file: StaticString = #filePath, line: UInt = #line) {
        tab("Aufgaben", file: file, line: line)
        let row = taskRow(for: name)
        // At the largest text size the head of the list is long and the list builds the rows only when they come near the screen.
        scrollTo(row, maxSwipes: 24, file: file, line: line)
        waitUntilScreenIsStable()
        // A partly visible row can accept taps while its swipe starts on the tab bar.
        let top = app.navigationBars.firstMatch.frame.maxY
        let bottom = app.tabBars.firstMatch.frame.minY
        if row.frame.midY > bottom - 30 || row.frame.midY < top + 30 {
            dragPageSlowly(by: (top + bottom) / 2 - row.frame.midY)
            waitUntilScreenIsStable()
        }
        XCTAssertGreaterThan(row.frame.midY, top, file: file, line: line)
        XCTAssertLessThan(row.frame.midY, bottom, file: file, line: line)
        row.swipeRight()
        tapButton("Erledigt", file: file, line: line)
    }

    /// The question "Kontakt mit … festhalten?" over the tabs.
    var promptTitle: XCUIElement { app.descendants(matching: .any)[AccessibilityID.Friends.contactPromptTitle].firstMatch }
}

final class FriendsMorningUITests: FriendsMorningTestCase {
    func testMorningSuggestsOneFriend() throws {
        openMorningSheet()
        scrollToSuggestion()
        XCTAssertTrue(app.staticTexts["Heute melden bei"].exists, "The section has no heading")
        XCTAssertTrue(suggestionRow.label.hasPrefix("Jonas Weber"), "The first red person is not suggested: \(suggestionRow.label)")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: AccessibilityID.Friends.morningRow).count, 1,
                       "The morning start suggests more than one person")
        XCTAssertTrue(adoptButton.exists && laterButton.exists, "The section lacks \"Als Aufgabe übernehmen\" or \"Später\"")
        // The suggestion row can already be visible while the footer has not been built yet.
        scrollTo(text(containing: "Legt „Bei Jonas melden“"))
        scrollTo(text(containing: "3 weitere warten in „Freunde“"))
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "Tagesstart › Kontakt als Aufgabe")
    }

    func testAdoptCreatesTaskForToday() {
        adoptSuggestionAndClose()
        tab("Aufgaben")
        let task = taskRow(for: "Jonas")
        scrollTo(task)
        XCTAssertTrue(task.exists, "The task \"Bei Jonas melden\" is not in the list")
        // One suggestion a day: the start says so and offers nobody else.
        openMorningSheet()
        XCTAssertTrue(app.staticTexts["Heute melden bei"].fastWaitForExistence(timeout: Self.timeout), "The section vanished")
        XCTAssertTrue(adoptedLine.fastWaitForExistence(timeout: Self.timeout), "The section does not say that the task exists")
        XCTAssertFalse(adoptButton.exists, "The start offers a second task on the same day")
        XCTAssertTrue(adoptedLine.label.contains("Bei Jonas melden"), "The section does not name the task: \(adoptedLine.label)")
    }

    func testLaterShowsNextFriend() {
        openMorningSheet()
        scrollToSuggestion()
        laterButton.tap()
        eventually("The next red person did not move up") { self.suggestionRow.label.hasPrefix("David Aksoy") }
        scrollTo(text(containing: "Legt „Bei David melden“"))
        XCTAssertFalse(text(containing: "Legt „Bei Jonas melden“").exists, "The footer still names the first person")
        closeMorningSheet()
        // Jonas is out of "Jetzt melden" for a week and says until when.
        openFriends()
        let jonas = row("Jonas")
        scrollTo(jonas)
        XCTAssertTrue((jonas.value as? String ?? "").contains("Später bis"), "The row does not say until when: \(jonas.value ?? "")")
    }

    func testNoSectionWithSwitchOff() {
        openFriendsSettings()
        let morning = app.switches[AccessibilityID.Friends.settingsMorning]
        scrollTo(morning)
        // The element spans the row; only the switch at its trailing edge toggles.
        morning.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(morning.value as? String, "0", "The switch \"Vorschlag im Tagesstart\" did not turn off")
        openMorningSheet()
        XCTAssertTrue(app.staticTexts["Dankbar für"].fastWaitForExistence(timeout: Self.timeout), "The morning sheet is not open")
        XCTAssertFalse(app.staticTexts["Heute melden bei"].exists, "The section shows although the switch is off")
        XCTAssertFalse(suggestionRow.exists)
    }

    func testCompletingAdoptedTaskAsksForContact() {
        adoptSuggestionAndClose()
        completeTask(for: "Jonas")
        XCTAssertTrue(promptTitle.fastWaitForExistence(timeout: Self.timeout), "The question after ticking off the task did not open")
        XCTAssertEqual(promptTitle.label, "Kontakt mit Jonas festhalten?")
        XCTAssertTrue(app.segmentedControls[AccessibilityID.Friends.contactKind].buttons["Telefoniert"].isSelected,
                      "The question does not start with a call")
        app.buttons[AccessibilityID.Friends.contactSave].tap()
        waitUntilGone(promptTitle)
        openFriends()
        let jonas = row("Jonas")
        scrollTo(jonas)
        eventually("Jonas did not turn green after the call") { jonas.label.contains("Alles gut") }
    }

    func testContactPromptKeepsNoteWhenDiscardIsCancelled() {
        adoptSuggestionAndClose()
        completeTask(for: "Jonas")
        XCTAssertTrue(promptTitle.fastWaitForExistence(timeout: Self.timeout))
        typeIn(AccessibilityID.Friends.contactNote, text: "Anruf")
        tapButton(AccessibilityID.Friends.contactCancel)
        tapButton("Weiter bearbeiten")
        let note = app.descendants(matching: .any)[AccessibilityID.Friends.contactNote].firstMatch
        XCTAssertEqual(note.value as? String, "Anruf")
        tapButton(AccessibilityID.Friends.contactSave)
        waitUntilGone(promptTitle)
    }

    func testDecliningThePromptLogsNothing() throws {
        adoptSuggestionAndClose()
        completeTask(for: "Jonas")
        XCTAssertTrue(promptTitle.fastWaitForExistence(timeout: Self.timeout), "The question after ticking off the task did not open")
        app.buttons[AccessibilityID.Friends.contactCancel].tap()
        waitUntilGone(promptTitle)
        tab("Plugins")
        eventually("The undo action disappeared on the plugins tab") { self.undoButton.exists && self.undoButton.isHittable }
        scrollClearOfNotice(entryRow)
        XCTAssertLessThanOrEqual(entryRow.frame.maxY, undoButton.frame.minY)
        try Self.exportLayout(app, screen: "Plugins › Freunde und Rückgängig")
        entryRow.tap()
        XCTAssertTrue(app.navigationBars["Freunde"].fastWaitForExistence(timeout: Self.timeout))
        let jonas = row("Jonas")
        scrollTo(jonas)
        XCTAssertTrue(jonas.label.contains("Melde dich"), "Jonas changed without an entry: \(jonas.label)")
    }

    /// G13: taking the tick back while the question is open closes it.
    func testUndoingTheTickWithdrawsThePrompt() {
        adoptSuggestionAndClose()
        completeTask(for: "Jonas")
        XCTAssertTrue(promptTitle.fastWaitForExistence(timeout: Self.timeout), "The question after ticking off the task did not open")
        XCTAssertTrue(undoButton.fastWaitForExistence(timeout: Self.timeout), "\"Rückgängig\" is out of reach while the question is open")
        undoButton.tap()
        waitUntilGone(promptTitle)
        let task = taskRow(for: "Jonas")
        scrollTo(task)
        XCTAssertTrue(task.exists, "The task did not come back")
    }

    func testMorningSectionAudit() throws {
        openMorningSheet()
        scrollToSuggestion()
        try AuditAllowlist.audit(app, screen: "Tagesstart (Freunde)", for: .all)
    }
}
