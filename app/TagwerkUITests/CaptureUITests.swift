import XCTest

final class CaptureUITests: UITestCase {
    /// Pinned to the morning (09:30), so the morning card, the hour grid and the wrap-up give the same result at every hour of the day,
    /// also shortly before midnight.
    override var extraLaunchArguments: [String] {
        if name.contains("YearBoundaryWeek") {
            // The preceding week includes both years and has to share the row with the Today button.
            return ["-TagwerkUITestNow", "2027-01-05T09:30"]
        }
        if name.contains("MovingADrinkToYesterday") {
            return ["-TagwerkUITestNow", "2026-12-24T09:30"]
        }
        if name.contains("EnglishDrinkBalance") {
            return Self.morningClockArguments + ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB",
                                                 "-TagwerkUITestTextSize", "accessibility3"]
        }
        if name.contains("EnglishDarkLog") {
            return ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestDark",
                    "-TagwerkUITestSparseLog", "-TagwerkUITestNow", "2026-12-24T18:55"]
        }
        let large = name.contains("NutrientCard") || name.contains("LargeText") ? ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] : []
        let history = name.contains("WeightAndBodyFat") ? ["-TagwerkUITestWeightHistory"] : []
        let sparse = name.contains("WeightOnPreviousDay") ? ["-TagwerkUITestSparseLog"] : []
        let foodSaveFailure = name.contains("FoodSaveFailure") ? ["-TagwerkUITestFailFirstFoodSave"] : []
        return Self.morningClockArguments + large + history + sparse + foodSaveFailure
    }

    /// The budget line of the day head, one element: "Noch etwa 1.480 Kilokalorien: Ziel 2.300, plus 260 aktiv, minus etwa 1.340 gegessen".
    private var budgetLine: XCUIElement {
        let line = app.descendants(matching: .any).matching(identifier: AccessibilityID.Capture.budgetLine)
            .matching(NSPredicate(format: "label CONTAINS 'Ziel'")).allElementsBoundByIndex.first { $0.isHittable }
        return line ?? app.descendants(matching: .any)[AccessibilityID.Capture.budgetLine].firstMatch
    }

    private var waterValue: String {
        let tiles = app.descendants(matching: .any).matching(identifier: AccessibilityID.Capture.waterMetric)
        return tiles.allElementsBoundByIndex.first { $0.isHittable }?.value as? String ?? ""
    }

    func testLogMealAndWater() throws {
        tab("Erfassen")
        // The demo data adds meals depending on the time of day, so the checks compare with the value before.
        XCTAssertTrue(budgetLine.fastWaitForExistence(timeout: Self.timeout), "The budget line is missing")
        let kcalBefore = budgetLine.label
        let start = captureButton("Tagesstart").frame
        let evening = captureButton("Tagesabschluss").frame
        XCTAssertFalse(start.intersects(evening))
        if start.maxX <= evening.minX {
            XCTAssertEqual(start.minY, evening.minY, accuracy: 1)
            XCTAssertEqual(start.height, evening.height, accuracy: 1)
        } else {
            XCTAssertGreaterThanOrEqual(evening.minY, start.maxY)
        }
        try Self.exportLayout(app, screen: "Erfassen › Übersicht")
        onScreen(label: "Essen").tap()

        // Without a ChatGPT sign-in the sheet takes typed values: name, then kcal.
        typeIn("Was hast du gegessen?", text: "Apfel")
        try Self.exportLayout(app, screen: "Erfassen › Essen")
        tapButton("Nährwerte eintragen")
        let kcal = app.textFields["Kalorien"].firstMatch
        XCTAssertTrue(kcal.fastWaitForExistence(timeout: Self.timeout), "The values form did not open")
        try Self.exportLayout(app, screen: "Erfassen › Nährwerte")
        kcal.tap()
        kcal.typeText("95")
        tapButton("Sichern")
        // The budget line counts the meal (the list of meals is further down and not built until scrolled to).
        eventually("The budget did not change from \(kcalBefore)") { budgetLine.label != kcalBefore }

        // Water: the quick button raises the value.
        eventually("The water summary is missing") { !waterValue.isEmpty }
        let before = waterValue
        onScreen(label: "250 Milliliter Wasser erfassen").tap()
        eventually("The water value did not change from \(before)") { !waterValue.isEmpty && waterValue != before }
    }

    func testWorkoutSheetProtectsInvalidCaloriesUntilExplicitDiscard() {
        tab("Erfassen")
        onScreen(label: "Training").tap()
        let editor = app.navigationBars["Training"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: Self.timeout))
        let calories = app.textFields["Kalorien (optional)"].firstMatch
        scrollTo(calories)
        calories.tap()
        calories.typeText("0")
        editor.staticTexts["Training"].firstMatch.tap()
        waitUntilGone(app.keyboards.firstMatch)
        editor.swipeDown()
        waitUntilScreenIsStable()
        XCTAssertEqual(calories.value as? String, "0")
        XCTAssertFalse(editor.buttons["Sichern"].firstMatch.isEnabled)

        tapButton("Abbrechen")
        tapButton("Weiterbearbeiten")
        XCTAssertEqual(calories.value as? String, "0")
        tapButton("Abbrechen")
        tapButton("Verwerfen")
        waitUntilGone(editor)

        onScreen(label: "Training").tap()
        XCTAssertTrue(editor.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(editor.buttons["Sichern"].firstMatch.isEnabled)
        tapButton("Abbrechen")
        waitUntilGone(editor)
    }

    func testMealSheet_existingMealRequiresExplicitDiscardOnlyAfterEditing() {
        tab("Erfassen")
        captureButton("Tagesprotokoll").tap()
        let original = "2 Brötchen mit Käse"
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", original)).firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        scrollClearOfTabBar(row).tap()
        let title = app.textFields["Name der Mahlzeit"].firstMatch
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(title.value as? String, original)
        replaceText(of: title, with: "Frühstück")
        let editor = app.navigationBars["Essen"].firstMatch
        editor.staticTexts["Essen"].firstMatch.tap()
        waitUntilGone(app.keyboards.firstMatch)
        editor.swipeDown()
        XCTAssertTrue(editor.exists)

        tapButton("Abbrechen")
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(title.value as? String, "Frühstück")
        tapButton("Abbrechen")
        tapButton("Verwerfen")
        waitUntilGone(editor)

        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        scrollClearOfTabBar(row).tap()
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(title.value as? String, original)
        tapButton("Abbrechen")
        waitUntilGone(editor)
    }

    func testMealSheet_newMealProtectsIncompleteNutrientEntry() {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        tapButton("Nährwerte eintragen")
        typeIn("Kalorien", text: "95")
        XCTAssertFalse(app.buttons["Sichern"].firstMatch.isEnabled, "A meal without a name cannot be saved")
        tapButton("Abbrechen")
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(app.textFields["Kalorien"].firstMatch.value as? String, "95")
        tapButton("Abbrechen")
        tapButton("Verwerfen")
        waitUntilGone(app.navigationBars["Essen"].firstMatch)
    }

    func testCopyYesterdayMealToTodayOpensAnIndependentDraft() throws {
        tab("Erfassen")
        tapButton("Vorheriger Tag")
        // The date picker button also includes the calendar date. The short day title is a static text.
        XCTAssertTrue(app.staticTexts["Gestern"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        captureButton("Tagesprotokoll").tap()
        let original = "Haferflocken mit Banane"
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", original)).firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        scrollClearOfTabBar(row).press(forDuration: 1.0)
        tapButton("Für heute übernehmen")
        let field = app.textFields["Name der Mahlzeit"].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(field.value as? String, original)
        XCTAssertFalse(app.buttons["Mahlzeit löschen"].exists)
        try Self.exportLayout(app, screen: "Erfassen › Mahlzeit für heute übernehmen")
        replaceText(of: field, with: "Frühstückskopie")
        tapButton("Sichern")
        waitUntilGone(field)
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "Saving must keep yesterday's original")
        let next = app.buttons["Nächster Tag"].firstMatch
        dragUntilClearOfBars(next, towardsTopWhileAbsent: true, what: "The next day button")
        next.tap()
        let today = app.staticTexts["Heute"].firstMatch
        eventually("The diary did not return to today") { today.exists && next.exists && !next.isEnabled }
        captureButton("Tagesprotokoll").tap()
        let copied = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Frühstückskopie")).firstMatch
        XCTAssertTrue(copied.fastWaitForExistence(timeout: Self.timeout), "Missing copy in today's diary")
    }

    private var undoButtons: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")) }

    /// The entries of "Erfassen" use the one central capsule: exactly one "Rückgängig" while the user changes the tab, and undoing from
    /// another tab takes the entry away again.
    func testQuickWater_capsuleIsTheCentralOne_andSurvivesATabChange() {
        tab("Erfassen")
        eventually("The water summary is missing") { !waterValue.isEmpty }
        let before = waterValue
        onScreen(label: "250 Milliliter Wasser erfassen").tap()
        eventually("The water value did not change from \(before)") { !waterValue.isEmpty && waterValue != before }
        eventually("There is not exactly one \"Rückgängig\" after the quick entry") { self.undoButtons.count == 1 }
        tab("Planen")
        eventually("There is not exactly one \"Rückgängig\" after changing the tab") { self.undoButtons.count == 1 }
        undoButtons.firstMatch.tap()
        eventually("The capsule stayed after \"Rückgängig\"") { self.undoButtons.count == 0 }
        tab("Erfassen")
        eventually("The water value did not return to \(before)") { waterValue == before }
    }

    func testEnglishDrinkBalanceUpdatesAfterSavingAtLargeText() {
        tab("Log")
        let open = app.buttons["Drink"].firstMatch
        scrollClearOfTabBar(open).tap()

        let balance = app.descendants(matching: .any)[AccessibilityID.Capture.drinkBalance].firstMatch
        XCTAssertTrue(balance.fastWaitForExistence(timeout: Self.timeout))
        eventually("The drink balance did not become visible") { balance.isHittable }
        XCTAssertTrue(balance.label.contains("So far 0.75 L of 2.0 L"), balance.label)
        XCTAssertTrue(balance.label.contains("1.0 L after adding"), balance.label)
        XCTAssertTrue(balance.label.contains("1,000 ml left to reach the daily goal"), balance.label)

        let add = app.buttons["Add 250 ml"].firstMatch
        scrollTo(add)
        add.tap()
        waitUntilGone(add)
        waitUntilScreenIsStable()

        dragUntilClearOfBars(open, towardsTopWhileAbsent: false, what: "Drink button")
        open.tap()
        eventually("The saved amount did not become part of the current balance") {
            balance.exists && balance.label.contains("So far 1.0 L of 2.0 L")
        }
        XCTAssertTrue(balance.label.contains("1.25 L after adding"), balance.label)
        XCTAssertTrue(balance.label.contains("750 ml left to reach the daily goal"), balance.label)
    }

    func testLargeTextDrinkSheetShowsTheFullAmount() throws {
        tab("Erfassen")
        let drink = app.buttons["Trinken"].firstMatch
        scrollClearOfTabBar(drink).tap()
        let add = app.buttons["250 ml hinzufügen"].firstMatch
        scrollTo(add)
        XCTAssertTrue(add.isHittable && add.isEnabled)
        XCTAssertGreaterThanOrEqual(add.frame.height, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(add.frame.minX, 0)
        XCTAssertLessThanOrEqual(add.frame.maxX, app.frame.width)
        try AuditAllowlist.audit(app, screen: "AX3/dark Erfassen › Trinken", for: [.textClipped, .contrast])
    }

    func testDrinkSheet_keepsExactAmountsAfterAddingAndEditing() {
        tab("Erfassen")
        captureButton("Trinken").tap()
        let drinks = app.navigationBars["Trinken"]
        XCTAssertTrue(drinks.fastWaitForExistence(timeout: Self.timeout))
        let newAmount = app.descendants(matching: .any)["Andere Menge"].firstMatch
        scrollTo(newAmount)
        replaceStepperValue(newAmount, text: "330")
        let add = app.buttons["330 ml hinzufügen"].firstMatch
        scrollTo(add)
        add.tap()
        waitUntilGone(drinks)

        captureButton("Trinken").tap()
        XCTAssertTrue(drinks.fastWaitForExistence(timeout: Self.timeout))
        let added = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", ", 330 ml")).firstMatch
        scrollTo(added)
        added.tap()
        let editSheet = app.navigationBars["Wasser"]
        XCTAssertTrue(editSheet.fastWaitForExistence(timeout: Self.timeout))
        let editAmount = app.descendants(matching: .any)["Menge"].firstMatch
        XCTAssertEqual(editAmount.value as? String, "330 ml")
        replaceStepperValue(editAmount, text: "375")
        tapButton("Sichern")
        waitUntilGone(editSheet)

        let saved = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", ", 375 ml")).firstMatch
        scrollTo(saved)
        saved.tap()
        XCTAssertTrue(editSheet.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(editAmount.value as? String, "375 ml")
    }

    func testMovingADrinkToYesterdayUpdatesBothDaysAndCanBeCancelled() {
        tab("Erfassen")
        captureButton("Trinken").tap()
        let drinks = app.navigationBars["Trinken"]
        let editSheet = app.navigationBars["Wasser"]
        let balance = app.descendants(matching: .any)[AccessibilityID.Capture.drinkBalance].firstMatch
        let row = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", ", 500 ml")).firstMatch
        XCTAssertTrue(drinks.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(balance.label.contains("Bisher 0,75 l"), balance.label)
        scrollTo(row)
        let originalLabel = row.label

        for action in ["Abbrechen", "Sichern"] {
            scrollTo(row)
            row.tap()
            XCTAssertTrue(editSheet.fastWaitForExistence(timeout: Self.timeout))
            let picker = app.datePickers[AccessibilityID.Capture.drinkDate].firstMatch
            let date = picker.buttons["24.12.2026"].firstMatch
            XCTAssertTrue(date.fastWaitForExistence(timeout: Self.timeout))
            date.tap()
            let yesterday = app.buttons["Mittwoch, 23. Dezember"].firstMatch
            XCTAssertTrue(yesterday.fastWaitForExistence(timeout: Self.timeout))
            yesterday.tap()
            // The compact calendar can stay over the sheet toolbar after a day is selected.
            waitUntilScreenIsStable()
            if yesterday.exists {
                let backdrop = app.buttons["PopoverDismissRegion"].firstMatch
                XCTAssertTrue(backdrop.fastWaitForExistence(timeout: Self.timeout))
                backdrop.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
                waitUntilGone(yesterday)
            }
            eventually("The drink must be dated December 23 before committing or cancelling") {
                picker.buttons["23.12.2026"].firstMatch.exists && picker.buttons["09:10"].firstMatch.exists
                    && editSheet.buttons[action].isHittable
            }
            editSheet.buttons[action].tap()
            waitUntilGone(editSheet)
            if action == "Abbrechen" {
                XCTAssertEqual(row.label, originalLabel)
                XCTAssertTrue(balance.label.contains("Bisher 0,75 l"), balance.label)
            }
        }

        waitUntilGone(row)
        eventually("Today's balance still counts the moved entry") { balance.label.contains("Bisher 0,25 l") }
        drinks.buttons["Fertig"].tap()
        waitUntilGone(drinks)
        let previous = app.buttons["Vorheriger Tag"].firstMatch
        dragUntilClearOfBars(previous, towardsTopWhileAbsent: true, what: "The previous day button")
        previous.tap()
        XCTAssertTrue(app.staticTexts["Gestern"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        captureButton("Trinken").tap()
        XCTAssertTrue(drinks.fastWaitForExistence(timeout: Self.timeout))
        scrollTo(row)
        XCTAssertEqual(row.label, originalLabel)
        XCTAssertTrue(balance.label.contains("Bisher 0,5 l"), balance.label)
    }

    func testDrinkPresets_keepExactAmountAfterReopeningSettings() {
        tab("Einstellungen")
        openSettingsRow("Erfassen", fromTop: false)
        let settingsPage = app.navigationBars["Erfassen"]
        XCTAssertTrue(settingsPage.fastWaitForExistence(timeout: Self.timeout))
        let portion = app.descendants(matching: .any)["drinkPreset2"].firstMatch
        dragUntilClearOfBars(portion, towardsTopWhileAbsent: false, what: "Second drink portion")
        XCTAssertEqual(portion.value as? String, "330 ml")
        replaceStepperValue(portion, text: "375")
        XCTAssertEqual(portion.value as? String, "375 ml")

        settingsPage.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Einstellungen"].fastWaitForExistence(timeout: Self.timeout))
        openSettingsRow("Erfassen", fromTop: false)
        XCTAssertTrue(settingsPage.fastWaitForExistence(timeout: Self.timeout))
        dragUntilClearOfBars(portion, towardsTopWhileAbsent: false, what: "Second drink portion")
        XCTAssertEqual(portion.value as? String, "375 ml")
    }

    /// Deleting a drink in the sheet "Trinken" shows the capsule inside the sheet (it covers the capsule of the tab), and "Rückgängig"
    /// brings the entry back. The demo data holds two drinks of the day.
    func testDrinkSheet_deleteOffersUndoInsideTheSheet() throws {
        tab("Erfassen")
        onScreen(label: "Trinken").tap()
        // The row reads "<time>, <amount> ml"; the control that adds water above the list has no time.
        let rows = app.buttons.matching(NSPredicate(format: "label MATCHES %@", #"[0-9]{1,2}[:.][0-9]{2}, [0-9]+ ml"#))
        XCTAssertTrue(rows.firstMatch.fastWaitForExistence(timeout: Self.timeout), "The drinks are not listed in the sheet")
        let before = rows.count
        let add = app.buttons["250 ml hinzufügen"].firstMatch
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout) && add.isHittable)
        XCTAssertGreaterThanOrEqual(add.frame.width, app.frame.width * 0.6)
        XCTAssertGreaterThanOrEqual(add.frame.height, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "Erfassen › Trinken")
        XCTAssertGreaterThan(before, 0)
        rows.firstMatch.swipeLeft()
        tapButton("Löschen")
        let undo = undoButtons.firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout), "No capsule inside the sheet after deleting")
        XCTAssertTrue(undo.isHittable, "The capsule is hidden behind the sheet")
        eventually("The drink is still listed after deleting") { rows.count == before - 1 }
        undo.tap()
        eventually("The drink did not come back after \"Rückgängig\"") { rows.count == before }
    }

    func testDrinkSheet_repeatOffersUndoInsideTheSheet() {
        tab("Erfassen")
        onScreen(label: "Trinken").tap()
        let rows = app.buttons.matching(NSPredicate(format: "label MATCHES %@", #"[0-9]{1,2}[:.][0-9]{2}, [0-9]+ ml"#))
        let original = rows.matching(NSPredicate(format: "label MATCHES %@", #"0?9[:.]10, 500 ml"#)).firstMatch
        let copy = rows.matching(NSPredicate(format: "label MATCHES %@", #"0?9[:.]30, 500 ml"#)).firstMatch
        let repeatButton = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@", "Noch einmal 500 ml von "
        )).firstMatch
        scrollTo(repeatButton)
        XCTAssertTrue(original.exists)
        XCTAssertFalse(copy.exists)
        repeatButton.tap()

        let undo = undoButtons.firstMatch
        eventually("The repeat action did not offer reachable undo inside the sheet") {
            undo.exists && undo.isHittable
        }
        XCTAssertTrue(copy.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(original.exists)
        undo.tap()
        XCTAssertTrue(copy.fastWaitForNonExistence(timeout: Self.timeout))
        XCTAssertTrue(original.exists)
    }

    /// Decision BU4b: the head reads "Ziel + Aktiv − Gegessen = Noch" as one element, and a tap on it opens the breakdown.
    func testCaptureHead_showsBudgetEquation() throws {
        tab("Erfassen")
        let line = budgetLine
        XCTAssertTrue(line.fastWaitForExistence(timeout: Self.timeout), "The budget line is missing")
        let label = line.label
        XCTAssertTrue(label.contains("Ziel") && label.contains("gegessen"), "The spoken sentence lacks a term: \(label)")
        // The demo Health delivers 520 kcal of active energy today; half of it counts by default.
        XCTAssertTrue(label.contains("plus 260 aktiv"), "The credited activity is missing: \(label)")
        line.tap()
        XCTAssertTrue(app.navigationBars["Aktiv heute"].fastWaitForExistence(timeout: Self.timeout), "The breakdown did not open")
        try Self.exportLayout(app, screen: "Erfassen › Aktiv heute")
        let credited = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Angerechnet'")).firstMatch
        XCTAssertTrue(credited.fastWaitForExistence(timeout: Self.timeout) && credited.isHittable,
                      "The opening summary should show how much activity counts toward the daily budget")
    }

    /// Decision NU3b: calories and macros are visible, the further nutrients fold out; an empty field stays unknown.
    func testMealSettingsShortcutOpensTheSignInPage() {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        let settings = app.buttons["Zu den KI-Einstellungen"].firstMatch
        scrollTo(settings)
        settings.tap()
        XCTAssertTrue(app.navigationBars["KI"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Mit ChatGPT anmelden"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testMealSheet_itemDeletionCanBeUndoneAndClearsOnDismissal() {
        tab("Erfassen")
        let log = app.buttons["Tagesprotokoll"].firstMatch
        scrollClearOfTabBar(log, maxSwipes: 16).tap()
        let meal = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "2 Brötchen mit Käse")).firstMatch
        eventually("The breakfast is missing from the daily log") { meal.exists && meal.isHittable }
        meal.tap()

        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Brötchen")).firstMatch
        scrollTo(item)
        item.swipeLeft()
        tapButton("Entfernen")

        let undo = undoButtons.firstMatch
        eventually("Undo is missing from the meal sheet") { undo.exists && undo.isHittable }
        XCTAssertFalse(item.exists, "The removed item is still in the meal")
        undo.tap()
        eventually("Undo did not restore the meal item") { item.exists && item.isHittable }

        item.swipeLeft()
        tapButton("Entfernen")
        eventually("Undo is missing after the second removal") { undo.exists && undo.isHittable }
        tapButton("Abbrechen")
        tapButton("Verwerfen")
        let sheet = app.navigationBars["Essen"]
        eventually("The meal sheet did not close") { !sheet.exists }
        XCTAssertFalse(undo.exists, "The discarded meal draft left an Undo action on the capture tab")
    }

    func testMealSheet_furtherNutrients_expandAndSave() {
        tab("Erfassen")
        XCTAssertTrue(budgetLine.fastWaitForExistence(timeout: Self.timeout), "The budget line is missing")
        let before = budgetLine.label
        onScreen(label: "Essen").tap()
        typeIn("Was hast du gegessen?", text: "Haferbrei")
        tapButton("Nährwerte eintragen")
        let kcal = app.textFields["Kalorien"].firstMatch
        XCTAssertTrue(kcal.fastWaitForExistence(timeout: Self.timeout), "The values form did not open")
        kcal.tap()
        kcal.typeText("320")
        // Folded out on a tap; two of the four nutrients are visible by default (fiber and sugar), none is known yet.
        // The label of the row reads "Weitere Nährwerte, 0 von 2": the name and the counter are one element.
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Weitere Nährwerte'")).firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "The row for further nutrients is missing")
        XCTAssertTrue(row.label.contains("0 von 2"), "No nutrient is known yet: \(row.label)")
        // The decimal pad covers the lower part of the sheet, including this row: close it before the tap.
        let hideKeyboard = app.buttons[AccessibilityID.Common.hideKeyboard].firstMatch
        XCTAssertTrue(hideKeyboard.fastWaitForExistence(timeout: Self.timeout), "The button above the keyboard is missing")
        hideKeyboard.tap()
        row.tap()
        let fiber = app.textFields["Ballaststoffe"].firstMatch
        // The new rows may lie below the fold of the half-height sheet.
        scrollTo(fiber)
        XCTAssertTrue(fiber.exists, "The fiber field did not appear")
        fiber.tap()
        fiber.typeText("6")
        eventually("The counter did not follow the typed value") { row.label.contains("1 von 2") }
        tapButton("Sichern")
        eventually("The meal was not saved: the budget did not change from \(before)") { budgetLine.label != before }
    }

    /// Decision KG1c: the fourth quick button opens the weight sheet; saving shows the confirmation with "Rückgängig", and undoing
    /// takes the entry away again.
    func testQuickEntry_weight_savesAndOffersUndo() throws {
        tab("Erfassen")
        // The neighbouring days keep their page previews in the tree with the same identifiers, and `firstMatch` may be such a copy
        // beside the screen; the button the user can tap is the one that is hittable.
        let buttons = app.buttons.matching(identifier: AccessibilityID.Capture.quickWeight)
        var button: XCUIElement?
        eventually("The quick button for the weight is not on screen") {
            button = buttons.allElementsBoundByIndex.first { $0.isHittable }
            return button != nil
        }
        button?.tap()
        // The sheet starts with a value (the demo data holds no weight yet), so saving needs no typing.
        XCTAssertTrue(app.navigationBars["Gewicht"].fastWaitForExistence(timeout: Self.timeout), "The weight sheet did not open")
        try Self.exportLayout(app, screen: "Erfassen › Gewicht")
        app.buttons[AccessibilityID.Capture.weightSave].firstMatch.tap()
        let confirmation = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'kg erfasst'")).firstMatch
        XCTAssertTrue(confirmation.fastWaitForExistence(timeout: Self.timeout), "The confirmation with the weight is missing")
        tapButton("Rückgängig")
        eventually("The confirmation did not disappear after undoing") { !confirmation.exists }
    }

    func testQuickEntryWeightOnPreviousDay_savesOnDisplayedDay() {
        tab("Erfassen")
        onScreen(label: "Vorheriger Tag").tap()
        // The date button includes the full date. Only count the short title on the visible page.
        func showsYesterday() -> Bool {
            app.staticTexts.matching(NSPredicate(format: "label == %@", "Gestern")).allElementsBoundByIndex.contains {
                app.frame.contains($0.frame) && !$0.frame.isEmpty
            }
        }
        eventually("The previous day did not open") { showsYesterday() }
        onScreen(label: "Gewicht").tap()
        XCTAssertTrue(app.navigationBars["Gewicht"].fastWaitForExistence(timeout: Self.timeout))
        app.buttons[AccessibilityID.Capture.weightSave].firstMatch.tap()
        waitUntilGone(app.navigationBars["Gewicht"])
        eventually("Saving the weight changed the displayed day") { showsYesterday() }
        let recent = captureButton("Letzten Eintrag bearbeiten")
        XCTAssertTrue((recent.value as? String)?.contains("kg") == true)
        XCTAssertFalse(app.buttons["Tagesprotokoll"].firstMatch.exists)
        tapButton("Rückgängig")
        waitUntilGone(recent)
    }

    func testNutrientCardKeepsAmountsAndDisclosureAccessible() throws {
        tab("Erfassen")
        let toggle = app.buttons["nutrientCard.toggle"].firstMatch
        dragUpUntilHittable(toggle)
        guard toggle.exists && toggle.isHittable else { return XCTFail("Missing nutrient disclosure") }
        let initialLabel = toggle.label
        XCTAssertTrue(["Mehr", "Weniger"].contains(initialLabel))
        let alternate = initialLabel == "Mehr" ? "Weniger" : "Mehr"
        let carbs = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Kohlenhydrate'")).firstMatch
        for label in [initialLabel, alternate] {
            eventually("Nutrient card did not reach \(label)") { toggle.exists && toggle.label == label }
            let target = app.frame.height * 0.32
            for _ in 0..<2 where abs(toggle.frame.midY - target) > 40 {
                dragPageSlowly(by: target - toggle.frame.midY)
                waitUntilScreenIsStable()
            }
            waitUntilScreenIsStable()
            XCTAssertTrue(isClearOfBars(toggle))
            XCTAssertGreaterThanOrEqual(toggle.frame.height, Self.minimumTapTarget)
            XCTAssertTrue(carbs.exists && carbs.isHittable)
            try AuditAllowlist.audit(app, screen: "Erfassen › Nährwertkarte › \(label)", for: [.textClipped])
            // The audit can leave the list on either side of the card. Search back as far as the quick
            // actions before scanning forward again. Neighbouring days can have off-screen copies.
            if !toggle.exists {
                let quickActions = app.buttons.matching(identifier: AccessibilityID.Capture.quickWeight)
                for _ in 0..<20 {
                    if toggle.exists || quickActions.allElementsBoundByIndex.contains(where: { $0.isHittable }) { break }
                    dragPage(towardsTop: true, inUpperHalf: true)
                    waitUntilScreenIsStable()
                }
            }
            dragUntilClearOfBars(toggle, towardsTopWhileAbsent: false, what: "Nutrient disclosure")
            XCTAssertEqual(toggle.label, label)
            toggle.tap()
        }
        eventually("Nutrient disclosure did not return to its initial state") { toggle.label == initialLabel }
    }

    func testEnglishDarkLogWithoutIntakeKeepsActionsAlignedAndShowsRecordedSteps() throws {
        tab("Log")
        XCTAssertTrue(app.navigationBars["Log"].fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        let actions = ["Food", "Drink", "Workout", "Weight"].map { onScreen(label: $0).frame }
        for frame in actions {
            XCTAssertEqual(frame.height, actions[0].height, accuracy: 1)
            XCTAssertEqual(frame.width, actions[0].width, accuracy: 1)
            XCTAssertGreaterThanOrEqual(frame.height, Self.minimumTapTarget)
            XCTAssertLessThan(frame.height, 76, "A quick action wrapped onto a second line")
        }
        for (first, next) in zip(actions, actions.dropFirst()) {
            XCTAssertFalse(first.intersects(next))
        }
        let amounts = [330, 500, 800].map { onScreen(label: "Log \($0) milliliters of water").frame }
        for frame in amounts {
            XCTAssertGreaterThanOrEqual(frame.minY, actions[3].maxY)
            XCTAssertGreaterThanOrEqual(frame.height, Self.minimumTapTarget)
            XCTAssertEqual(frame.midY, amounts[0].midY, accuracy: 1)
        }
        let morning = captureButton("Morning start")
        let evening = captureButton("Evening wrap-up")
        XCTAssertFalse(morning.frame.intersects(evening.frame))
        XCTAssertTrue(evening.label.contains("Checklist 0 of 5"), evening.label)
        if morning.frame.maxX <= evening.frame.minX {
            XCTAssertEqual(morning.frame.minY, evening.frame.minY, accuracy: 1)
            XCTAssertEqual(morning.frame.height, evening.frame.height, accuracy: 1)
        } else {
            XCTAssertEqual(morning.frame.width, evening.frame.width, accuracy: 1)
            XCTAssertGreaterThanOrEqual(evening.frame.minY, morning.frame.maxY)
        }
        try AuditAllowlist.audit(app, screen: "English dark Log", for: [.textClipped])

        onScreen(label: "Weekly review").tap()
        XCTAssertTrue(app.navigationBars["Weekly review"].fastWaitForExistence(timeout: Self.timeout))
        let all = app.descendants(matching: .any)
        let hint = all.matching(NSPredicate(format: "label == %@", "No meals, drinks or workouts logged.")).firstMatch
        XCTAssertTrue(hint.fastWaitForExistence(timeout: Self.timeout))
        let completed = all.matching(NSPredicate(format: "label CONTAINS %@", "1 task")).firstMatch
        XCTAssertTrue(completed.exists)
        XCTAssertFalse(all[AccessibilityID.WeekReview.calorieChart].exists)
        XCTAssertFalse(all[AccessibilityID.WeekReview.waterChart].exists)
        XCTAssertFalse(app.staticTexts["Calories"].exists)
        XCTAssertFalse(app.staticTexts["No workouts"].exists)
        let reflection = onScreen(label: "Reflect on this week")
        XCTAssertGreaterThanOrEqual(reflection.frame.height, Self.minimumTapTarget)
        let steps = app.staticTexts[AccessibilityID.WeekReview.steps].firstMatch
        XCTAssertTrue(steps.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(steps.label.filter(\.isNumber).contains("6500"), steps.label)
        XCTAssertGreaterThanOrEqual(steps.frame.minY, reflection.frame.maxY)
        XCTAssertTrue(all[AccessibilityID.WeekReview.stepChart].exists)
        try AuditAllowlist.audit(app, screen: "English dark Weekly review", for: [.textClipped])

        onScreen(label: "Previous week").tap()
        eventually("The empty week kept the current week's steps") {
            steps.exists && steps.label == "No steps from Health"
        }
        waitUntilScreenIsStable()
        XCTAssertFalse(all[AccessibilityID.WeekReview.stepChart].exists)
        XCTAssertFalse(all[AccessibilityID.WeekReview.calorieChart].exists)
        XCTAssertTrue(reflection.isHittable)
        try Self.exportLayout(app, screen: "English dark Weekly review without data")
    }

    func testEnglishDarkLogWeeklyWaterAnnouncesAmountsAndGoals() {
        tab("Log")
        onScreen(label: "Log 500 milliliters of water").tap()
        let water = app.descendants(matching: .any).matching(identifier: AccessibilityID.Capture.waterMetric)
            .matching(NSPredicate(format: "value BEGINSWITH %@", "0.5")).firstMatch
        XCTAssertTrue(water.fastWaitForExistence(timeout: Self.timeout))
        onScreen(label: "Weekly review").tap()
        let all = app.descendants(matching: .any)
        let chart = all[AccessibilityID.WeekReview.waterChart].firstMatch
        dragUntilClearOfBars(chart, towardsTopWhileAbsent: false, what: "Weekly water chart")
        // The sparse fixture is pinned to Thursday, 24 December 2026.
        for prefix in ["Monday, no water logged", "Thursday, 500 milliliters of water", "Friday, future day"] {
            let day = all.matching(NSPredicate(format: "label BEGINSWITH %@", prefix + ", water goal ")).firstMatch
            guard day.exists else { return XCTFail("Missing water announcement: \(prefix)") }
            XCTAssertTrue(day.label.hasSuffix(" milliliters"), day.label)
            XCTAssertTrue(day.label.filter(\.isNumber).hasSuffix("2000"), day.label)
        }
    }

    func testYearBoundaryWeekKeepsBothDatesClearOfTheControls() throws {
        tab("Erfassen")
        onScreen(label: "Wochenrückblick").tap()
        XCTAssertTrue(app.navigationBars["Wochenrückblick"].fastWaitForExistence(timeout: Self.timeout))
        let previous = onScreen(label: "Vorherige Woche")
        previous.tap()
        let interval = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                        "28. Dez. 2026", "3. Jan. 2027")).firstMatch
        XCTAssertTrue(interval.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        XCTAssertTrue(interval.isHittable)
        let next = onScreen(label: "Nächste Woche")
        let today = onScreen(label: "Heute")
        XCTAssertGreaterThanOrEqual(today.frame.width, 40, "The Today label must have room for the entire word.")
        XCTAssertFalse(today.frame.intersects(previous.frame))
        for control in [today, previous, next] {
            XCTAssertTrue(control.isHittable)
            XCTAssertFalse(interval.frame.intersects(control.frame))
        }
        try AuditAllowlist.audit(app, screen: "Wochenrückblick am Jahreswechsel", for: [.textClipped])
        next.tap()
        waitUntilGone(interval)
        XCTAssertFalse(next.isEnabled)
    }

    func testWeeklyStepsShowTheConnectedDailyAverage() throws {
        tab("Erfassen")
        onScreen(label: "Wochenrückblick").tap()
        XCTAssertTrue(app.navigationBars["Wochenrückblick"].fastWaitForExistence(timeout: Self.timeout))
        let calories = app.descendants(matching: .any)[AccessibilityID.WeekReview.calorieChart].firstMatch
        scrollTo(calories)
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "Erfassen › Wochenrückblick › Kalorien")
        let steps = app.staticTexts[AccessibilityID.WeekReview.steps].firstMatch
        let chart = app.descendants(matching: .any)[AccessibilityID.WeekReview.stepChart].firstMatch
        dragUntilClearOfBars(chart, towardsTopWhileAbsent: false, what: "Weekly step chart")
        XCTAssertTrue(steps.exists)
        XCTAssertGreaterThanOrEqual(chart.frame.minY, steps.frame.maxY)
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "Erfassen › Wochenrückblick › Schritte")
        XCTAssertTrue(steps.label.contains("pro Tag"), "Missing step average: \(steps.label)")
    }

    /// C4: a week without a measurement keeps the weight section with a hint, and the section leads on to "Verlauf und Ziele".
    func testWeekReview_withoutWeight_showsHintAndLinkToTrends() throws {
        tab("Erfassen")
        onScreen(label: "Wochenrückblick").tap()
        let hint = app.descendants(matching: .any).matching(identifier: AccessibilityID.WeekReview.noWeight).firstMatch
        eventually("The hint for a week without a weight is missing") {
            if !hint.isHittable { dragPage(towardsTop: false) }
            return hint.exists
        }
        try openWeightHistory(fromEmptyReview: true)
        let add = app.buttons["trend.firstWeight"].firstMatch
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout) && add.isHittable)
        XCTAssertGreaterThanOrEqual(add.frame.height, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "Erfassen › Gewicht › Erste Messung")
        add.tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Capture.weightSave].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    /// C4: one measurement is not enough for a 7-day mean; the review names the latest measurement and says what is missing.
    func testWeekReview_withOneWeight_showsLatestMeasurementAndMissingMean() throws {
        tab("Erfassen")
        let buttons = app.buttons.matching(identifier: AccessibilityID.Capture.quickWeight)
        var button: XCUIElement?
        eventually("The quick button for the weight is not on screen") {
            button = buttons.allElementsBoundByIndex.first { $0.isHittable }
            return button != nil
        }
        button?.tap()
        XCTAssertTrue(app.navigationBars["Gewicht"].fastWaitForExistence(timeout: Self.timeout), "The weight sheet did not open")
        app.buttons[AccessibilityID.Capture.weightSave].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'kg erfasst'")).firstMatch
            .fastWaitForExistence(timeout: Self.timeout), "The confirmation with the weight is missing")
        onScreen(label: "Wochenrückblick").tap()
        let latest = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Letzte Messung'")).firstMatch
        let hint = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Für ein 7-Tage-Mittel fehlen Messungen'")).firstMatch
        // A List may create its last row while the explanation is still below the viewport.
        scrollTo(latest, maxSwipes: 12)
        scrollTo(hint, maxSwipes: 12)
        XCTAssertTrue(hint.isHittable, "The hint about the missing mean is missing")
        XCTAssertGreaterThanOrEqual(hint.frame.minY, latest.frame.maxY - 1)
        try openWeightHistory(fromEmptyReview: false)
        let date = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Letzte Messung vom'")).firstMatch
        XCTAssertTrue(date.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["trend.firstWeight"].exists)
        XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.Trend.weightChart].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Kennzahlen"].exists)
        try Self.exportLayout(app, screen: "Erfassen › Gewicht › Einzelmessung")
    }

    func testWeightAndBodyFatKeepTheirOwnChartAndUnit() throws {
        tab("Erfassen")
        captureButton("Verlauf und Ziele").tap()
        XCTAssertTrue(app.navigationBars["Verlauf und Ziele"].fastWaitForExistence(timeout: Self.timeout))
        let weight = app.descendants(matching: .any)[AccessibilityID.Trend.weightRow].firstMatch
        scrollTo(weight)
        weight.tap()
        XCTAssertTrue(app.navigationBars["Gewicht"].fastWaitForExistence(timeout: Self.timeout))
        let chart = app.descendants(matching: .any)[AccessibilityID.Trend.weightChart].firstMatch
        XCTAssertTrue(chart.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(chart.label, "Gewicht")
        let bodyFat = app.descendants(matching: .any)[AccessibilityID.Trend.bodyFatChart].firstMatch
        scrollTo(bodyFat)
        XCTAssertEqual(bodyFat.label, "Körperfett")
        XCTAssertTrue((bodyFat.value as? String)?.contains("%") == true)
        XCTAssertGreaterThan(bodyFat.frame.minY, chart.frame.maxY)
        try AuditAllowlist.audit(app, screen: "Erfassen › Gewicht und Körperfett", for: [.textClipped])
    }

    private func openWeightHistory(fromEmptyReview: Bool) throws {
        // The confirmation stays across navigation in UI tests. A row behind it can
        // still report isHittable even when the capsule intercepts the tap.
        let confirmation = fromEmptyReview ? nil : undoButtons.firstMatch
        let link = app.descendants(matching: .any).matching(identifier: AccessibilityID.WeekReview.trendLink).firstMatch
        scrollClearOfTabBar(link, above: confirmation).tap()
        XCTAssertTrue(app.navigationBars["Verlauf und Ziele"].fastWaitForExistence(timeout: Self.timeout))
        let weight = app.descendants(matching: .any)[AccessibilityID.Trend.weightRow].firstMatch
        let weightTarget = scrollClearOfTabBar(weight, above: confirmation)
        waitUntilScreenIsStable()
        let screen = fromEmptyReview ? "Erfassen › Verlauf und Ziele" : "Erfassen › Verlauf und Ziele › Einzelmessung"
        try Self.exportLayout(app, screen: screen)
        weightTarget.tap()
        XCTAssertTrue(app.navigationBars["Gewicht"].fastWaitForExistence(timeout: Self.timeout))
    }

    /// Decision LM1b and LM4b: a food with values per 100 g is created, chosen with a typed amount in grams, and its item is exact.
    func testAddOwnFood_withGrams_addsExactItem() {
        tab("Erfassen")
        XCTAssertTrue(budgetLine.fastWaitForExistence(timeout: Self.timeout), "The budget line is missing")
        let before = budgetLine.label
        onScreen(label: "Essen").tap()

        // "Zuletzt" is the default list; the second segment holds the own foods.
        selectSegment("Meine Lebensmittel")
        tapButton(AccessibilityID.Food.newButton)
        typeIn(AccessibilityID.Food.nameField, text: "Skyr natur")
        let kcal = app.textFields["Kalorien"].firstMatch
        XCTAssertTrue(kcal.fastWaitForExistence(timeout: Self.timeout), "The food form did not open")
        kcal.tap()
        kcal.typeText("62")
        let hideKeyboard = app.buttons[AccessibilityID.Common.hideKeyboard].firstMatch
        XCTAssertTrue(hideKeyboard.fastWaitForExistence(timeout: Self.timeout), "The button above the keyboard is missing")
        hideKeyboard.tap()
        typeIn("Eiweiß", text: "11")
        hideKeyboard.tap()
        tapButton(AccessibilityID.Food.saveButton)

        // The new food is in the list; choosing it asks for the amount (100 g to start with).
        let row = app.buttons.matching(identifier: AccessibilityID.Food.row)
            .matching(NSPredicate(format: "label CONTAINS 'Skyr natur'")).firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "The saved food is not in the list")
        row.tap()
        let amount = app.textFields[AccessibilityID.Food.amountField].firstMatch
        XCTAssertTrue(amount.fastWaitForExistence(timeout: Self.timeout), "The amount field is missing")
        // A labeled row can expose the grams as a separate value or as part of its label.
        func showsGrams(_ text: String) -> Bool {
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label ENDSWITH %@ OR value == %@", text, text)).firstMatch.exists
        }
        let add = app.buttons[AccessibilityID.Food.addButton].firstMatch
        eventually("Missing protein for the initial 100 g") { showsGrams("11 g") }
        replaceText(of: amount, with: "0")
        eventually("An invalid amount must clear the preview and disable adding") {
            !add.isEnabled && !showsGrams("11 g")
        }
        replaceText(of: amount, with: "250")
        eventually("Protein must update before adding the food") { add.isEnabled && showsGrams("27,5 g") }
        tapButton(AccessibilityID.Food.addButton)

        // The meal view shows the item with its amount and the exact energy (250 g of 62 kcal per 100 g).
        XCTAssertTrue(app.staticTexts["250 g"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The amount of the item is missing")
        XCTAssertTrue(app.staticTexts["155 kcal"].firstMatch.exists, "The item is not exact: 155 kcal without a tilde expected")
        tapButton("Sichern")
        eventually("The meal was not saved: the budget did not change from \(before)") { budgetLine.label != before }
    }

    private func cancelEditedFood(choosing action: String, file: StaticString = #filePath, line: UInt = #line) {
        tapButton("Abbrechen", file: file, line: line)
        let prompt = app.alerts["Änderungen verwerfen?"]
        XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout), "Missing discard confirmation", file: file, line: line)
        prompt.buttons[action].tap()
        waitUntilGone(prompt, file: file, line: line)
    }

    func testFoodPickerSuggestsSearchNameWithoutSaving() {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        selectSegment("Meine Lebensmittel")
        tapButton(AccessibilityID.Food.newButton)
        typeIn(AccessibilityID.Food.nameField, text: "Apfel")
        typeIn("Kalorien", text: "52")
        tapButton(AccessibilityID.Common.hideKeyboard)
        tapButton(AccessibilityID.Food.saveButton)
        let apple = app.buttons.matching(identifier: AccessibilityID.Food.row)
            .matching(NSPredicate(format: "label CONTAINS 'Apfel'")).firstMatch
        XCTAssertTrue(apple.fastWaitForExistence(timeout: Self.timeout))
        apple.tap()
        tapButton(AccessibilityID.Food.addButton)
        XCTAssertTrue(app.staticTexts["100 g"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        let addFood = app.buttons["meal.addFood"].firstMatch
        scrollTo(addFood)
        addFood.tap()
        let search = app.textFields[AccessibilityID.Food.searchField].firstMatch
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("Haferdrink")
        tapButton(AccessibilityID.Food.newButton)
        let name = app.textFields[AccessibilityID.Food.nameField].firstMatch
        XCTAssertTrue(name.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(name.value as? String, "Haferdrink")
        tapButton("Abbrechen")
        waitUntilGone(name)
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.alerts["Änderungen verwerfen?"].exists)

        tapButton(AccessibilityID.Food.newButton)
        replaceText(of: name, with: "Haferdrink ungesüßt")
        app.navigationBars["Neues Lebensmittel"].swipeDown()
        XCTAssertEqual(name.value as? String, "Haferdrink ungesüßt")
        cancelEditedFood(choosing: "Weiterbearbeiten")
        XCTAssertEqual(name.value as? String, "Haferdrink ungesüßt")
        cancelEditedFood(choosing: "Verwerfen")
        waitUntilGone(name)
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(search.value as? String, "Haferdrink")
        XCTAssertFalse(app.buttons.matching(identifier: AccessibilityID.Food.row)
            .matching(NSPredicate(format: "label CONTAINS 'Haferdrink'")).firstMatch.exists)
    }

    func testExistingFoodProtectsCalorieEditsAndKeepsDeleteConfirmation() {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        selectSegment("Meine Lebensmittel")
        tapButton(AccessibilityID.Food.newButton)
        typeIn(AccessibilityID.Food.nameField, text: "Haferkleie")
        typeIn("Kalorien", text: "340")
        tapButton(AccessibilityID.Common.hideKeyboard)
        tapButton(AccessibilityID.Food.saveButton)

        let row = app.buttons.matching(identifier: AccessibilityID.Food.row)
            .matching(NSPredicate(format: "label CONTAINS 'Haferkleie'")).firstMatch
        let kcal = app.textFields["Kalorien"].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        row.swipeLeft()
        tapButton("Bearbeiten")
        replaceText(of: kcal, with: "350")
        tapButton(AccessibilityID.Common.hideKeyboard)
        app.navigationBars["Lebensmittel"].swipeDown()
        XCTAssertEqual(kcal.value as? String, "350")
        cancelEditedFood(choosing: "Verwerfen")
        waitUntilGone(kcal)

        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        row.swipeLeft()
        tapButton("Bearbeiten")
        XCTAssertTrue(kcal.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(kcal.value as? String, "340")
        replaceText(of: kcal, with: "360")
        tapButton(AccessibilityID.Common.hideKeyboard)
        let delete = app.buttons["Lebensmittel löschen"].firstMatch
        scrollTo(delete)
        delete.tap()
        tapButton("Löschen")
        waitUntilGone(app.buttons[AccessibilityID.Food.saveButton].firstMatch)
        XCTAssertTrue(app.buttons[AccessibilityID.Food.newButton].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(row.exists)
    }

    func testMealTextDoesNotSuggestFoodName() {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        selectSegment("Meine Lebensmittel")
        typeIn("Was hast du gegessen?", text: "Frühstück")
        tapButton(AccessibilityID.Common.hideKeyboard)
        tapButton(AccessibilityID.Food.newButton)
        let name = app.textFields[AccessibilityID.Food.nameField].firstMatch
        XCTAssertTrue(name.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue((name.value as? String ?? "").isEmpty || name.value as? String == name.placeholderValue)
    }

    func testFoodSaveFailure_keepsFormAndRetryCreatesOneFood() {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        selectSegment("Meine Lebensmittel")
        tapButton(AccessibilityID.Food.newButton)

        let foodName = "Haferflocken zum Frühstück"
        typeIn(AccessibilityID.Food.nameField, text: foodName)
        let nameField = app.textFields[AccessibilityID.Food.nameField].firstMatch
        let kcal = app.textFields["Kalorien"].firstMatch
        XCTAssertTrue(kcal.fastWaitForExistence(timeout: Self.timeout))
        kcal.tap()
        kcal.typeText("372")
        tapButton(AccessibilityID.Common.hideKeyboard)
        tapButton(AccessibilityID.Food.saveButton)

        let alert = app.alerts["Lebensmittel konnte nicht gesichert werden."].firstMatch
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout))
        alert.buttons["OK"].tap()
        waitUntilGone(alert)
        cancelEditedFood(choosing: "Weiterbearbeiten")
        XCTAssertEqual(nameField.value as? String, foodName)
        XCTAssertEqual(kcal.value as? String, "372")

        tapButton(AccessibilityID.Food.saveButton)
        waitUntilGone(nameField)
        let rows = app.buttons.matching(identifier: AccessibilityID.Food.row)
            .matching(NSPredicate(format: "label CONTAINS %@", foodName))
        XCTAssertTrue(rows.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(rows.count, 1)
    }
}
