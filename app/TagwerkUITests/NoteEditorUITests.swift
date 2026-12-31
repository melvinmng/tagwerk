import XCTest

/// The note editor: the rendered page shows, a tap on its text writes at that line, "Fertig" shows the page again.
final class NoteEditorUITests: UITestCase {
    private static let demoText = "Ideen Hausarbeit\nGliederung überarbeiten\nZwei weitere Quellen suchen"

    /// Opens the demo note "Ideen Hausarbeit" (three lines) from the list of all standard notes; it opens as a page.
    private func openDemoNote(file: StaticString = #filePath, line: UInt = #line) {
        openNotes(file: file, line: line)
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Notizen, ")).firstMatch
        XCTAssertTrue(folder.fastWaitForExistence(timeout: Self.timeout), "The folder \"Notizen\" is missing", file: file, line: line)
        folder.tap()
        let note = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ideen Hausarbeit")).firstMatch
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout), "The demo note is missing", file: file, line: line)
        note.tap()
        XCTAssertTrue(app.buttons["Mehr"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The note did not open", file: file, line: line)
    }

    /// An element of the rendered page (a link of the web view) with this label.
    private func pageText(_ label: String) -> XCUIElement {
        app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private var editorText: String? { app.textViews.firstMatch.value as? String }

    func testTapOnLineOpensEditorThere() throws {
        openDemoNote()
        let second = pageText("Gliederung überarbeiten")
        XCTAssertTrue(second.fastWaitForExistence(timeout: 3 * Self.timeout), "The page does not show the second line")
        XCTAssertFalse(app.buttons["Fertig"].exists, "The page is already in the writing mode")
        try Self.exportLayout(app, screen: "Notizen › Leseansicht")
        second.tap()
        XCTAssertTrue(app.buttons["Fertig"].fastWaitForExistence(timeout: Self.timeout), "A tap on the text did not start writing")
        XCTAssertTrue(app.keyboards.firstMatch.fastWaitForExistence(timeout: Self.timeout), "The keyboard did not come up")
        try Self.exportLayout(app, screen: "Notizen › Schreiben")
        app.typeText("X")
        let expected = "Ideen Hausarbeit\nGliederung überarbeitenX\nZwei weitere Quellen suchen"
        eventually("The X is not at the end of the tapped line: \(editorText ?? "nil")") { editorText == expected }
    }

    func testTapOnCheckboxTogglesAndStaysInView() {
        openNotes()
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Brain Dump")).firstMatch
        XCTAssertTrue(folder.fastWaitForExistence(timeout: Self.timeout))
        folder.tap()
        typeIn("Neue Notiz", text: "- [ ] Milch kaufen")
        tapButton("Notiz sichern")
        let note = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Milch kaufen")).firstMatch
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout), "The note is not in the folder")
        note.tap()
        let box = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "elementType == %d", XCUIElement.ElementType.switch.rawValue)).firstMatch
        XCTAssertTrue(box.fastWaitForExistence(timeout: 3 * Self.timeout), "The page shows no checkbox")
        XCTAssertEqual(box.value as? String, "0")
        box.tap()
        eventually("The checkbox did not flip") {
            let flipped = self.app.webViews.descendants(matching: .any).matching(NSPredicate(format: "elementType == %d", XCUIElement.ElementType.switch.rawValue)).firstMatch
            return flipped.exists && flipped.value as? String == "1"
        }
        XCTAssertFalse(app.buttons["Fertig"].exists, "A tap on the checkbox started writing")
    }

    func testFreeNoteCheckboxRequiresConfirmationAndMarksOnlyAfterCreation() {
        openNotes()
        tapButton("Neue Notiz in Brain Dump")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
        editor.tap()
        XCTAssertTrue(app.keyboards.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        let original = "Reiseplanung\n- [ ] Koffer packen\n- [ ] Zug buchen"
        editor.typeText(original)
        eventually("The checklist did not reach the editor") { self.editorText == original }
        tapButton("Fertig")

        let line = pageText("Zug buchen")
        // WebKit selects words on a long press on text. Use the checkbox of the second line.
        let box = app.webViews.descendants(matching: .any)
            .matching(NSPredicate(format: "elementType == %d", XCUIElement.ElementType.switch.rawValue))
            .element(boundBy: 1)
        let marker = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "→ Aufgabe")).firstMatch
        let title = app.descendants(matching: .any)[AccessibilityID.Tasks.sharedTitle].firstMatch
        func openTaskSheet() {
            XCTAssertTrue(line.fastWaitForExistence(timeout: 3 * Self.timeout))
            XCTAssertTrue(box.fastWaitForExistence(timeout: Self.timeout))
            let row = line.frame
            XCTAssertTrue((row.minY...row.maxY).contains(box.frame.midY))
            box.press(forDuration: 1)
            let action = app.buttons["Als Aufgabe anlegen"].firstMatch
            // A press during the first paint can focus the checkbox without opening its menu.
            if !action.fastWaitForExistence(timeout: Self.timeout) { box.press(forDuration: 1) }
            XCTAssertTrue(action.fastWaitForExistence(timeout: Self.timeout))
            action.tap()
            waitFor("Nur der Text dieser Zeile wird als Aufgabentitel übernommen. Du kannst ihn vor dem Speichern ändern.")
            XCTAssertFalse(title.exists)
            tapButton("Weiter")
            XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
            XCTAssertEqual(title.value as? String, "Zug buchen")
        }

        openTaskSheet()
        tapButton("Abbrechen")
        waitUntilGone(title)
        XCTAssertTrue(line.fastWaitForExistence(timeout: 3 * Self.timeout))
        XCTAssertFalse(marker.exists)

        openTaskSheet()
        tapButton("Hinzufügen")
        waitUntilGone(title)
        XCTAssertTrue(marker.fastWaitForExistence(timeout: 3 * Self.timeout))
        tapButton("Mehr")
        tapButton("Bearbeiten")
        eventually("Only the selected line should be marked") {
            self.editorText == original + " → Aufgabe"
        }
    }

    /// A tap on the empty area below the text is no link: the page reports the fraction of its height and the editor opens
    /// at the nearest line (stage B of the line mapping).
    func testTapBelowTheTextWritesAtTheEnd() {
        openDemoNote()
        XCTAssertTrue(pageText("Gliederung überarbeiten").fastWaitForExistence(timeout: 3 * Self.timeout))
        app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92)).tap()
        XCTAssertTrue(app.buttons["Fertig"].fastWaitForExistence(timeout: Self.timeout), "A tap below the text did not start writing")
        XCTAssertTrue(app.keyboards.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        app.typeText("X")
        eventually("The X is not at the end of the text: \(editorText ?? "nil")") { editorText == Self.demoText + "X" }
    }

    func testDoneReturnsToView() {
        openDemoNote()
        let second = pageText("Gliederung überarbeiten")
        XCTAssertTrue(second.fastWaitForExistence(timeout: 3 * Self.timeout))
        second.tap()
        let done = app.buttons["Fertig"]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout))
        done.tap()
        XCTAssertTrue(pageText("Gliederung überarbeiten").fastWaitForExistence(timeout: 3 * Self.timeout), "The page is not back")
        XCTAssertFalse(app.buttons["Fertig"].exists)
        XCTAssertFalse(app.textViews.firstMatch.exists, "The text field is still there")
    }

    func testEmptyNoteOpensForWriting() {
        openNotes()
        let recipes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Rezepte")).firstMatch
        XCTAssertTrue(recipes.fastWaitForExistence(timeout: Self.timeout), "The folder \"Rezepte\" is missing")
        recipes.tap()
        // A new recipe is the untouched template: it opens for writing.
        tapButton("Neues Rezept")
        XCTAssertTrue(app.buttons["Fertig"].fastWaitForExistence(timeout: Self.timeout), "The untouched note did not open for writing")
        XCTAssertTrue(app.textViews.firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testEditFromMenu() {
        openDemoNote()
        XCTAssertFalse(app.buttons["Fertig"].exists)
        app.buttons["Mehr"].firstMatch.tap()
        tapButton("Bearbeiten")
        XCTAssertTrue(app.buttons["Fertig"].fastWaitForExistence(timeout: Self.timeout), "The menu entry did not start writing")
        XCTAssertEqual(editorText, Self.demoText, "The text field shows another text")
    }

    func testMoveOpenNoteKeepsLatestEditAndCancelKeepsFolder() {
        openDemoNote()
        let picker = app.navigationBars["Bewegen nach"]
        tapButton("Mehr")
        tapButton("Bearbeiten")
        XCTAssertTrue(app.keyboards.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        let newLine = "Letzte Eingabe"
        app.typeText("\n" + newLine)
        tapButton("Mehr")
        tapButton("Bewegen")
        XCTAssertTrue(picker.fastWaitForExistence(timeout: Self.timeout))
        let destination = app.buttons["Brain Dump"].firstMatch
        scrollTo(destination)
        destination.tap()
        XCTAssertTrue(picker.fastWaitForNonExistence(timeout: Self.timeout))
        XCTAssertEqual(editorText, Self.demoText + "\n" + newLine, "Moving lost the latest edit")

        tapButton("Fertig")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Notizen"].fastWaitForExistence(timeout: Self.timeout))
        let note = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ideen Hausarbeit")).firstMatch
        XCTAssertFalse(note.exists, "The moved note still appears in the source folder")
        app.navigationBars.buttons.firstMatch.tap()
        let folder = app.buttons["Brain Dump, 1"].firstMatch
        scrollTo(folder)
        folder.tap()
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout), "The note is missing from the destination")
        note.tap()
        XCTAssertTrue(pageText(newLine).fastWaitForExistence(timeout: 3 * Self.timeout), "The latest edit was not saved")

        tapButton("Mehr")
        tapButton("Bewegen")
        XCTAssertTrue(picker.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Abbrechen")
        XCTAssertTrue(picker.fastWaitForNonExistence(timeout: Self.timeout))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout), "Cancel removed the note from its folder")
    }

    func testJournalEntryHasNoMoveAction() {
        openNotes()
        let journal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tagebuch mit Gott")).firstMatch
        scrollTo(journal)
        journal.tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ruhig und dankbar")).firstMatch
        XCTAssertTrue(entry.fastWaitForExistence(timeout: Self.timeout))
        entry.tap()
        tapButton("Mehr")
        XCTAssertTrue(app.buttons["Text teilen"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["Bewegen"].exists)
    }

    func testCheckboxButtonInsertsCheckbox() {
        openDemoNote()
        let second = pageText("Gliederung überarbeiten")
        XCTAssertTrue(second.fastWaitForExistence(timeout: 3 * Self.timeout))
        second.tap()
        // The bar above the keyboard turns the line of the cursor into a checkbox line.
        let checkbox = app.buttons["Checkbox"]
        XCTAssertTrue(checkbox.fastWaitForExistence(timeout: Self.timeout), "The formatting bar did not show")
        XCTAssertTrue(app.buttons["Überschrift"].exists && app.buttons["Fettschrift"].exists && app.buttons["Kursiv"].exists && app.buttons["Liste"].exists)
        checkbox.tap()
        let expected = "Ideen Hausarbeit\n- [ ] Gliederung überarbeiten\nZwei weitere Quellen suchen"
        eventually("The line is not a checkbox line: \(editorText ?? "nil")") { editorText == expected }
        // The keyboard stays open for the next action.
        XCTAssertTrue(app.keyboards.firstMatch.exists, "A tap on the bar closed the keyboard")
        app.buttons["Fettschrift"].tap()
        eventually("Bold did not insert its markers: \(editorText ?? "nil")") { editorText == "Ideen Hausarbeit\n- [ ] Gliederung überarbeiten****\nZwei weitere Quellen suchen" }
        app.buttons["Tastatur ausblenden"].tap()
        eventually("The keyboard did not close") { !self.app.keyboards.firstMatch.exists }
        XCTAssertTrue(app.buttons["Fertig"].exists, "Hiding the keyboard left the writing mode")
    }
}
