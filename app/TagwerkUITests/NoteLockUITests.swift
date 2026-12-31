import XCTest

/// Shared steps of the lock tests (NL1a–NL5a). The device check is replaced by fixed answers
/// (`-TagwerkUITestLockAuthentication`), because the simulator has no Face ID prompt the tests could answer.
@MainActor
class NoteLockUITestCase: UITestCase {
    /// The answers of the device check in turn; the last one repeats (see `UITestMode.lockAuthentication`).
    var authenticationAnswers: String { "succeed" }

    override var extraLaunchArguments: [String] { ["-TagwerkUITestLockAuthentication", authenticationAnswers] }

    /// The two demo notes of "Notizen".
    static let giftTitle = "Geschenkidee für Lea"
    static let giftPreview = "Kochbuch oder Konzertkarten"
    static let ideasTitle = "Ideen Hausarbeit"

    /// Aufgaben › Notizen › the default folder "Notizen".
    func openOwnNotes(file: StaticString = #filePath, line: UInt = #line) {
        openNotes(file: file, line: line)
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Notizen, ")).firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: Self.timeout), "The folder \"Notizen\" is missing", file: file, line: line)
        folder.tap()
    }

    func card(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    /// Opens the context menu of a card and taps an entry.
    func choose(_ entry: String, onCard title: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = card(title)
        XCTAssertTrue(target.waitForExistence(timeout: Self.timeout), "The card \(title) is missing", file: file, line: line)
        target.press(forDuration: 1.0)
        let item = app.buttons[entry].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: Self.timeout), "The menu has no entry \(entry)", file: file, line: line)
        item.tap()
    }

    /// The first lock: the explanation, then "Mit Face ID sperren" (the check passes once and leaves the session open).
    func lockWithIntro(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        choose("Sperren", onCard: title, file: file, line: line)
        let confirm = app.buttons["lock.intro.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: Self.timeout), "The explanation did not show", file: file, line: line)
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: Self.timeout), "The explanation did not close", file: file, line: line)
    }

    /// "Jetzt sperren": the session closes, so locked notes are hidden.
    func closeLock(onCard title: String, file: StaticString = #filePath, line: UInt = #line) {
        choose("Jetzt sperren", onCard: title, file: file, line: line)
    }

    /// The trash already contains an unprotected demo note. Add a locked note, then close the session.
    func openMixedTrash(file: StaticString = #filePath, line: UInt = #line) {
        openOwnNotes(file: file, line: line)
        lockWithIntro(Self.giftTitle, file: file, line: line)
        choose("Löschen", onCard: Self.giftTitle, file: file, line: line)
        XCTAssertTrue(card(Self.giftTitle).waitForNonExistence(timeout: Self.timeout), file: file, line: line)
        app.navigationBars.buttons.firstMatch.tap()
        let trash = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Zuletzt gelöscht")).firstMatch
        scrollClearOfNotice(trash, file: file, line: line)
        trash.tap()
        XCTAssertTrue(card(Self.giftTitle).waitForExistence(timeout: Self.timeout), file: file, line: line)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(card(Self.giftTitle).waitForExistence(timeout: Self.timeout), file: file, line: line)
        eventually("The trashed note was not locked", file: file, line: line) {
            self.card(Self.giftTitle).label.contains("Gesperrt")
        }
    }

    /// An element of the rendered page of an open note.
    func pageText(_ text: String) -> XCUIElement {
        app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Opens Einstellungen › Notizen.
    func openNotesSettings(file: StaticString = #filePath, line: UInt = #line) {
        tab("Einstellungen", file: file, line: line)
        openSettingsRow("Notizen", fromTop: false, file: file, line: line)
    }
}

/// The device check always passes.
final class NoteLockUITests: NoteLockUITestCase {
    func testFolderSearchKeepsLockedBodyHidden() {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        closeLock(onCard: Self.giftTitle)
        let search = adaptiveListSearchField
        XCTAssertTrue(search.waitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("Geschenkidee")
        XCTAssertTrue(card(Self.ideasTitle).waitForNonExistence(timeout: Self.timeout))
        let hidden = card(Self.giftTitle)
        XCTAssertTrue(hidden.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(hidden.label.contains("Gesperrt"))
        XCTAssertFalse(hidden.label.contains("Kochbuch"))

        replaceText(of: search, with: "Kochbuch")
        XCTAssertTrue(app.staticTexts["Keine Notizen gefunden."].firstMatch.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(hidden.exists)
    }

    func testLockFromMenuShowsIntroOnce() {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        // The second note is locked at once: the explanation was shown and the protection is on.
        choose("Sperren", onCard: Self.ideasTitle)
        XCTAssertFalse(app.buttons["lock.intro.confirm"].waitForExistence(timeout: 2), "The explanation showed a second time")
        // Both notes carry the mark: the menu now offers to remove it.
        let target = card(Self.ideasTitle)
        target.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Sperre aufheben"].firstMatch.waitForExistence(timeout: Self.timeout), "The second note was not locked")
    }

    func testLockedCardHidesPreviewAndThumbnail() {
        openOwnNotes()
        XCTAssertTrue(card(Self.giftPreview).waitForExistence(timeout: Self.timeout), "The card does not show its preview before the lock")
        lockWithIntro(Self.giftTitle)
        closeLock(onCard: Self.giftTitle)
        let hidden = card(Self.giftTitle)
        XCTAssertTrue(hidden.waitForExistence(timeout: Self.timeout), "The title of a locked note must stay visible")
        XCTAssertTrue(hidden.label.contains("Gesperrt"), "The card does not say \"Gesperrt\": \(hidden.label)")
        XCTAssertFalse(hidden.label.contains(Self.giftPreview), "The preview of a locked note is visible: \(hidden.label)")
    }

    func testOpeningLockedNoteAsksAndShowsTextAfterSuccess() {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        closeLock(onCard: Self.giftTitle)
        card(Self.giftTitle).tap()
        // The check passes at once, so the page shows the text.
        XCTAssertTrue(pageText(Self.giftPreview).waitForExistence(timeout: 3 * Self.timeout), "The note did not open after the check")
        XCTAssertFalse(app.otherElements["lock.note"].exists, "The lock screen is still there")
    }

    func testBackgroundRelocks() {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        XCTAssertTrue(card(Self.giftPreview).waitForExistence(timeout: Self.timeout), "The unlocked card does not show its text")
        XCUIDevice.shared.press(.home)
        app.activate()
        let hidden = card(Self.giftTitle)
        XCTAssertTrue(hidden.waitForExistence(timeout: Self.timeout))
        eventually("The note was not locked again after the app left the foreground: \(hidden.label)") {
            self.card(Self.giftTitle).label.contains("Gesperrt")
        }
    }

    func testFullSwipeAndUndoKeepTheLockAndHideTheTitleInTheNotice() throws {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        closeLock(onCard: Self.giftTitle)
        let note = card(Self.giftTitle)
        XCTAssertTrue(note.waitForExistence(timeout: Self.timeout))
        fullSwipeLeft(note)
        XCTAssertTrue(note.waitForNonExistence(timeout: Self.timeout))
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", Self.giftTitle)).firstMatch.exists)
        let draft = app.textFields["Neue Notiz"].firstMatch.exists
            ? app.textFields["Neue Notiz"].firstMatch : app.textViews["Neue Notiz"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: Self.timeout) && draft.isHittable)
        XCTAssertLessThanOrEqual(undo.frame.maxY, draft.frame.minY)
        try Self.exportLayout(app, screen: "Notizen › Rückgängig")
        undo.tap()
        XCTAssertTrue(note.waitForExistence(timeout: Self.timeout))
        closeLock(onCard: Self.giftTitle)
        eventually("Undo exposed the locked note preview") {
            note.label.contains("Gesperrt") && !note.label.contains(Self.giftPreview)
        }
    }

    /// A locked note in "Zuletzt gelöscht" is listed in Einstellungen › Notizen › Gesperrte Notizen like in the trash list: a tap
    /// does not open the editor, the swipe restores it.
    func testTrashedLockedNoteDoesNotOpenAndCanBeRestored() throws {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        choose("Löschen", onCard: Self.giftTitle)
        XCTAssertTrue(card(Self.giftTitle).waitForNonExistence(timeout: Self.timeout), "The note was not moved to the trash")
        app.navigationBars.buttons.firstMatch.tap()
        openNotesSettings()
        XCTAssertTrue(app.navigationBars["Notizen"].waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Rückgängig"].firstMatch.isHittable)
        let list = app.descendants(matching: .any)["notes.lock.list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: Self.timeout), "The list of locked notes is missing")
        list.tap()
        let row = app.cells.containing(.staticText, identifier: Self.giftTitle).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "The trashed locked note is not listed")
        let trash = app.descendants(matching: .any)["notes.lock.trash"].firstMatch
        XCTAssertTrue(trash.waitForExistence(timeout: Self.timeout))
        XCTAssertLessThanOrEqual(trash.frame.maxY, row.frame.minY)
        try Self.exportLayout(app, screen: "Notizen › Gesperrte Notizen")
        row.tap()
        XCTAssertFalse(app.navigationBars["Notiz"].waitForExistence(timeout: 2), "A trashed note opened in the editor")
        row.swipeRight()
        let restore = app.buttons["Wiederherstellen"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: Self.timeout), "The swipe shows no restore action")
        restore.tap()
        // The restored note is a normal locked note again: its row is a link now and a tap opens the note.
        let link = card(Self.giftTitle)
        XCTAssertTrue(link.waitForExistence(timeout: Self.timeout), "The restored note is not listed")
        link.tap()
        XCTAssertTrue(app.navigationBars["Notiz"].waitForExistence(timeout: Self.timeout), "The restored note did not open")
    }

    func testTrashConfirmationCountsBothNotesAndCancelKeepsThem() {
        openMixedTrash()
        tapButton("Alle löschen")
        let question = app.staticTexts["2 Notizen endgültig löschen?"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: Self.timeout))
        let delete = app.buttons["Endgültig löschen"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: Self.timeout))
        // A toolbar popover uses the area outside its choices as the system cancel action.
        let dismiss = app.otherElements["PopoverDismissRegion"].firstMatch
        if dismiss.exists {
            let outside = dismiss.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.75))
            XCTAssertFalse(delete.frame.contains(outside.screenPoint))
            outside.tap()
        } else {
            tapButton("Abbrechen")
        }
        XCTAssertTrue(question.waitForNonExistence(timeout: Self.timeout))
        XCTAssertTrue(delete.waitForNonExistence(timeout: Self.timeout))
        XCTAssertTrue(card(Self.giftPreview).waitForExistence(timeout: Self.timeout), "The protected note did not unlock")
        XCTAssertTrue(card("Alte Einkaufsidee").exists)

        let search = adaptiveListSearchField
        XCTAssertTrue(search.waitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("Einkaufsidee")
        XCTAssertTrue(card(Self.giftTitle).waitForNonExistence(timeout: Self.timeout))
        XCTAssertTrue(card("Alte Einkaufsidee").exists)
        XCTAssertFalse(app.buttons["Alle löschen"].exists, "A filtered trash must not offer global deletion")
    }

    func testUnlockRemovesMark() {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        choose("Sperre aufheben", onCard: Self.giftTitle)
        let target = card(Self.giftTitle)
        target.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Sperren"].firstMatch.waitForExistence(timeout: Self.timeout), "The mark is still set")
        XCTAssertFalse(app.buttons["Sperre aufheben"].exists)
    }
}

/// The first check passes (it turns the protection on), every later one fails.
final class NoteLockDeniedUITests: NoteLockUITestCase {
    override var authenticationAnswers: String { "succeed,fail" }

    func testBackgroundClosesMovePickerForLockedNote() {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        card(Self.giftTitle).tap()
        XCTAssertTrue(pageText(Self.giftPreview).waitForExistence(timeout: 3 * Self.timeout))
        tapButton("Mehr")
        tapButton("Bewegen")
        let picker = app.navigationBars["Bewegen nach"]
        XCTAssertTrue(picker.waitForExistence(timeout: Self.timeout))

        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(picker.waitForNonExistence(timeout: Self.timeout), "The picker stayed open after the note relocked")
        XCTAssertTrue(app.descendants(matching: .any)["lock.note"].waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(pageText(Self.giftPreview).exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(card(Self.giftTitle).waitForExistence(timeout: Self.timeout), "The locked note left its original folder")
    }

    func testFailedAuthenticationKeepsLockScreen() {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        closeLock(onCard: Self.giftTitle)
        card(Self.giftTitle).tap()
        XCTAssertTrue(app.descendants(matching: .any)["lock.note"].waitForExistence(timeout: Self.timeout), "The lock screen did not show")
        XCTAssertTrue(app.buttons["lock.open"].exists, "The lock screen has no button to try again")
        XCTAssertFalse(pageText(Self.giftPreview).exists, "The text is visible behind the lock screen")
    }

    func testDeleteLockedNoteAsksFirst() {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        closeLock(onCard: Self.giftTitle)
        let target = card(Self.giftTitle)
        target.swipeLeft()
        let delete = app.buttons["Löschen"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: Self.timeout), "The swipe shows no delete action")
        delete.tap()
        // The check fails: the note stays.
        XCTAssertTrue(card(Self.giftTitle).waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(card(Self.giftTitle).exists, "A hidden note was deleted without the check")
    }

    func testFailedUnlockCancelsGlobalTrashDeletion() {
        openMixedTrash()
        tapButton("Alle löschen")
        XCTAssertFalse(app.buttons["Endgültig löschen"].firstMatch.waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["Abbrechen"].exists, "A failed unlock must not open a confirmation")
        XCTAssertTrue(card(Self.giftTitle).label.contains("Gesperrt"))
        XCTAssertTrue(card("Alte Einkaufsidee").exists)
    }

    func testPrivateFolderShowsLockScreen() {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        // Settings › Notizen › "Private Ordner sperren" (turning it on needs no check).
        app.navigationBars.buttons.firstMatch.tap()
        openNotesSettings()
        let toggle = app.switches["notes.lock.privateFolders"]
        XCTAssertTrue(toggle.waitForExistence(timeout: Self.timeout), "The switch \"Private Ordner sperren\" is missing")
        // The element covers the whole row; a tap in its middle hits the label, which does not switch. The switch sits at the trailing edge.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        eventually("The switch did not turn on") { (self.app.switches["notes.lock.privateFolders"].value as? String) == "1" }
        // Close the session through the card of the list, then open the private folder.
        tab("Plugins")
        let journal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tagebuch mit Gott")).firstMatch
        // The folder list is longer than the screen and lazy: the private folders sit below the routine notes.
        scrollTo(journal)
        XCUIDevice.shared.press(.home)
        app.activate()
        scrollTo(journal)
        journal.tap()
        XCTAssertTrue(app.descendants(matching: .any)["lock.folder"].waitForExistence(timeout: Self.timeout), "The private folder opened without the check")
    }
}
