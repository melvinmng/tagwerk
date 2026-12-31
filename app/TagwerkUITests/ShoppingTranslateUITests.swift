import XCTest

/// SPC1a–SPC3a and SPC8b: switching the language of the shopping list offers to translate the open items with ChatGPT; preview,
/// apply and undo. The flows run offline with the demo session (`-TagwerkDemoAI`), whose scripted answer translates a few
/// names (see `DemoAITransport.shoppingTranslationAnswer`).
final class ShoppingTranslateUITests: UITestCase {
    override var extraLaunchArguments: [String] { ["-TagwerkDemoAI"] }

    private func addItem(_ name: String) {
        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText(name + "\n")
        waitFor("\(name), nicht erledigt")
    }

    private func openTranslationPreview() {
        tapButton("Mit ChatGPT übersetzen")
        XCTAssertTrue(app.navigationBars["Mit ChatGPT übersetzen"].fastWaitForExistence(timeout: Self.timeout), "The consent sheet did not open")
        tapButton("Einverstanden und übersetzen")
        XCTAssertTrue(app.navigationBars["Übersetzung"].fastWaitForExistence(timeout: Self.timeout), "The preview did not open")
    }

    private func editName(for item: String, to name: String) {
        tapButton("Neuen Namen für „\(item)“ eingeben")
        let alert = app.alerts["Neuer Name"]
        replaceText(of: alert.textFields.firstMatch, with: name)
        alert.buttons["Übernehmen"].tap()
        waitUntilGone(alert)
    }

    private func waitForExplanation(_ reason: String) {
        let explained = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", reason)).firstMatch
        XCTAssertTrue(explained.fastWaitForExistence(timeout: Self.timeout), "Missing explanation: \(reason)")
    }

    func testTranslateOffer_previewApplyUndo() throws {
        openShoppingList()
        addItem("Milch")
        addItem("Brot")

        // The language mark switches the list to English; the card offers to translate the two open items.
        tapButton("Sprache der Einkaufsliste Deutsch, auf Englisch wechseln")
        waitFor("Einkaufsliste jetzt auf Englisch")
        try Self.exportLayout(app, screen: "Einkaufsliste › Sprachwechsel")
        // The consent of sorting did not cover translating yet: its sheet names translating.
        openTranslationPreview()
        waitFor("Milch wird Milk, ausgewählt")
        try Self.exportLayout(app, screen: "Einkaufsliste › Übersetzung")
        tapButton("Übernehmen")

        waitFor("Milk, nicht erledigt")
        waitFor("Bread, nicht erledigt")
        tapButton("Rückgängig")
        waitFor("Milch, nicht erledigt")
        waitFor("Brot, nicht erledigt")
        // The old language is the settled one again: the card is back.
        waitFor("Einkaufsliste jetzt auf Englisch")
    }

    func testUndoAfterChangingCapitalization_reportsPartialRestoration() {
        openShoppingList()
        addItem("Milch")
        addItem("Brot")
        tapButton("Sprache der Einkaufsliste Deutsch, auf Englisch wechseln")
        openTranslationPreview()
        tapButton("Übernehmen")

        let bread = waitFor("Bread, nicht erledigt")
        waitFor("Milk, nicht erledigt")
        bread.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        let editor = app.navigationBars["Artikel"]
        XCTAssertTrue(editor.waitForExistence(timeout: Self.timeout))
        replaceText(of: app.textFields["Name"], with: "BREAD")
        tapButton("Sichern")
        waitUntilGone(editor)
        waitFor("BREAD, nicht erledigt")
        tapButton("Rückgängig")

        waitFor("Milch, nicht erledigt")
        waitFor("BREAD, nicht erledigt")
        waitForExplanation("1 zurückgesetzt, 1 übersprungen, 0 fehlgeschlagen.")
        waitFor("Einkaufsliste jetzt auf Englisch")
    }

    func testManualRename_canResolveBothConflictsAndApplyOnlySelectedChanges() {
        openShoppingList()
        addItem("Milch")
        addItem("Brot")
        addItem("Eier")
        addItem("Eggs")

        tapButton("Sprache der Einkaufsliste Deutsch, auf Englisch wechseln")
        openTranslationPreview()

        waitForExplanation("„Eggs“ steht bereits auf der Einkaufsliste.")
        XCTAssertFalse(app.buttons["Neuen Namen für „Eier“ eingeben"].exists)

        editName(for: "Milch", to: "Brot")
        waitForExplanation("„Brot“ steht bereits auf der Einkaufsliste.")
        editName(for: "Milch", to: "Bread")
        waitForExplanation("„Bread“ ist bereits für einen anderen Artikel vorgeschlagen.")
        tapButton("Brot wird Bread, ausgewählt")
        let apply = app.buttons["Übernehmen"].firstMatch
        XCTAssertTrue(apply.exists)
        XCTAssertFalse(apply.isEnabled)

        editName(for: "Milch", to: "Oat milk")
        waitFor("Milch wird Oat milk, ausgewählt")
        apply.tap()

        waitFor("Oat milk, nicht erledigt")
        waitFor("Brot, nicht erledigt")
        waitFor("Eier, nicht erledigt")
    }

    /// The section headers of the built-in categories follow the language of the list, not the app language.
    func testSectionHeaders_followTheShoppingListLanguage() {
        openShoppingList()
        addItem("Milch")
        waitFor("Kühlregal")

        tapButton("Sprache der Einkaufsliste Deutsch, auf Englisch wechseln")
        tapButton("So lassen")
        waitFor("Dairy & Chilled")

        tapButton("Sprache der Einkaufsliste Englisch, auf Deutsch wechseln")
        tapButton("So lassen")
        waitFor("Kühlregal")
    }

    func testTranslateOffer_keepAsIs_hidesTheCard() {
        openShoppingList()
        addItem("Milch")

        tapButton("Sprache der Einkaufsliste Deutsch, auf Englisch wechseln")
        let title = waitFor("Einkaufsliste jetzt auf Englisch")
        tapButton("So lassen")
        waitUntilGone(title)
        XCTAssertTrue(app.descendants(matching: .any)["Milch, nicht erledigt"].firstMatch.exists, "\"So lassen\" must not rename anything")

        // English is the settled language now: the card returns only with the next switch.
        tapButton("Sprache der Einkaufsliste Englisch, auf Deutsch wechseln")
        waitFor("Einkaufsliste jetzt auf Deutsch")
    }
}
