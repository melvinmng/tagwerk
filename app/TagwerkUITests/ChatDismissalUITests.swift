import XCTest

final class ChatDismissalUITests: AssistantCardUITestCase {
    func testSwipeAndKeepEditingPreserveRevisionUntilExplicitDiscard() {
        openProposedCard()
        tapButton("Im Chat anpassen …")
        let field = app.textFields["chat.composer"].firstMatch
        let reference = app.buttons["Bezug entfernen"].firstMatch
        XCTAssertTrue(reference.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("Lieber morgen")
        onScreen(.staticText, label: "Kontext: Aufgaben").tap()
        waitUntilGone(app.keyboards.firstMatch)

        let bar = app.navigationBars.containing(.button, identifier: "Fertig").firstMatch
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout))
        bar.swipeDown()
        XCTAssertEqual(field.value as? String, "Lieber morgen")
        bar.buttons["Fertig"].tap()
        let alert = app.alerts["Ungesendete Nachricht verwerfen?"].firstMatch
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout))
        alert.buttons["Weiter bearbeiten"].tap()
        waitUntilGone(alert)
        XCTAssertEqual(field.value as? String, "Lieber morgen")
        XCTAssertTrue(reference.exists)

        replaceText(of: field, with: "Erst am Freitag")
        XCTAssertEqual(field.value as? String, "Erst am Freitag")
        bar.buttons["Fertig"].tap()
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout))
        // The proposal behind the alert has its own discard button.
        alert.buttons["Verwerfen"].tap()
        waitUntilGone(field)
        onScreen(label: "Assistent").tap()
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertNotEqual(field.value as? String, "Erst am Freitag")
        XCTAssertFalse(app.staticTexts["Erst am Freitag"].firstMatch.exists)
        XCTAssertFalse(reference.exists)
        XCTAssertTrue(app.buttons["Bestätigen"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts["Überarbeitet"].firstMatch.exists)
        bar.buttons["Fertig"].tap()
        waitUntilGone(field)
    }

    func testWhitespaceClosesWithoutConfirmation() {
        tab("Aufgaben")
        onScreen(label: "Assistent").tap()
        let field = app.textFields["chat.composer"].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText(" ")
        let done = app.navigationBars.buttons["Fertig"].firstMatch
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout))
        done.tap()
        waitUntilGone(field)
    }
}
