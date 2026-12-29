import XCTest

final class ShoppingUITests: UITestCase {
    func testSearchCanCheckOffAndReopenAMatchingItem() {
        openShoppingList()
        let input = app.textFields["Artikel hinzufügen"]
        for name in ["Milch", "Brot"] {
            input.tap()
            input.typeText("\(name)\n")
            XCTAssertTrue(app.descendants(matching: .any)["\(name), nicht erledigt"].firstMatch.waitForExistence(timeout: Self.timeout))
        }

        let search = adaptiveListSearchField
        XCTAssertTrue(search.waitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("ILCH")

        let open = app.descendants(matching: .any)["Milch, nicht erledigt"].firstMatch
        let completed = app.descendants(matching: .any)["Milch, erledigt"].firstMatch
        waitUntilGone(app.descendants(matching: .any)["Brot, nicht erledigt"].firstMatch)
        XCTAssertTrue(open.waitForExistence(timeout: Self.timeout))
        open.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).tap()
        waitUntilGone(open)
        XCTAssertTrue(completed.waitForExistence(timeout: Self.timeout), "Completed matches must appear without expanding a section")

        completed.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).tap()
        waitUntilGone(completed)
        XCTAssertTrue(open.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(search.value as? String, "ILCH")
    }

    func testClearingSearchRestoresTheGroupedList() {
        openShoppingList()
        let input = app.textFields["Artikel hinzufügen"]
        input.tap()
        input.typeText("Milch\n")
        let category = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Kühlregal")).firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: Self.timeout))

        let search = adaptiveListSearchField
        XCTAssertTrue(search.waitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("Zitronensorbet")
        let noMatches = app.staticTexts["Keine Artikel gefunden"].firstMatch
        XCTAssertTrue(noMatches.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(category.exists)
        XCTAssertTrue(input.exists)
        XCTAssertFalse(app.buttons["Mehr"].firstMatch.exists, "Whole-list actions must be out of the filtered view")

        let clear = search.buttons.matching(NSPredicate(format: "label IN %@", ["Text löschen", "Clear text"])).firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: Self.timeout))
        clear.tap()
        waitUntilGone(noMatches)
        XCTAssertTrue(category.waitForExistence(timeout: Self.timeout))
    }

    func testDeletingFromTheEditorOffersTheSameUndoAsTheList() throws {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText("Milch\n")
        let row = app.descendants(matching: .any)["Milch, nicht erledigt"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Artikel"].waitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "Einkaufsliste › Artikel", for: [.textClipped])
        let delete = app.buttons["Löschen"].firstMatch
        scrollTo(delete)
        delete.tap()
        waitUntilGone(app.navigationBars["Artikel"])
        waitUntilGone(row)
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(undo.isHittable)
        XCTAssertLessThanOrEqual(undo.frame.maxY, field.frame.minY + 1)
        undo.tap()
        waitUntilGone(undo)
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout))
    }

    func testFullSwipeRemovesAndUndoRestoresTheShoppingItem() {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText("Milch\n")
        let row = app.descendants(matching: .any)["Milch, nicht erledigt"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout))
        fullSwipeLeft(row)
        waitUntilGone(row)
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(undo.isHittable)
        XCTAssertLessThanOrEqual(undo.frame.maxY, field.frame.minY + 1)
        undo.tap()
        waitUntilGone(undo)
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(row.isHittable)
    }

    func testAddSortAndCheckOffItem() {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        let add = app.buttons["shopping.add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: Self.timeout))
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
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "Milch was not added")
        let header = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Kühlregal")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: Self.timeout), "Milch is not in the category Kühlregal")
        XCTAssertLessThan(header.frame.minY, row.frame.minY, "The category header must be above the item")

        // The check circle sits at the leading edge of the row.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).tap()
        waitUntilGone(row)
        let completed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Erledigt")).firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: Self.timeout), "The section Erledigt is missing")
        completed.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Milch, erledigt"].firstMatch.waitForExistence(timeout: Self.timeout),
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
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "Milch was not added")

        row.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).tap()
        waitUntilGone(row)
        let undo = app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")).firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: Self.timeout), "No capsule with \"Rückgängig\" after ticking off an item")
        XCTAssertTrue(undo.isHittable, "The capsule is hidden")
        XCTAssertLessThan(undo.frame.maxY, field.frame.minY + 1, "The capsule must sit above the input bar, not over it")

        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: Self.timeout), "The capsule stayed after \"Rückgängig\"")
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "Milch did not come back as an open item")
        let header = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Kühlregal")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: Self.timeout), "Milch is not back in the category Kühlregal")
        XCTAssertLessThan(header.frame.minY, row.frame.minY, "The category header must be above the item")
        XCTAssertFalse(app.descendants(matching: .any)["Milch, erledigt"].firstMatch.exists, "Milch is still in the completed section")
    }

    /// EK1b: the tidying entries of the menu "Mehr" sit in the third group; without completed items "Erledigte entfernen" is greyed out.
    func testRemoveCompletedDisabledWithoutCompletedItems() {
        openShoppingList()
        app.buttons["Mehr"].firstMatch.tap()
        let removeCompleted = menuEntry("Erledigte entfernen")
        XCTAssertTrue(removeCompleted.waitForExistence(timeout: Self.timeout), "\"Erledigte entfernen\" is missing in the menu")
        XCTAssertFalse(removeCompleted.isEnabled, "\"Erledigte entfernen\" must be disabled without completed items")
        XCTAssertEqual(removeCompleted.label, "Erledigte entfernen", "Without completed items the entry carries no number")
        // The list is empty, so "Liste leeren" is greyed out too.
        XCTAssertFalse(menuEntry("Liste leeren").isEnabled, "\"Liste leeren\" must be disabled on an empty list")
    }

    /// EK1b, EK2a: the entry names the number of completed items; the question uses the same word and the button "Entfernen".
    func testRemoveCompleted_namesCountAndConfirms() {
        openShoppingList()
        let field = app.textFields["Artikel hinzufügen"]
        field.tap()
        field.typeText("Milch\n")
        let row = app.descendants(matching: .any)["Milch, nicht erledigt"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "Milch was not added")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).tap()
        waitUntilGone(row)

        app.buttons["Mehr"].firstMatch.tap()
        let removeCompleted = menuEntry("Erledigte entfernen")
        XCTAssertTrue(removeCompleted.waitForExistence(timeout: Self.timeout), "\"Erledigte entfernen\" is missing in the menu")
        eventually("The entry does not name the one completed item") { removeCompleted.label == "Erledigte entfernen (1)" }
        XCTAssertTrue(removeCompleted.isEnabled, "\"Erledigte entfernen\" must be enabled with a completed item")
        removeCompleted.tap()

        waitFor("1 erledigten Artikel entfernen?")
        waitFor("Der Artikel verschwindet auch aus Apple Erinnerungen.")
        tapButton("Entfernen")
        let completedSection = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Erledigt")).firstMatch
        waitUntilGone(completedSection)
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: Self.timeout))
        undo.tap()
        XCTAssertTrue(completedSection.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(row.exists, "Restoring a completed item must keep it completed")
    }

    /// An entry of the menu "Mehr". The entries carry their number in the label ("Erledigte entfernen (1)"), and a menu item does not
    /// reliably expose the accessibility identifier of its button, so the query uses the label prefix, like the other menu tests.
    private func menuEntry(_ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }
}
