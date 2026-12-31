import XCTest

final class NotesUITests: UITestCase {
    func testFolderSearchShowsLateMatchAndClearingRestoresPreview() {
        openNotes()
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Haushalt, ")).firstMatch
        scrollTo(folder)
        folder.tap()
        XCTAssertTrue(app.navigationBars["Haushalt"].waitForExistence(timeout: Self.timeout))
        let text = "Umzug\nInventarliste\n" + String(repeating: "Weitere Kartons\n", count: 6) + "Post im Briefkasten"
        typeIn("Neue Notiz", text: text)
        tapButton("Notiz sichern")
        let note = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Umzug")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(note.label.contains("Inventarliste"))

        let search = adaptiveListSearchField
        XCTAssertTrue(search.waitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("Briefkasten")
        eventually("The card should show the matching passage instead of the opening lines") {
            note.exists && note.label.contains("Post im Briefkasten") && !note.label.contains("Inventarliste")
        }

        let clear = search.buttons.matching(NSPredicate(format: "label IN %@", ["Text löschen", "Clear text"])).firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: Self.timeout))
        clear.tap()
        eventually("Clearing the search should restore the opening lines") {
            note.exists && note.label.contains("Inventarliste")
        }
    }

    func testFolderSearchOnlyMatchesPathsAndOpensTheSelectedSubfolder() {
        openNotes()
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        // The demo folder "Studium" contains a note with this title.
        field.typeText("Literaturliste")
        let empty = app.staticTexts["Keine eigenen Ordner gefunden."].firstMatch
        XCTAssertTrue(empty.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["Studium, 2"].exists)

        replaceText(of: field, with: "Studium/Haus")
        let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Studium › Hausarbeit")).firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout))
        hit.tap()
        XCTAssertTrue(app.navigationBars["Hausarbeit"].fastWaitForExistence(timeout: Self.timeout))
        let note = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Gliederung")).firstMatch
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout))
    }

    func testDuplicateFromContextMenuOpensIndependentCopy() {
        openNotes()
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Notizen, ")).firstMatch
        XCTAssertTrue(folder.fastWaitForExistence(timeout: Self.timeout))
        folder.tap()
        let cards = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ideen Hausarbeit"))
        XCTAssertTrue(cards.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(cards.count, 1)
        cards.firstMatch.press(forDuration: 1.0)
        tapButton("Duplizieren")

        // The demo original is pinned. The new page must show the same text and offer to pin the copy.
        let line = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Gliederung überarbeiten")).firstMatch
        XCTAssertTrue(line.fastWaitForExistence(timeout: 3 * Self.timeout), "The copy did not open with the original text")
        tapButton("Mehr")
        XCTAssertTrue(app.buttons["Anheften"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The pinned original opened instead")
        tapButton("Bearbeiten")
        XCTAssertTrue(app.buttons["Fertig"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.keyboards.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        app.typeText("X")
        eventually("The edit did not reach the copy") {
            (self.app.textViews.firstMatch.value as? String)?.hasSuffix("Quellen suchenX") == true
        }
        tapButton("Fertig")
        XCTAssertTrue(line.fastWaitForExistence(timeout: 3 * Self.timeout))
        app.navigationBars.buttons.firstMatch.tap()
        eventually("The folder must keep both the original and the edited copy") {
            cards.count == 2 && cards.matching(NSPredicate(format: "label CONTAINS %@", "Quellen suchenX")).count == 1
        }
    }

    func testCreateAndFindNote() {
        openNotes()
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Brain Dump")).firstMatch
        XCTAssertTrue(folder.fastWaitForExistence(timeout: Self.timeout))
        folder.tap()
        typeIn("Neue Notiz", text: "UI-Test Notiz")
        tapButton("Notiz sichern")
        let note = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "UI-Test Notiz")).firstMatch
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout), "The note is not in the folder")

        // Back to the folders: the count of the folder follows; then the search finds the note.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Brain Dump, 1"].fastWaitForExistence(timeout: Self.timeout), "The folder count did not change")
        tab("Planen")
        openSearch(typing: "UI-Test Notiz")
        let hit = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Notiz, UI-Test Notiz")).firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: 20), "The search did not find the note")
    }

    /// NO3b: the plus button in the row "Brain Dump" opens an empty note for writing; leaving it without text creates no note.
    func testBrainDumpPlusOpensEmptyNoteForWriting() {
        openNotes()
        let plus = app.buttons["Neue Notiz in Brain Dump"].firstMatch
        XCTAssertTrue(plus.fastWaitForExistence(timeout: Self.timeout), "The row Brain Dump has no plus button")
        XCTAssertTrue(app.buttons["Brain Dump, 0"].exists, "The demo data already has a Brain Dump note")
        plus.tap()
        XCTAssertTrue(app.textViews.firstMatch.fastWaitForExistence(timeout: Self.timeout), "The empty note did not open for writing")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Brain Dump, 0"].fastWaitForExistence(timeout: Self.timeout), "The empty note was kept")
    }

    /// TB4b: the empty journal folder offers "Aus Notion importieren"; the sheet opens on step 1 with the target already chosen
    /// (no choice between journal and Bible Study) and closes with "Schließen".
    func testEmptyJournalFolderOffersImport() throws {
        openNotes()
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tagebuch mit Gott")).firstMatch
        // The journal sits in the last named section ("Persönlich"), below the first screen of the folder list.
        scrollTo(folder)
        XCTAssertTrue(folder.exists, "The folder of the journal is missing")
        folder.tap()
        XCTAssertFalse(app.buttons["Aus Notion importieren"].exists, "A folder with an entry offers the import")
        // The demo data has one entry; the trash empties the folder.
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ruhig und dankbar")).firstMatch
        XCTAssertTrue(entry.fastWaitForExistence(timeout: Self.timeout), "The demo entry of the journal is missing")
        entry.swipeLeft()
        tapButton("Löschen")
        let importRow = app.buttons["Aus Notion importieren"].firstMatch
        XCTAssertTrue(importRow.fastWaitForExistence(timeout: Self.timeout), "The empty journal folder has no import row")
        importRow.tap()
        XCTAssertTrue(app.staticTexts["1 · Export wählen"].fastWaitForExistence(timeout: Self.timeout), "The sheet did not open on step 1")
        XCTAssertTrue(app.buttons["Ordner wählen"].exists, "The folder choice is missing")
        XCTAssertEqual(app.segmentedControls.count, 0, "The target choice is shown although the target is fixed")
        try Self.exportLayout(app, screen: "Notizen › Notion-Import")
        tapButton("Schließen")
        XCTAssertTrue(app.buttons["Aus Notion importieren"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The sheet did not close")
        XCTAssertFalse(app.staticTexts["1 · Export wählen"].exists, "The sheet is still open")
    }

    func testShowNoteInFolderFromSearchHit() {
        openNotes()
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Brain Dump")).firstMatch
        XCTAssertTrue(folder.fastWaitForExistence(timeout: Self.timeout))
        folder.tap()
        typeIn("Neue Notiz", text: "Ordner-Sprung Notiz")
        tapButton("Notiz sichern")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ordner-Sprung Notiz")).firstMatch
            .fastWaitForExistence(timeout: Self.timeout), "The note is not in the folder")
        app.navigationBars.buttons.firstMatch.tap()
        tab("Planen")
        openSearch(typing: "Ordner-Sprung Notiz")
        let hit = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Notiz, Ordner-Sprung Notiz")).firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: 20), "The search did not find the note")
        hit.press(forDuration: 1.0)
        let show = app.buttons["Im Ordner zeigen"].firstMatch
        XCTAssertTrue(show.fastWaitForExistence(timeout: Self.timeout), "The menu has no entry \"Im Ordner zeigen\"")
        show.tap()
        // The search closes and "Aufgaben" shows the list of the folder with the note.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ordner-Sprung Notiz")).firstMatch
            .fastWaitForExistence(timeout: Self.timeout), "The folder list with the note did not open")
        XCTAssertFalse(app.textFields["Suchen"].exists, "The search sheet is still open")
    }

    override var extraLaunchArguments: [String] {
        name.contains("RecordingBar") ? ["-TagwerkDemoVoice"] : []
    }

    func testRecordingBarShowsSendForNotes() {
        openNotes()
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Brain Dump")).firstMatch
        XCTAssertTrue(folder.fastWaitForExistence(timeout: Self.timeout))
        folder.tap()
        let microphone = app.buttons["Sprechen"].firstMatch
        XCTAssertTrue(microphone.fastWaitForExistence(timeout: Self.timeout))
        microphone.tap()
        let next = app.buttons["Weiter"].firstMatch
        if next.fastWaitForExistence(timeout: 2) { next.tap() }
        let discard = app.buttons["Aufnahme verwerfen"].firstMatch
        XCTAssertTrue(discard.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Aufnahme beenden"].exists)
        let send = app.buttons["Senden"].firstMatch
        XCTAssertTrue(send.exists)
        XCTAssertTrue(send.isEnabled)
        discard.tap()
        XCTAssertTrue(microphone.fastWaitForExistence(timeout: Self.timeout))
    }

    /// The assistant button of the notes: without the consent it shows the sheet first, "Einverstanden" opens the chat with its
    /// context line (#233; the chat runs on the demo transport, nothing is sent).
    func testNotesAssistantConsentThenChat() {
        openNotes()
        let assistant = app.buttons["Assistent"].firstMatch
        XCTAssertTrue(assistant.fastWaitForExistence(timeout: Self.timeout), "The notes overview has no assistant button")
        assistant.tap()
        XCTAssertTrue(app.staticTexts["Notizen mit ChatGPT"].fastWaitForExistence(timeout: Self.timeout), "The consent sheet did not show")
        tapButton("Einverstanden")
        let context = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Notizen · ohne")).firstMatch
        XCTAssertTrue(context.fastWaitForExistence(timeout: Self.timeout), "The notes chat did not open with its context line")
        XCTAssertTrue(context.label.contains("Tagebuch mit Gott"), "The context line does not name the private folders: \(context.label)")
    }
}
