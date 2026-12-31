import XCTest

/// Scanning, drawing and tables in the note editor. The document camera does not exist in the simulator, so the app is
/// started with `-TagwerkUITestScan 2`: "Dokument scannen" then delivers two test pages instead of opening the camera.
final class NoteInsertUITests: UITestCase {
    override var extraLaunchArguments: [String] { ["-TagwerkUITestScan", "2"] }

    /// Opens the demo note "Ideen Hausarbeit" and starts writing at its second line, so the bar above the keyboard shows.
    private func openDemoNoteForWriting(file: StaticString = #filePath, line: UInt = #line) {
        openNotes(file: file, line: line)
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Notizen, ")).firstMatch
        XCTAssertTrue(folder.fastWaitForExistence(timeout: Self.timeout), "The folder \"Notizen\" is missing", file: file, line: line)
        folder.tap()
        let note = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ideen Hausarbeit")).firstMatch
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout), "The demo note is missing", file: file, line: line)
        note.tap()
        let second = pageText("Gliederung überarbeiten")
        XCTAssertTrue(second.fastWaitForExistence(timeout: 3 * Self.timeout), "The page does not show the second line", file: file, line: line)
        second.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.NoteEditor.insertMenu].fastWaitForExistence(timeout: Self.timeout), "The bar above the keyboard did not show",
                      file: file, line: line)
    }

    /// An element of the rendered page (a link of the web view) whose label contains the text.
    private func pageElement(containing text: String) -> XCUIElement {
        app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func pageText(_ label: String) -> XCUIElement {
        app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private var editorText: String? { app.textViews.firstMatch.value as? String }

    func testScanInsertsPdfCardWithPreview() throws {
        openDemoNoteForWriting()
        app.buttons[AccessibilityID.NoteEditor.insertMenu].tap()
        tapButton("Dokument scannen")
        eventually("The reference of the scan is not in the text: \(editorText ?? "nil")") { editorText?.contains("](attachment:") == true }
        // The reference stands in its own line, below the line of the cursor.
        XCTAssertTrue(editorText?.contains("Gliederung überarbeiten\n[Scan ") == true, "The scan is not in its own line: \(editorText ?? "nil")")
        tapButton("Fertig")
        let card = pageElement(containing: "2 Seiten")
        XCTAssertTrue(card.fastWaitForExistence(timeout: 3 * Self.timeout), "The page shows no card for the scan")
        XCTAssertTrue(card.label.contains("Scan "), "The card does not show the name of the scan: \(card.label)")
        XCTAssertTrue(card.label.contains("PDF"), "The card does not name the file type: \(card.label)")
        try Self.exportLayout(app, screen: "Notizen › Scan")
    }

    // MARK: Drawing

    /// A stroke across the middle of the screen, on the canvas. The canvas takes a moment to accept touches after it opened, and
    /// a stroke drawn too early is lost (the drawing stays empty and nothing is inserted); "Rückgängig" turns on once a stroke
    /// has arrived, so the stroke is repeated until it did.
    private func drawStroke(file: StaticString = #filePath, line: UInt = #line) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.6))
        let undo = app.buttons["Rückgängig"]
        for _ in 0..<3 {
            start.press(forDuration: 0.1, thenDragTo: end)
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline {
                if undo.exists, undo.isEnabled { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
        }
        XCTFail("The stroke did not reach the canvas", file: file, line: line)
    }

    private func occurrences(of text: String, in string: String?) -> Int {
        (string ?? "").components(separatedBy: text).count - 1
    }

    /// Draws a stroke on a new canvas and puts the drawing into the note.
    private func insertDrawing() {
        app.buttons[AccessibilityID.NoteEditor.insertMenu].tap()
        tapButton("Zeichnung")
        let done = app.buttons[AccessibilityID.NoteEditor.drawingDone]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout), "The canvas did not open")
        drawStroke()
        done.tap()
        eventually("The reference of the drawing is not in the text: \(editorText ?? "nil")") { editorText?.contains("![Zeichnung](attachment:") == true }
    }

    func testDrawAndSeeDrawingInNote() throws {
        openDemoNoteForWriting()
        insertDrawing()
        XCTAssertTrue(editorText?.contains("Gliederung überarbeiten\n![Zeichnung](") == true, "The drawing is not in its own line: \(editorText ?? "nil")")
        tapButton("Fertig")
        let picture = app.webViews.images.firstMatch
        XCTAssertTrue(picture.fastWaitForExistence(timeout: 3 * Self.timeout), "The page shows no picture for the drawing")
        // The image element is registered by WebKit before the document has its final scroll offset.
        eventually("The drawing has no rendered area") { picture.isHittable && picture.frame.height > 44 }
        waitUntilScreenIsStable()
        picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.0)
        tapButton("Löschen")
        let undo = app.buttons["Rückgängig"].firstMatch
        eventually("The drawing is still visible or undo is out of reach") { !picture.exists && undo.isHittable }
        try Self.exportLayout(app, screen: "Notizen › Zeichnung gelöscht")
        undo.tap()
        XCTAssertTrue(picture.fastWaitForExistence(timeout: 3 * Self.timeout), "Undo did not restore the drawing")
    }

    func testEmptyDrawingInsertsNothing() {
        openDemoNoteForWriting()
        let before = editorText
        app.buttons[AccessibilityID.NoteEditor.insertMenu].tap()
        tapButton("Zeichnung")
        let done = app.buttons[AccessibilityID.NoteEditor.drawingDone]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout), "The canvas did not open")
        done.tap()
        eventually("The canvas did not close") { !done.exists }
        XCTAssertEqual(editorText, before, "An empty drawing changed the text")
    }

    func testEditDrawingKeepsSingleReference() throws {
        openDemoNoteForWriting()
        insertDrawing()
        tapButton("Fertig")
        let picture = app.webViews.images.firstMatch
        XCTAssertTrue(picture.fastWaitForExistence(timeout: 3 * Self.timeout), "The page shows no picture for the drawing")
        picture.tap()
        let edit = app.buttons[AccessibilityID.NoteEditor.drawingEdit]
        XCTAssertTrue(edit.fastWaitForExistence(timeout: Self.timeout), "A tap on the drawing did not open the viewer")
        try Self.exportLayout(app, screen: "Notizen › Zeichnung")
        edit.tap()
        let done = app.buttons[AccessibilityID.NoteEditor.drawingDone]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout), "\"Bearbeiten\" did not open the canvas")
        try Self.exportLayout(app, screen: "Notizen › Zeichnen")
        drawStroke()
        done.tap()
        eventually("The canvas did not close") { !done.exists }
        // Back in the viewer; "Fertig" closes it.
        tapButton("Fertig")
        app.buttons["Mehr"].firstMatch.tap()
        tapButton("Bearbeiten")
        XCTAssertTrue(app.textViews.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(occurrences(of: "attachment:", in: editorText), 1, "Editing the drawing changed the number of references: \(editorText ?? "nil")")
    }

    // MARK: Tables

    private func tableCell(_ offset: Int) -> XCUIElement {
        let id = AccessibilityID.NoteEditor.tableCell(row: offset / 3, column: offset % 3)
        return app.descendants(matching: .any)[id].firstMatch
    }

    /// Types into the cell fields of the table sheet, one after the other ("Weiter" moves on).
    private func fillCells(_ values: [String]) {
        for (offset, value) in values.enumerated() {
            let field = tableCell(offset)
            XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "The cell \(offset) is missing")
            field.tap()
            field.typeText(value)
        }
    }

    private func tapTableDone() {
        let done = app.buttons[AccessibilityID.NoteEditor.tableDone]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout), "The table sheet did not open")
        done.tap()
        eventually("The table sheet did not close") { !done.exists }
    }

    func testNewTableFromInsertMenu() throws {
        openDemoNoteForWriting()
        app.buttons[AccessibilityID.NoteEditor.insertMenu].tap()
        tapButton("Tabelle")
        XCTAssertTrue(app.buttons[AccessibilityID.NoteEditor.tableDone].fastWaitForExistence(timeout: Self.timeout), "The table sheet did not open")
        // A new table has three columns, a header row and two rows.
        let cells = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", AccessibilityID.NoteEditor.tableCellPrefix))
        XCTAssertEqual(cells.count, 9, "A new table does not have three columns and three rows")
        fillCells(["Firma", "Preis", "Termin", "Möbel-Taxi", "480 €"])
        XCTAssertTrue(app.buttons[AccessibilityID.NoteEditor.tableNext].isHittable)
        try Self.exportLayout(app, screen: "Notizen › Tabelle")
        app.buttons["table.rowOptions"].firstMatch.tap()
        tapButton("Zeile löschen")
        eventually("The row was not removed") { cells.count == 6 }
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout) && undo.isHittable)
        waitUntilScreenIsStable()
        let next = app.buttons[AccessibilityID.NoteEditor.tableNext].firstMatch
        let rows = app.buttons["table.rowOptions"].firstMatch
        XCTAssertTrue(next.isHittable && rows.isHittable && undo.isHittable)
        XCTAssertLessThanOrEqual(undo.frame.maxY, min(rows.frame.minY, next.frame.minY))
        try Self.exportLayout(app, screen: "Notizen › Tabellenzeile wiederherstellen")
        undo.tap()
        eventually("Undo lost the text of the removed row") {
            cells.count == 9 && self.tableCell(3).value as? String == "Möbel-Taxi"
        }
        tapTableDone()
        eventually("The table is not in the text: \(editorText ?? "nil")") { editorText?.contains("| Möbel-Taxi ") == true }
        // The columns are padded and a blank line separates the table from the next line.
        XCTAssertTrue(editorText?.contains("| Firma      | Preis | Termin |") == true, "The table is not written aligned: \(editorText ?? "nil")")
        XCTAssertTrue(editorText?.contains("|\n\nZwei weitere Quellen suchen") == true, "No blank line behind the table: \(editorText ?? "nil")")
    }

    func testUntouchedTableClosesWithoutConfirmation() {
        openDemoNoteForWriting()
        let before = editorText
        app.buttons[AccessibilityID.NoteEditor.insertMenu].tap()
        tapButton("Tabelle")
        let done = app.buttons[AccessibilityID.NoteEditor.tableDone]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Abbrechen")
        eventually("The untouched table did not close") { !done.exists }
        XCTAssertEqual(editorText, before)
    }

    func testRestoredTableClosesWithoutConfirmation() {
        openRenderedTable(columns: 3)
        let done = app.buttons[AccessibilityID.NoteEditor.tableDone]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(tableCell(6).exists, "The fixture must start with one body row")
        tapButton("Zeile hinzufügen")
        XCTAssertTrue(tableCell(6).fastWaitForExistence(timeout: Self.timeout))
        let bar = app.navigationBars["Tabelle"]
        let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)))
        waitUntilScreenIsStable()
        XCTAssertTrue(done.isHittable)
        tapButton("Abbrechen")
        tapButton("Weiter bearbeiten")
        XCTAssertTrue(tableCell(6).exists)
        app.buttons["table.rowOptions"].firstMatch.tap()
        tapButton("Zeile löschen")
        eventually("The added row was not removed") { !self.tableCell(6).exists }
        tapButton("Abbrechen")
        eventually("The restored table did not close") { !done.exists }
        XCTAssertTrue(pageText("a").fastWaitForExistence(timeout: Self.timeout))
    }

    func testCancelTableLeavesTheNoteAsItIs() {
        openDemoNoteForWriting()
        let before = editorText
        app.buttons[AccessibilityID.NoteEditor.insertMenu].tap()
        tapButton("Tabelle")
        XCTAssertTrue(app.buttons[AccessibilityID.NoteEditor.tableDone].fastWaitForExistence(timeout: Self.timeout))
        fillCells(["Firma"])
        tapButton("Abbrechen")
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(tableCell(0).value as? String, "Firma")
        tapButton("Abbrechen")
        tapButton("Verwerfen")
        eventually("The sheet did not close") { !self.app.buttons[AccessibilityID.NoteEditor.tableDone].exists }
        XCTAssertEqual(editorText, before, "A cancelled table changed the text")
    }

    func testMovingTableColumnKeepsTheCellFocusedAndSupportsUndo() {
        openDemoNoteForWriting()
        app.buttons[AccessibilityID.NoteEditor.insertMenu].tap()
        tapButton("Tabelle")
        XCTAssertTrue(app.buttons[AccessibilityID.NoteEditor.tableDone].fastWaitForExistence(timeout: Self.timeout))
        fillCells(["A", "B", "C", "eins", "zwei"])
        tableCell(6).tap()

        let columns = app.buttons["table.columnOptions"].firstMatch
        columns.tap()
        tapButton("Spalte nach rechts verschieben")
        eventually("The header and body cell did not move together") {
            self.tableCell(1).value as? String == "A" && self.tableCell(4).value as? String == "eins"
        }
        waitUntilScreenIsStable()
        app.typeText("drei")
        eventually("Typing did not reach the moved cell") { self.tableCell(7).value as? String == "drei" }

        tapButton("Rückgängig")
        eventually("Undo lost the edit made after the move") { self.tableCell(6).value as? String == "drei" }
        columns.tap()
        tapButton("Spalte nach rechts verschieben")
        tapTableDone()
        eventually("The new column order was not written to the note") {
            self.editorText?.contains("| B    | A    | C   |") == true
                && self.editorText?.contains("| zwei | eins |     |") == true
        }
    }

    func testEditTableFromView_writesBackAligned() {
        openDemoNoteForWriting()
        app.buttons[AccessibilityID.NoteEditor.insertMenu].tap()
        tapButton("Tabelle")
        XCTAssertTrue(app.buttons[AccessibilityID.NoteEditor.tableDone].fastWaitForExistence(timeout: Self.timeout))
        fillCells(["A", "B", "C", "eins"])
        tapTableDone()
        tapButton("Fertig")
        // A tap on a cell of the rendered table opens the sheet with its values.
        let cell = pageText("eins")
        XCTAssertTrue(cell.fastWaitForExistence(timeout: 3 * Self.timeout), "The page shows no table cell")
        cell.tap()
        let done = app.buttons[AccessibilityID.NoteEditor.tableDone]
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout), "A tap on the table did not open the editor")
        let field = tableCell(3)
        XCTAssertEqual(field.value as? String, "eins", "The sheet shows another cell")
        // Tap on the trailing side of the text, otherwise the insertion point can precede "eins".
        waitUntilScreenIsStable()
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        field.typeText(" und mehr")
        eventually("The text was not appended to the cell") { field.value as? String == "eins und mehr" }
        done.tap()
        eventually("The sheet did not close") { !done.exists }
        app.buttons["Mehr"].firstMatch.tap()
        tapButton("Bearbeiten")
        XCTAssertTrue(app.textViews.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(editorText?.contains("| eins und mehr |") == true, "The change is not written back: \(editorText ?? "nil")")
        // The rest of the note is as it was.
        XCTAssertTrue(editorText?.hasPrefix("Ideen Hausarbeit\nGliederung überarbeiten\n\n| A ") == true, "The text before the table changed: \(editorText ?? "nil")")
        XCTAssertTrue(editorText?.hasSuffix("|\n\nZwei weitere Quellen suchen") == true, "The text behind the table changed: \(editorText ?? "nil")")
    }

    func testTableButtonAppearsInsideTable() {
        openDemoNoteForWriting()
        XCTAssertFalse(app.buttons[AccessibilityID.NoteEditor.tableButton].exists, "The table button shows outside a table")
        app.buttons[AccessibilityID.NoteEditor.insertMenu].tap()
        tapButton("Tabelle")
        XCTAssertTrue(app.buttons[AccessibilityID.NoteEditor.tableDone].fastWaitForExistence(timeout: Self.timeout))
        tapTableDone()
        eventually("The table is not in the text") { editorText?.contains("| --- ") == true }
        // The cursor stands in the blank line behind the table: outside. One delete takes it back into the last row.
        XCTAssertFalse(app.buttons[AccessibilityID.NoteEditor.tableButton].exists, "The table button shows behind the table")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(app.buttons[AccessibilityID.NoteEditor.tableButton].fastWaitForExistence(timeout: Self.timeout), "The table button does not show inside the table")
        app.buttons[AccessibilityID.NoteEditor.tableButton].tap()
        XCTAssertTrue(app.buttons[AccessibilityID.NoteEditor.tableDone].fastWaitForExistence(timeout: Self.timeout), "The table button did not open the sheet")
    }

    private func openRenderedTable(columns: Int) {
        openDemoNoteForWriting()
        let header = (1...columns).map { String($0) }.joined(separator: "|")
        let separator = String(repeating: "-|", count: columns)
        let row = "a|" + String(repeating: "b|", count: columns - 1)
        app.typeText("\n\n|\(header)|\n|\(separator)\n|\(row)\n\n")
        tapButton("Fertig")
        let cell = pageText("a")
        XCTAssertTrue(cell.fastWaitForExistence(timeout: 3 * Self.timeout), "The page shows no table cell")
        cell.tap()
    }

    func testSixteenColumnsOpenInGridWithoutAddingAnotherColumn() {
        openRenderedTable(columns: 16)
        XCTAssertTrue(app.buttons[AccessibilityID.NoteEditor.tableDone].fastWaitForExistence(timeout: Self.timeout))
        let addColumn = app.buttons["Spalte hinzufügen"]
        XCTAssertTrue(addColumn.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(addColumn.isEnabled)
    }

    func testWideTableShowsHint() {
        openRenderedTable(columns: 17)
        XCTAssertTrue(app.staticTexts["Diese Tabelle hat mehr als 16 Spalten. Bearbeite sie im Text."].fastWaitForExistence(timeout: Self.timeout),
                      "A table with seventeen columns showed no hint")
        XCTAssertFalse(app.buttons[AccessibilityID.NoteEditor.tableDone].exists, "A table with seventeen columns opened the sheet")
        tapButton("Im Text bearbeiten")
        XCTAssertTrue(app.buttons["Fertig"].fastWaitForExistence(timeout: Self.timeout), "\"Im Text bearbeiten\" did not start writing")
        eventually("The text editor lost the last columns") { editorText?.contains("|15|16|17|") == true }
    }
}
