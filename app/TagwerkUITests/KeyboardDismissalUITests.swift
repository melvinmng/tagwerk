import XCTest

/// The window-wide tap that closes the keyboard (`KeyboardDismissal.swift`) must not swallow the tap on a control: with the keyboard
/// open, one tap on a button, a segment or a row performs its action (and still closes the keyboard).
final class KeyboardDismissalUITests: UITestCase {
    func testMealAutofocusDismissesKeyboardWithoutLosingInput() {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: Self.timeout) else {
            return XCTFail("The new meal did not focus its input")
        }
        // Send text to the initial responder without tapping the field or switching sources.
        app.typeText("Skyr")
        let field = app.textFields["Was hast du gegessen?"].firstMatch
        eventually("The focused meal field did not receive the complete query") {
            field.exists && field.value as? String == "Skyr"
        }
        let done = app.buttons[AccessibilityID.Common.hideKeyboard].firstMatch
        guard done.waitForExistence(timeout: Self.timeout), done.isHittable else {
            return XCTFail("The initial meal keyboard has no reachable dismissal button")
        }
        done.tap()
        waitUntilGone(keyboard)
        XCTAssertEqual(field.value as? String, "Skyr")
    }

    /// The meal sheet puts the focus into its text field on its own. The first tap on the segment "Meine Lebensmittel" has to select
    /// it; before the fix it only closed the keyboard, the sheet re-laid out and the touch-up landed outside the segment.
    func testSegmentTap_withKeyboardOpen_selectsSegmentInOneTap() throws {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        let segment = app.buttons["Meine Lebensmittel"].firstMatch
        XCTAssertTrue(segment.fastWaitForExistence(timeout: Self.timeout), "The segment is missing")
        XCTAssertTrue(app.keyboards.firstMatch.fastWaitForExistence(timeout: Self.timeout), "The text field did not take the focus")

        segment.tap()

        eventually("The first tap on the segment did not select it") { segment.isSelected }
        try Self.exportLayout(app, screen: "Erfassen › Meine Lebensmittel")
    }

    /// A tap on empty space of the sheet still closes the keyboard (#184): the sheet title is not an input.
    func testTapOnSheetTitle_closesKeyboard() {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        XCTAssertTrue(app.keyboards.firstMatch.fastWaitForExistence(timeout: Self.timeout), "The text field did not take the focus")

        app.navigationBars["Essen"].staticTexts["Essen"].firstMatch.tap()

        waitUntilGone(app.keyboards.firstMatch)
    }

    func testBodyProfileNumberFields_hideKeyboardAndKeepValues() {
        tab("Einstellungen")
        openSettingsRow("Erfassen")

        for (identifier, value) in [(AccessibilityID.BodyProfile.heightField, "180"),
                                    (AccessibilityID.BodyProfile.birthYearField, "1994")] {
            let field = app.textFields[identifier].firstMatch
            scrollTo(field)
            replaceText(of: field, with: value)
            dismissNumberKeyboard()
            XCTAssertEqual(field.value as? String, value, "The field lost its value after dismissing the keyboard")
        }
    }

    func testBarcodeManualField_hideKeyboardAndKeepValue() {
        tab("Erfassen")
        onScreen(label: "Essen").tap()
        selectSegment("Meine Lebensmittel")
        let row = app.buttons[AccessibilityID.FoodLookup.scanRow].firstMatch
        scrollTo(row)
        row.tap()
        let field = app.textFields[AccessibilityID.FoodLookup.manualField].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("4000000000006")
        dismissNumberKeyboard()
        XCTAssertEqual(field.value as? String, "4000000000006")
        XCTAssertTrue(app.buttons[AccessibilityID.FoodLookup.manualSubmit].firstMatch.exists)
    }

    private func dismissNumberKeyboard(file: StaticString = #filePath, line: UInt = #line) {
        let buttons = app.buttons.matching(identifier: AccessibilityID.Common.hideKeyboard)
        XCTAssertTrue(buttons.firstMatch.fastWaitForExistence(timeout: Self.timeout), "Keyboard dismissal button missing", file: file, line: line)
        XCTAssertEqual(buttons.count, 1, "Expected one keyboard dismissal button", file: file, line: line)
        buttons.firstMatch.tap()
        waitUntilGone(app.keyboards.firstMatch)
    }
}
