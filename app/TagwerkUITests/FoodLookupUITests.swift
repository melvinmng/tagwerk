import XCTest

/// The online search in Open Food Facts (decision LM1d), against scripted answers: the app runs with `-TagwerkDemoFoodLookup`, so no
/// request leaves the simulator. The address is invented.
final class FoodLookupUITests: UITestCase {
    override var extraLaunchArguments: [String] { ["-TagwerkDemoFoodLookup"] }

    /// Typing does not search; the tap asks for the consent and the contact address first; after "Einverstanden und suchen" the hits
    /// show, and a hit is taken over as an own food.
    func testOnlineSearch_consentFirst_thenResults() throws {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        selectSegment("Meine Lebensmittel")
        typeIn("Was hast du gegessen?", text: "Skyr")
        let hideKeyboard = app.buttons[AccessibilityID.Common.hideKeyboard].firstMatch
        XCTAssertTrue(hideKeyboard.fastWaitForExistence(timeout: Self.timeout), "The button above the keyboard is missing")
        hideKeyboard.tap()

        // The row is there, nothing was searched while typing.
        let row = app.buttons[AccessibilityID.FoodLookup.searchRow].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "The row for the online search is missing")
        XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.FoodLookup.results].exists, "A search started while typing")
        row.tap()

        // The consent comes first; the contact address is optional, so "Einverstanden" works without one.
        let contact = app.textFields[AccessibilityID.FoodLookup.contactField].firstMatch
        XCTAssertTrue(contact.fastWaitForExistence(timeout: Self.timeout), "The consent sheet did not open")
        // An empty field reports no value (older systems reported the placeholder as the value); the placeholder is a separate property.
        let typed = (contact.value as? String) ?? ""
        XCTAssertTrue(typed.isEmpty || typed == "E-Mail-Adresse", "The field must start empty (only the placeholder shows): \(typed)")
        XCTAssertEqual(contact.placeholderValue, "E-Mail-Adresse", "The placeholder of the field is missing")
        let agree = app.buttons[AccessibilityID.FoodLookup.agreeButton].firstMatch
        XCTAssertTrue(agree.isEnabled, "Agreeing must not need an address")
        XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.FoodLookup.results].exists, "Results appeared before the consent")
        contact.tap()
        contact.typeText("ui-test@example.org\n")
        XCTAssertTrue(agree.isEnabled, "A valid address should allow agreeing")
        agree.tap()

        // The scripted answer lists two hits; the first one is complete.
        let hit = app.descendants(matching: .any).matching(identifier: AccessibilityID.FoodLookup.results)
            .matching(NSPredicate(format: "label CONTAINS 'Demo Skyr natur'")).firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout), "The hits did not show")
        try Self.exportLayout(app, screen: "Lebensmittel › Online suchen")
        hit.tap()
        XCTAssertTrue(app.navigationBars["Produkt"].fastWaitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Lebensmittel › Produkt")
        tapButton(AccessibilityID.FoodLookup.saveFood)
        // The edit sheet holds the product with its values; saving makes it an own food.
        XCTAssertTrue(app.textFields["Kalorien"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The food form did not open")
        try Self.exportLayout(app, screen: "Lebensmittel › Bearbeiten")
        tapButton(AccessibilityID.Food.saveButton)

        let food = app.buttons.matching(identifier: AccessibilityID.Food.row)
            .matching(NSPredicate(format: "label CONTAINS 'Demo Skyr natur'")).firstMatch
        XCTAssertTrue(food.fastWaitForExistence(timeout: Self.timeout), "The taken-over product is not in the list of own foods")

        // Saved without a change, the product keeps its source note. The values have two decimal places (the scripted answer gives
        // 11,37 g protein, 0,15 g salt and the energy in kilojoules): a number field that rounded them would count as a change.
        food.swipeLeft()
        tapButton("Bearbeiten")
        let note = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Open Food Facts, abgerufen am'")).firstMatch
        // The note is the last section of the form, below the further nutrients, and the form builds its rows lazily.
        scrollTo(note)
        XCTAssertTrue(note.exists, "The source note of the product is missing or says that the values were changed")
    }

    // MARK: Barcode scan

    /// A code with a valid check digit that the scripted answer knows as a complete product ("Demo Skyr natur").
    private static let knownBarcode = "4000000000006"
    /// A valid code that the scripted answer does not know.
    private static let unknownBarcode = "4012345678901"

    /// Erfassen › Essen › Meine Lebensmittel › "Strichcode scannen". The simulator has no scanner, so the sheet starts with the field for
    /// the digits.
    private func openBarcodeSheet(file: StaticString = #filePath, line: UInt = #line) {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        selectSegment("Meine Lebensmittel")
        let row = app.buttons[AccessibilityID.FoodLookup.scanRow].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "The row Strichcode scannen is missing", file: file, line: line)
        scrollTo(row, file: file, line: line)
        row.tap()
        XCTAssertTrue(app.textFields[AccessibilityID.FoodLookup.manualField].firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "The scan sheet did not open with the field for the digits", file: file, line: line)
    }

    private func submitBarcode(_ code: String, file: StaticString = #filePath, line: UInt = #line) {
        typeIn(AccessibilityID.FoodLookup.manualField, text: code, file: file, line: line)
        tapButton(AccessibilityID.FoodLookup.manualSubmit, file: file, line: line)
    }

    /// A known code: the consent comes first (the code is not among the own foods), then the preview; taking the product over makes it an own
    /// food.
    func testBarcode_manualEntry_knownProduct_showsPreviewAndSaves() {
        openBarcodeSheet()
        submitBarcode(Self.knownBarcode)

        // Nothing was sent before the consent.
        let agree = app.buttons[AccessibilityID.FoodLookup.agreeButton].firstMatch
        XCTAssertTrue(agree.fastWaitForExistence(timeout: Self.timeout), "The consent did not show for an unknown code")
        agree.tap()

        tapButton(AccessibilityID.FoodLookup.saveFood)
        XCTAssertTrue(app.textFields["Kalorien"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The food form did not open")
        tapButton(AccessibilityID.Food.saveButton)

        let food = app.buttons.matching(identifier: AccessibilityID.Food.row)
            .matching(NSPredicate(format: "label CONTAINS 'Demo Skyr natur'")).firstMatch
        XCTAssertTrue(food.fastWaitForExistence(timeout: Self.timeout), "The scanned product is not in the list of own foods")
    }

    /// A code that Open Food Facts does not know: the way on is "Selbst anlegen", and the food form carries the code.
    func testBarcode_manualEntry_unknownProduct_offersOwnFood() {
        openBarcodeSheet()
        submitBarcode(Self.unknownBarcode)
        tapButton(AccessibilityID.FoodLookup.agreeButton)

        XCTAssertTrue(app.staticTexts["Open Food Facts kennt diesen Strichcode nicht."].firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "The answer for an unknown code is missing")
        // The label and the code are one element for VoiceOver ("Strichcode, 4012345678901").
        let shownCode = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", Self.unknownBarcode)).firstMatch
        XCTAssertTrue(shownCode.exists, "The code is not shown")
        tapButton(AccessibilityID.FoodLookup.scanCreateFood)
        XCTAssertTrue(app.textFields[AccessibilityID.Food.nameField].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The food form did not open")
    }

    /// A number that is no barcode is refused on the spot, with the hint, and nothing is asked.
    func testBarcode_manualEntry_invalidCode_showsHint() {
        openBarcodeSheet()
        submitBarcode("12345678")
        XCTAssertTrue(app.staticTexts["Das ist kein gültiger Strichcode."].firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "The hint for a wrong number is missing")
        XCTAssertFalse(app.buttons[AccessibilityID.FoodLookup.agreeButton].firstMatch.exists, "The consent showed for an invalid code")
    }

    func testBarcodeClosingTheDisclosureDoesNotGrantConsent() {
        openBarcodeSheet()
        submitBarcode(Self.unknownBarcode)
        let close = app.buttons["consent.close"].firstMatch
        guard close.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing close action") }
        XCTAssertTrue(close.isHittable)
        close.tap()
        let create = app.buttons[AccessibilityID.FoodLookup.scanCreateFood].firstMatch
        XCTAssertTrue(create.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.FoodLookup.results].exists)
        waitUntilGone(close)
        tapButton(AccessibilityID.FoodLookup.scanAgain)
        submitBarcode(Self.knownBarcode)
        XCTAssertTrue(close.fastWaitForExistence(timeout: Self.timeout), "Closing the disclosure must not grant access for the next scan")
    }

    /// A food that carries the code is found without the consent and without a connection: the amount sheet opens straight away.
    func testBarcode_ownFood_opensAmountSheetWithoutConsent() {
        openBarcodeSheet()
        // Create the food through the declined consent, so the consent stays off for the rest of the test.
        submitBarcode(Self.unknownBarcode)
        tapButton("Nicht jetzt")
        tapButton(AccessibilityID.FoodLookup.scanCreateFood)
        typeIn(AccessibilityID.Food.nameField, text: "Eigener Skyr")
        let kcal = app.textFields["Kalorien"].firstMatch
        XCTAssertTrue(kcal.fastWaitForExistence(timeout: Self.timeout), "The food form did not open")
        kcal.tap()
        kcal.typeText("62")
        let hideKeyboard = app.buttons[AccessibilityID.Common.hideKeyboard].firstMatch
        XCTAssertTrue(hideKeyboard.fastWaitForExistence(timeout: Self.timeout), "The button above the keyboard is missing")
        hideKeyboard.tap()
        tapButton(AccessibilityID.Food.saveButton)
        let food = app.buttons.matching(identifier: AccessibilityID.Food.row)
            .matching(NSPredicate(format: "label CONTAINS 'Eigener Skyr'")).firstMatch
        XCTAssertTrue(food.fastWaitForExistence(timeout: Self.timeout), "The food is not in the list")

        // The same code again: the own food answers.
        let row = app.buttons[AccessibilityID.FoodLookup.scanRow].firstMatch
        scrollTo(row)
        row.tap()
        submitBarcode(Self.unknownBarcode)
        XCTAssertTrue(app.textFields[AccessibilityID.Food.amountField].firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "The amount sheet of the own food did not open")
        XCTAssertFalse(app.buttons[AccessibilityID.FoodLookup.agreeButton].firstMatch.exists, "The consent showed for an own food")
    }
}

/// Only the last word distinguishes these foods. A truncated label can still expose its full text to VoiceOver.
final class FoodResultLayoutUITests: UITestCase {
    private let prefix = "Demo Skyr mit feinen Haferflocken und gerösteten Mandeln in der Sorte"

    override var extraLaunchArguments: [String] {
        let size = name.contains("LargestText") ? ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestNarrow"] : []
        return ["-TagwerkDemoFoodLookup", "-TagwerkUITestLongFoodNames"] + size
    }

    func testOwnFoodAtLargestTextOpensMatchingAmount() throws {
        openFoods()
        let food = try checkPair(online: false, large: true)
        food.tap()
        XCTAssertTrue(app.navigationBars["Menge"].waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts[prefix + " Vanille"].firstMatch.waitForExistence(timeout: Self.timeout))
        scrollTo(app.textFields[AccessibilityID.Food.amountField].firstMatch)
    }

    func testOnlineFoodAtLargestTextOpensMatchingPreview() throws {
        openFoods()
        openOnlineSearch()
        let product = try checkPair(online: true, large: true)
        product.tap()
        XCTAssertTrue(app.navigationBars["Produkt"].waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts[prefix + " Vanille"].firstMatch.waitForExistence(timeout: Self.timeout))
        scrollTo(app.staticTexts["Demomolkerei · 150 g"].firstMatch)
    }

    func testLongFoodResultsStayCompactAtStandardSize() throws {
        openFoods()
        _ = try checkPair(online: false, large: false)
        openOnlineSearch()
        _ = try checkPair(online: true, large: false)
    }

    private func openFoods() {
        tab("Erfassen")
        let meal = app.buttons.matching(NSPredicate(format: "label == %@", "Essen")).firstMatch
        dragUntilClearOfBars(meal, towardsTopWhileAbsent: true, what: "Quick meal entry")
        meal.tap()
        // Dismiss the initial autofocus before changing sources, including at the largest text size.
        let title = app.navigationBars["Essen"].staticTexts["Essen"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: Self.timeout))
        let typingHint = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "sliding your finger across the letters")).firstMatch
        if typingHint.exists {
            onScreen(label: "Continue").tap()
            waitUntilGone(typingHint)
        }
        title.tap()
        waitUntilGone(app.keyboards.firstMatch)
        waitUntilScreenIsStable()
        scrollTo(app.buttons["Meine Lebensmittel"].firstMatch, maxSwipes: 16)
        selectSegment("Meine Lebensmittel")

        let prompt = "Was hast du gegessen?"
        // The wrapping prompt can appear as static text before the editable row is on screen.
        let field = app.textFields[prompt].firstMatch
        dragUntilClearOfBars(field, towardsTopWhileAbsent: true, what: "Meal search field")
        field.tap()
        field.typeText("Skyr")
        tapButton(AccessibilityID.Common.hideKeyboard)
        waitUntilGone(app.keyboards.firstMatch)
        XCTAssertEqual(field.value as? String, "Skyr")
    }

    private func openOnlineSearch() {
        let search = app.buttons[AccessibilityID.FoodLookup.searchRow].firstMatch
        scrollTo(search, maxSwipes: 24)
        search.tap()
        let agree = app.buttons[AccessibilityID.FoodLookup.agreeButton].firstMatch
        XCTAssertTrue(agree.waitForExistence(timeout: Self.timeout))
        scrollTo(agree, maxSwipes: 40)
        agree.tap()
        XCTAssertTrue(app.navigationBars["Online suchen"].waitForExistence(timeout: Self.timeout))
    }

    // A sliver behind the navigation bar can be reported as hittable after an audit.
    // Position the whole fixture in the sheet before measuring it and before tapping it.
    private func centerOwnFood(_ row: XCUIElement) {
        let top = app.navigationBars["Essen"].firstMatch.frame.maxY
        let bottom = app.frame.maxY - 50
        for _ in 0..<6 {
            let frame = row.frame
            if frame.minY >= top && frame.maxY <= bottom { break }
            dragPageSlowly(by: (top + bottom) / 2 - frame.midY)
            waitUntilScreenIsStable()
        }
        XCTAssertGreaterThanOrEqual(row.frame.minY, top)
        XCTAssertLessThanOrEqual(row.frame.maxY, bottom)
    }

    private func checkPair(online: Bool, large: Bool) throws -> XCUIElement {
        let rows = online
            ? app.descendants(matching: .any).matching(identifier: AccessibilityID.FoodLookup.results)
            : app.buttons.matching(identifier: AccessibilityID.Food.row)
        func result(_ flavor: String) -> XCUIElement {
            rows.matching(NSPredicate(format: "label CONTAINS %@", prefix + " " + flavor)).firstMatch
        }
        let natural = result("Natur")
        let vanilla = result("Vanille")
        scrollTo(natural, maxSwipes: 16)
        XCTAssertTrue(natural.label.contains("je 100 g"))
        XCTAssertTrue(natural.label.contains("62 kcal"))
        scrollTo(vanilla, maxSwipes: 16)
        if large {
            if online {
                // Online results can be taller than the viewport. Keep their suffix and details visible.
                for _ in 0..<12 {
                    if vanilla.frame.maxY <= app.frame.maxY - 50 { break }
                    dragPage(towardsTop: false)
                }
            } else {
                centerOwnFood(vanilla)
            }
            XCTAssertLessThanOrEqual(vanilla.frame.maxY, app.frame.maxY - 50)
        }
        waitUntilScreenIsStable()
        XCTAssertTrue(vanilla.isHittable)
        let details = online ? ["Demomolkerei", "150 g", "Angaben unvollständig"] : ["je 100 g", "87 kcal", "9 g Eiweiß"]
        for detail in details {
            XCTAssertTrue(vanilla.label.contains(detail), "Missing detail: \(detail)")
        }
        if large {
            // At 320 points the name alone occupies at least seven AX5 body lines, before the captions.
            XCTAssertLessThanOrEqual(vanilla.frame.width, 320)
            XCTAssertGreaterThan(vanilla.frame.height, 450)
            try AuditAllowlist.audit(app, screen: online ? "AX5 Online suchen" : "AX5 Meine Lebensmittel", for: [.textClipped])
            // The clipping audit resizes text and can leave the list beyond its last realized cell.
            // Reacquire the same flavor before opening its detail, even if the audit moved the viewport.
            let auditedRow = result("Vanille")
            if !auditedRow.exists || !auditedRow.isHittable {
                dragPage(towardsTop: true)
                waitUntilScreenIsStable()
                scrollTo(auditedRow, maxSwipes: 16)
            }
            if !online { centerOwnFood(auditedRow) }
            XCTAssertTrue(auditedRow.isHittable)
            return auditedRow
        } else {
            XCTAssertLessThan(vanilla.frame.height, 115)
        }
        return vanilla
    }
}
