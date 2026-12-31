import XCTest

final class NoteSelectionUITests: NoteLockUITestCase {
    // The inline search lets the test edit the filter while the selection controls stay available.
    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + ["-TagwerkUITestTextSize", "accessibility1"]
    }

    override var authenticationAnswers: String { "succeed,fail" }

    func testTrashSelectionFollowsSearchResultsAndReturnsToFullList() {
        openMixedTrash()
        tapButton("notes.listMenu")
        tapButton("Notizen auswählen")
        filterNotes(by: "Einkaufsidee")
        XCTAssertTrue(card(Self.giftTitle).fastWaitForNonExistence(timeout: Self.timeout))
        XCTAssertTrue(card("Alte Einkaufsidee").exists)
        XCTAssertFalse(app.buttons["Alle auswählen"].exists)
        tapButton("Treffer auswählen")
        assertSelectionCount(1)
        XCTAssertTrue(app.buttons["Keine auswählen"].exists)

        tapButton("Suche leeren")
        XCTAssertTrue(card(Self.giftTitle).fastWaitForExistence(timeout: Self.timeout))
        assertSelectionCount(1)
        filterNotes(by: "Geschenkidee")
        XCTAssertTrue(card("Alte Einkaufsidee").fastWaitForNonExistence(timeout: Self.timeout))
        assertSelectionCount(0)
        tapButton("Treffer auswählen")
        assertSelectionCount(1)

        tapButton("Suche leeren")
        XCTAssertTrue(card("Alte Einkaufsidee").fastWaitForExistence(timeout: Self.timeout))
        assertSelectionCount(1)
        tapButton("Alle auswählen")
        assertSelectionCount(2)
        tapButton("Keine auswählen")
        assertSelectionCount(0)
    }

    func testClearingFilterDoesNotRestoreSelectionAndPinOnlyAffectsResults() {
        openOwnNotes()
        choose("Lösen", onCard: Self.ideasTitle)
        selectBothNotes()
        filterForGift()

        tapButton("Suche leeren")
        XCTAssertTrue(card(Self.ideasTitle).fastWaitForExistence(timeout: Self.timeout))
        assertSelectionCount(1)
        filterNotes(by: "Hausarbeit")
        XCTAssertTrue(card(Self.giftTitle).fastWaitForNonExistence(timeout: Self.timeout))
        assertSelectionCount(0)
        XCTAssertFalse(app.buttons["Löschen"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["Bewegen"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["Sperren (1)"].exists)
        tapButton("Treffer auswählen")
        assertSelectionCount(1)
        tapButton("Keine auswählen")
        assertSelectionCount(0)

        tapButton("Suche leeren")
        tapButton("Alle auswählen")
        assertSelectionCount(2)
        filterForGift()
        tapSelectionAction("Anheften")
        assertSelectionCount(0)
        tapButton("Suche leeren")
        tapButton("Fertig")
        choose("Lösen", onCard: Self.giftTitle)
        assertCardOffers("Anheften", for: Self.ideasTitle)
    }

    func testDeletingFilteredSelectionSkipsConcealedNote() {
        openOwnNotes()
        lockWithIntro(Self.ideasTitle)
        closeLock(onCard: Self.ideasTitle)
        selectBothNotes()
        filterForGift()

        tapSelectionAction("Löschen")
        assertSelectionCount(0)
        XCTAssertTrue(app.buttons["Rückgängig"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Suche leeren")
        let kept = card(Self.ideasTitle)
        XCTAssertTrue(kept.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(card(Self.giftTitle).exists)
        XCTAssertTrue(kept.label.contains("Gesperrt"))
    }

    func testMovingFilteredSelectionMovesOnlyVisibleNote() {
        openOwnNotes()
        selectBothNotes()
        filterForGift()

        tapSelectionAction("Bewegen")
        let picker = app.navigationBars["Bewegen nach"]
        XCTAssertTrue(picker.fastWaitForExistence(timeout: Self.timeout))
        let destination = app.buttons["Haushalt"].firstMatch
        scrollTo(destination)
        destination.tap()
        XCTAssertTrue(picker.fastWaitForNonExistence(timeout: Self.timeout))
        tapButton("Suche leeren")
        XCTAssertTrue(card(Self.ideasTitle).fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(card(Self.giftTitle).exists)

        app.navigationBars.buttons.firstMatch.tap()
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Haushalt, ")).firstMatch
        scrollTo(folder)
        folder.tap()
        XCTAssertTrue(card(Self.giftTitle).fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(card(Self.ideasTitle).exists)
    }

    func testLockingFilteredSelectionLocksOnlyVisibleNote() {
        openOwnNotes()
        selectBothNotes()
        filterForGift()

        tapButton("Sperren (1)")
        let confirm = app.buttons["lock.intro.confirm"]
        XCTAssertTrue(confirm.fastWaitForExistence(timeout: Self.timeout))
        confirm.tap()
        XCTAssertTrue(confirm.fastWaitForNonExistence(timeout: Self.timeout))
        tapButton("Suche leeren")
        tapButton("Fertig")
        closeLock(onCard: Self.giftTitle)
        eventually("The visible note was not locked") { self.card(Self.giftTitle).label.contains("Gesperrt") }
        assertCardOffers("Sperren", for: Self.ideasTitle)
    }

    private func tapSelectionAction(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let action = app.buttons[title].firstMatch
        eventually("The selection action must be reachable above the tabs", file: file, line: line) {
            action.exists && action.isHittable && action.frame.maxY <= self.app.tabBars.firstMatch.frame.minY
        }
        action.tap()
    }

    private func selectBothNotes() {
        tapButton("notes.listMenu")
        tapButton("Notizen auswählen")
        tapButton("Alle auswählen")
        assertSelectionCount(2)
    }

    private func filterForGift() {
        filterNotes(by: "Geschenkidee")
        XCTAssertTrue(card(Self.ideasTitle).fastWaitForNonExistence(timeout: Self.timeout))
        assertSelectionCount(1)
    }

    private func filterNotes(by query: String) {
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText(query + "\n")
    }

    private func assertSelectionCount(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let title = count == 0 ? "Notizen auswählen" : "\(count) ausgewählt"
        XCTAssertTrue(app.navigationBars[title].fastWaitForExistence(timeout: Self.timeout),
                      "The selection title did not change to \(title)", file: file, line: line)
    }

    private func assertCardOffers(_ action: String, for title: String, file: StaticString = #filePath, line: UInt = #line) {
        let note = card(title)
        scrollTo(note, file: file, line: line)
        note.press(forDuration: 1.0)
        let item = app.buttons[action].firstMatch
        XCTAssertTrue(item.fastWaitForExistence(timeout: Self.timeout), "The menu has no entry \(action)", file: file, line: line)
    }
}
