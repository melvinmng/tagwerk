import UIKit
import XCTest

final class ShoppingUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        // The recipe source picker requires a signed-in session. Use the offline fixture for this flow only.
        name.contains("testRecipeNoteSearchFiltersBothPickersAndKeepsTheSelection") ? ["-TagwerkDemoAI"] : []
    }

    func testSharePreviewShowsOnlyOpenItemsAndCancelsWithoutChanges() {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText("Brot\n")
        let bread = waitFor("Brot, nicht erledigt")
        bread.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).tap()
        waitUntilGone(bread)

        // Add the uncategorized item first. The list still shows it last.
        field.tap()
        field.typeText("Sonderartikel\n")
        waitFor("Sonderartikel, nicht erledigt")
        field.tap()
        field.typeText("2 l Milch\n")
        waitFor("Milch, 2 l, nicht erledigt")
        tapButton("Mehr")
        let share = menuEntry("Offene Artikel teilen")
        XCTAssertTrue(share.fastWaitForExistence(timeout: Self.timeout))
        share.tap()

        let preview = app.staticTexts["shopping.sharePreview"].firstMatch
        XCTAssertTrue(preview.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(preview.label.split(whereSeparator: \.isWhitespace).joined(separator: " "),
                       "Kühlregal • 2 l Milch Sonstiges • Sonderartikel")
        // Stop at the native share button. Never choose a destination in a test.
        XCTAssertTrue(onScreen(label: "Teilen").isEnabled)
        tapButton("Abbrechen")
        waitUntilGone(preview)
        waitFor("Milch, 2 l, nicht erledigt")
        waitFor("Sonderartikel, nicht erledigt")
    }

    func testSearchCanCheckOffAndReopenAMatchingItem() {
        openShoppingList()
        let input = app.textFields["Artikel hinzufügen"]
        for name in ["Milch", "Brot"] {
            input.tap()
            input.typeText("\(name)\n")
            XCTAssertTrue(app.descendants(matching: .any)["\(name), nicht erledigt"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        }

        let search = adaptiveListSearchField
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("ILCH")

        let open = app.descendants(matching: .any)["Milch, nicht erledigt"].firstMatch
        let completed = app.descendants(matching: .any)["Milch, erledigt"].firstMatch
        waitUntilGone(app.descendants(matching: .any)["Brot, nicht erledigt"].firstMatch)
        XCTAssertTrue(open.fastWaitForExistence(timeout: Self.timeout))
        open.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).tap()
        waitUntilGone(open)
        XCTAssertTrue(completed.fastWaitForExistence(timeout: Self.timeout), "Completed matches must appear without expanding a section")

        completed.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).tap()
        waitUntilGone(completed)
        XCTAssertTrue(open.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(search.value as? String, "ILCH")
    }

    func testClearingSearchRestoresTheGroupedList() {
        openShoppingList()
        let input = app.textFields["Artikel hinzufügen"]
        input.tap()
        input.typeText("Milch\n")
        let category = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Kühlregal")).firstMatch
        XCTAssertTrue(category.fastWaitForExistence(timeout: Self.timeout))

        let search = adaptiveListSearchField
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("Zitronensorbet")
        let noMatches = app.staticTexts["Keine Artikel gefunden"].firstMatch
        XCTAssertTrue(noMatches.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(category.exists)
        XCTAssertTrue(input.exists)
        XCTAssertFalse(app.buttons["Mehr"].firstMatch.exists, "Whole-list actions must be out of the filtered view")

        let clear = search.buttons.matching(NSPredicate(format: "label IN %@", ["Text löschen", "Clear text"])).firstMatch
        XCTAssertTrue(clear.fastWaitForExistence(timeout: Self.timeout))
        clear.tap()
        waitUntilGone(noMatches)
        XCTAssertTrue(category.fastWaitForExistence(timeout: Self.timeout))
    }

    func testDeletingFromTheEditorOffersTheSameUndoAsTheList() throws {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText("Milch\n")
        let row = app.descendants(matching: .any)["Milch, nicht erledigt"].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Artikel"].fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "Einkaufsliste › Artikel", for: [.textClipped])
        let delete = app.buttons["Löschen"].firstMatch
        scrollTo(delete)
        delete.tap()
        waitUntilGone(app.navigationBars["Artikel"])
        waitUntilGone(row)
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(undo.isHittable)
        XCTAssertLessThanOrEqual(undo.frame.maxY, field.frame.minY + 1)
        undo.tap()
        waitUntilGone(undo)
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
    }

    func testItemEditorProtectsDraftFromSwipeAndAsksBeforeDiscarding() {
        let row = openItemEditorForMilk()
        let editor = app.navigationBars["Artikel"]
        let nameField = app.textFields["Name"]
        replaceText(of: nameField, with: "Hafermilch")

        let dragStart = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let dragEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
        dragStart.press(forDuration: 0.05, thenDragTo: dragEnd)
        XCTAssertTrue(editor.exists)
        tapButton("Abbrechen")
        waitFor("Artikeländerungen verwerfen?")
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(nameField.value as? String, "Hafermilch")

        tapButton("Abbrechen")
        tapButton("Verwerfen")
        waitUntilGone(editor)
        XCTAssertTrue(row.exists)
    }

    func testItemEditorClosesWithoutPromptAfterRevertingDraft() {
        let row = openItemEditorForMilk()
        let editor = app.navigationBars["Artikel"]
        let nameField = app.textFields["Name"]
        replaceText(of: nameField, with: "Hafermilch")
        replaceText(of: nameField, with: "Milch")

        tapButton("Abbrechen")
        waitUntilGone(editor)
        XCTAssertTrue(row.exists)
    }

    private func openItemEditorForMilk() -> XCUIElement {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText("Milch\n")
        let row = waitFor("Milch, nicht erledigt")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Artikel"].fastWaitForExistence(timeout: Self.timeout))
        return row
    }

    func testFullSwipeRemovesAndUndoRestoresTheShoppingItem() {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText("Milch\n")
        let row = app.descendants(matching: .any)["Milch, nicht erledigt"].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        fullSwipeLeft(row)
        waitUntilGone(row)
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(undo.isHittable)
        XCTAssertLessThanOrEqual(undo.frame.maxY, field.frame.minY + 1)
        undo.tap()
        waitUntilGone(undo)
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(row.isHittable)
    }

    func testOneTapAddsLongCommaInputAfterChipRemoval() {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        let add = app.buttons["shopping.add"].firstMatch
        let first = (1...25).map { "A\($0)" }.joined(separator: ",")
        field.tap()
        field.typeText("2 Eier," + first + ",1 l Milch,3 kg Reis")
        let chip = app.buttons["＋ 2 Eier"].firstMatch
        XCTAssertTrue(chip.fastWaitForExistence(timeout: Self.timeout))
        chip.tap()
        eventually("Removing a chip must update the editable draft") {
            (field.value as? String)?.hasPrefix("A1, A2, ") == true && add.isEnabled
        }
        add.tap()
        eventually("One submission must clear all successful lines") {
            !add.isEnabled && (field.value as? String ?? "").isEmpty
        }
        verifyShoppingPreview(count: 27, containing: ["A1", "A25", "1 l Milch", "3 kg Reis"])
    }

    func testPasteMultilineShoppingList() {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        let lines = (1...26).map { "Ware \($0)" } + ["1,5 kg Mehl", "2 Dosen Tomaten"]
        UIPasteboard.general.string = lines.joined(separator: "\n")
        field.tap()
        field.press(forDuration: 1)
        let paste = app.menuItems.matching(NSPredicate(format: "label IN %@", ["Einsetzen", "Einfügen", "Paste"])).firstMatch
        XCTAssertTrue(paste.fastWaitForExistence(timeout: Self.timeout))
        paste.tap()
        eventually("Paste lost a line boundary") { field.value as? String == lines.joined(separator: "; ") }
        app.buttons["shopping.add"].firstMatch.tap()
        waitFor("28 hinzugefügt")
        verifyShoppingPreview(count: 28, containing: ["1,5 kg Mehl", "2 Dosen Tomaten"])
    }

    func testAddSortAndCheckOffItem() {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        let add = app.buttons["shopping.add"].firstMatch
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(add.isEnabled)
        field.tap()
        let fieldWidth = field.frame.width
        field.typeText("Milch")
        eventually("Add stays disabled for a valid item") { add.isEnabled && add.isHittable }
        XCTAssertEqual(field.frame.width, fieldWidth, accuracy: 1)
        add.tap()
        eventually("Add must remain visible and disabled after saving") { add.exists && !add.isEnabled }

        // The offline dictionary files the item under its category (the built-in category of milk is "Kühlregal").
        let row = app.descendants(matching: .any)["Milch, nicht erledigt"].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "Milch was not added")
        let header = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Kühlregal")).firstMatch
        XCTAssertTrue(header.fastWaitForExistence(timeout: Self.timeout), "Milch is not in the category Kühlregal")
        XCTAssertLessThan(header.frame.minY, row.frame.minY, "The category header must be above the item")

        XCTAssertLessThanOrEqual(row.frame.maxY, field.frame.minY)
        // The check circle sits at the leading edge of the row.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).tap()
        waitUntilGone(row)
        let completed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Erledigt")).firstMatch
        XCTAssertTrue(completed.fastWaitForExistence(timeout: Self.timeout), "The section Erledigt is missing")
        completed.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Milch, erledigt"].firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "Milch is not in the completed section")
    }

    /// Ticking an item off offers "Rückgängig" in the central capsule above the input bar, like ticking off a task; the button opens the
    /// item again in its section. The UI test mode keeps the capsule on screen (no five-second timer), so the tap does not race the time.
    func testCheckingOffAnItemOffersUndoAndBringsItBack() {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText("Milch\n")
        let row = app.descendants(matching: .any)["Milch, nicht erledigt"].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "Milch was not added")

        row.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).tap()
        waitUntilGone(row)
        let undo = app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")).firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout), "No capsule with \"Rückgängig\" after ticking off an item")
        XCTAssertTrue(undo.isHittable, "The capsule is hidden")
        XCTAssertLessThan(undo.frame.maxY, field.frame.minY + 1, "The capsule must sit above the input bar, not over it")

        undo.tap()
        XCTAssertTrue(undo.fastWaitForNonExistence(timeout: Self.timeout), "The capsule stayed after \"Rückgängig\"")
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "Milch did not come back as an open item")
        let header = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Kühlregal")).firstMatch
        XCTAssertTrue(header.fastWaitForExistence(timeout: Self.timeout), "Milch is not back in the category Kühlregal")
        XCTAssertLessThan(header.frame.minY, row.frame.minY, "The category header must be above the item")
        XCTAssertFalse(app.descendants(matching: .any)["Milch, erledigt"].firstMatch.exists, "Milch is still in the completed section")
    }

    /// EK1b: the tidying entries of the menu "Mehr" sit in the third group; without completed items "Erledigte entfernen" is greyed out.
    func testRemoveCompletedDisabledWithoutCompletedItems() {
        openShoppingList()
        app.buttons["Mehr"].firstMatch.tap()
        let removeCompleted = menuEntry("Erledigte entfernen")
        XCTAssertTrue(removeCompleted.fastWaitForExistence(timeout: Self.timeout), "\"Erledigte entfernen\" is missing in the menu")
        XCTAssertFalse(removeCompleted.isEnabled, "\"Erledigte entfernen\" must be disabled without completed items")
        XCTAssertEqual(removeCompleted.label, "Erledigte entfernen", "Without completed items the entry carries no number")
        // The list is empty, so "Liste leeren" is greyed out too.
        XCTAssertFalse(menuEntry("Liste leeren").isEnabled, "\"Liste leeren\" must be disabled on an empty list")
        XCTAssertFalse(menuEntry("Offene Artikel teilen").isEnabled)
    }

    /// EK1b, EK2a: the entry names the number of completed items; the question uses the same word and the button "Entfernen".
    func testRemoveCompleted_namesCountAndConfirms() {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText("Milch\n")
        let row = app.descendants(matching: .any)["Milch, nicht erledigt"].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "Milch was not added")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).tap()
        waitUntilGone(row)

        app.buttons["Mehr"].firstMatch.tap()
        let removeCompleted = menuEntry("Erledigte entfernen")
        XCTAssertTrue(removeCompleted.fastWaitForExistence(timeout: Self.timeout), "\"Erledigte entfernen\" is missing in the menu")
        eventually("The entry does not name the one completed item") { removeCompleted.label == "Erledigte entfernen (1)" }
        XCTAssertTrue(removeCompleted.isEnabled, "\"Erledigte entfernen\" must be enabled with a completed item")
        removeCompleted.tap()

        waitFor("1 erledigten Artikel entfernen?")
        waitFor("Der Artikel verschwindet auch aus Apple Erinnerungen.")
        tapButton("Entfernen")
        let completedSection = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Erledigt")).firstMatch
        waitUntilGone(completedSection)
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout))
        undo.tap()
        XCTAssertTrue(completedSection.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(row.exists, "Restoring a completed item must keep it completed")
    }

    private func tapClearList(count: Int) {
        tapButton("Mehr")
        let title = "Liste leeren (\(count)) …"
        let entry = menuEntry("Liste leeren")
        XCTAssertTrue(entry.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(entry.label, title)
        XCTAssertTrue(entry.isEnabled)
        // The keyboard can leave the final row below the visible part of the menu.
        if !entry.isHittable {
            dragTaskMenuUp(containing: title)
        }
        onScreen(label: title).tap()
    }

    func testClearListCancelThenConfirmUsesTheNewCount() {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText("Milch\n")
        let milk = waitFor("Milch, nicht erledigt")
        tapClearList(count: 1)
        let question = waitFor("Gesamte Liste leeren? 1 Artikel wird gelöscht.")
        let clear = onScreen(label: "Liste leeren")
        // A toolbar popover uses the area outside its choices as the system cancel action.
        let dismiss = app.otherElements["PopoverDismissRegion"].firstMatch
        if dismiss.exists {
            let outside = dismiss.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.75))
            XCTAssertFalse(clear.frame.contains(outside.screenPoint))
            outside.tap()
        } else {
            tapButton("Abbrechen")
        }
        waitUntilGone(question)
        waitUntilGone(clear)
        XCTAssertTrue(milk.exists)

        field.tap()
        field.typeText("Brot\n")
        let bread = waitFor("Brot, nicht erledigt")
        tapClearList(count: 2)
        waitFor("Gesamte Liste leeren? 2 Artikel werden gelöscht.")
        waitFor("Sie verschwinden auch aus Apple Erinnerungen.")
        tapButton("Liste leeren")
        waitUntilGone(milk)
        waitUntilGone(bread)
        tapButton("Rückgängig")
        waitFor("Milch, nicht erledigt")
        waitFor("Brot, nicht erledigt")
    }

    func testRecipeNoteSearchFiltersBothPickersAndKeepsTheSelection() {
        openShoppingList()
        tapButton("Mehr")
        tapButton("Rezept hinzufügen …")
        XCTAssertTrue(app.navigationBars["Rezept hinzufügen"].fastWaitForExistence(timeout: Self.timeout))
        tapButton("Notiz")

        let recipes = app.descendants(matching: .any)[AccessibilityID.Shopping.recipeFolderSearch].firstMatch
        let soup = app.buttons["Demo Linsensuppe"].firstMatch
        scrollTo(recipes)
        recipes.tap()
        recipes.typeText("andunsten\n")
        waitFor("Keine Notizen gefunden.")
        waitUntilGone(soup)
        tapButton("Suche leeren")

        recipes.tap()
        recipes.typeText("gemusebruhe\n")
        scrollTo(soup)
        XCTAssertTrue(soup.exists)
        tapButton("Suche leeren")

        recipes.tap()
        recipes.typeText("linsensuppe\n")
        scrollTo(soup)
        soup.tap()
        eventually("The recipe note should be selected") { soup.exists && soup.isSelected }
        tapButton("Suche leeren")
        recipes.tap()
        recipes.typeText("unbekannt\n")
        waitFor("Keine Notizen gefunden.")
        XCTAssertTrue(soup.isSelected)
        tapButton("Suche leeren")
        XCTAssertTrue(soup.isSelected)

        tapButton("Andere Notiz wählen …")
        let otherNotes = app.navigationBars["Andere Notiz wählen"]
        XCTAssertTrue(otherNotes.fastWaitForExistence(timeout: Self.timeout))
        let otherSearch = app.descendants(matching: .any)[AccessibilityID.Shopping.recipeOtherNotesSearch].firstMatch
        let gift = app.buttons["Geschenkidee für Lea"].firstMatch
        otherSearch.tap()
        otherSearch.typeText("geschenkidee\n")
        tapButton("Geschenkidee für Lea")
        waitUntilGone(otherNotes)
        eventually("The other note should be selected") { gift.exists && gift.isSelected }

        tapButton("Andere Notiz wählen …")
        XCTAssertTrue(otherNotes.fastWaitForExistence(timeout: Self.timeout))
        otherSearch.tap()
        otherSearch.typeText("allgemeine stimmung\n")
        waitFor("Keine Notizen gefunden.")
        tapButton("Suche leeren")
        XCTAssertTrue(onScreen(.button, label: "Geschenkidee für Lea").isSelected)
        otherNotes.buttons["Abbrechen"].tap()
        waitUntilGone(otherNotes)
        XCTAssertTrue(gift.isSelected)
    }

    /// An entry of the menu "Mehr". The entries carry their number in the label ("Erledigte entfernen (1)"), and a menu item does not
    /// reliably expose the accessibility identifier of its button, so the query uses the label prefix, like the other menu tests.
    private func menuEntry(_ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }
}
