import XCTest

/// The action cards of the assistant offer "Anpassen" (plan ki-vorschlaege-anpassen, task B1). The chat runs on the demo
/// transport (`-TagwerkDemoAI`), whose scripted answer proposes the task "Demo-Aufgabe"; nothing is sent.
@MainActor
class AssistantCardUITestCase: UITestCase {
    override var extraLaunchArguments: [String] { ["-TagwerkDemoAI"] }

    func openChatComposer(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        tab("Aufgaben")
        onScreen(label: "Assistent", file: file, line: line).tap()
        let field = app.textFields["chat.composer"].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "The chat has no message field", file: file, line: line)
        field.tap()
        return field
    }

    func openProposedCard(file: StaticString = #filePath, line: UInt = #line) {
        let field = openChatComposer(file: file, line: line)
        field.typeText("Leg eine Aufgabe an")
        tapButton("Senden")
        XCTAssertTrue(app.buttons["Bestätigen"].firstMatch.fastWaitForExistence(timeout: 20), "The proposed card did not appear", file: file, line: line)
    }
}

final class AssistantCardUITests: AssistantCardUITestCase {
    func testCredentialAlert_keepsDraftEditableUntilResent() {
        let field = openChatComposer()
        let draft = "Passwort prüfen"
        field.typeText(draft)
        tapButton("Senden")

        let alert = app.alerts["Mögliche Zugangsdaten erkannt"]
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout))
        alert.buttons["OK"].tap()
        waitUntilGone(alert)
        XCTAssertEqual(field.value as? String, draft)

        replaceText(of: field, with: "Leg eine Aufgabe an")
        tapButton("Senden")
        XCTAssertTrue(app.buttons["Bestätigen"].firstMatch.fastWaitForExistence(timeout: 20))
    }

    func testReuseMessageAsDraftCancelsOrReplacesWithoutSending() {
        openProposedCard()
        tapButton("Im Chat anpassen …")
        let field = app.textFields["chat.composer"].firstMatch
        let reference = app.buttons["Bezug entfernen"].firstMatch
        XCTAssertTrue(reference.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("Lieber morgen")
        onScreen(.staticText, label: "Kontext: Aufgaben").tap()
        waitUntilGone(app.keyboards.firstMatch)

        let original = "Leg eine Aufgabe an"
        func chooseDraft() {
            onScreen(.any, label: original).press(forDuration: 1)
            onScreen(label: "Als Entwurf verwenden").tap()
            XCTAssertTrue(app.alerts["Entwurf ersetzen?"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        }
        chooseDraft()
        tapButton("Abbrechen")
        waitUntilGone(app.alerts.firstMatch)
        XCTAssertEqual(field.value as? String, "Lieber morgen")
        XCTAssertTrue(reference.exists)

        chooseDraft()
        tapButton("Ersetzen")
        eventually("The message must be editable without the previous proposal reference") {
            field.value as? String == original && !reference.exists
        }
        replaceText(of: field, with: "Morgen")
        XCTAssertEqual(field.value as? String, "Morgen")
        onScreen(.staticText, label: "Kontext: Aufgaben").tap()
        waitUntilGone(app.keyboards.firstMatch)
        XCTAssertTrue(app.descendants(matching: .any)[original].firstMatch.exists)
        XCTAssertTrue(app.buttons["Bestätigen"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Überarbeitet"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Verworfen"].firstMatch.exists)
    }

    /// "Anpassen" opens the sheet with the fields; a new title written with "Fertig" shows on the card with the mark, and the
    /// card is still a proposal (nothing was carried out).
    func testActionCard_adjustButton_opensSheet() throws {
        openProposedCard()
        waitUntilScreenIsStable()
        let read = app.buttons["Vorlesen"].firstMatch
        let copy = app.buttons["Kopieren"].firstMatch
        for button in [read, copy] {
            XCTAssertTrue(button.fastWaitForExistence(timeout: Self.timeout))
            // The accessibility frame is reconstructed from fractional screen coordinates.
            XCTAssertGreaterThanOrEqual(button.frame.height, Self.minimumTapTarget)
        }
        XCTAssertFalse(read.frame.intersects(copy.frame))
        XCTAssertFalse(app.buttons["Alle anpassen …"].firstMatch.exists)
        try Self.exportLayout(app, screen: "Chat › Vorschlag")
        tapButton("Anpassen")
        XCTAssertTrue(app.navigationBars["Vorschlag anpassen"].fastWaitForExistence(timeout: Self.timeout), "The sheet did not open")

        let title = app.descendants(matching: .any)["proposal.title"].firstMatch
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout), "The sheet has no title field")
        try Self.exportLayout(app, screen: "Chat › Anpassen")
        replaceText(of: title, with: "Zahnarzt anrufen")
        // The chat behind the sheet has a "Fertig" of its own; this one belongs to the sheet.
        app.navigationBars["Vorschlag anpassen"].buttons["Fertig"].tap()

        waitFor("Zahnarzt anrufen")
        waitFor("von dir angepasst")
        XCTAssertTrue(app.buttons["Bestätigen"].firstMatch.exists, "The adjusted card must stay a proposal")
        // The sheet offers the way back once the card carries the mark.
        tapButton("Anpassen")
        tapButton("Zurück zum Vorschlag der KI")
        waitFor("Demo-Aufgabe")
        XCTAssertFalse(app.descendants(matching: .any)["von dir angepasst"].exists, "The mark must be gone after the reset")
    }
}

/// The three buttons of a card in the largest text size: "Bestätigen" gets its own row, nothing leaves the screen.
final class AssistantCardLargeTextUITests: AssistantCardUITestCase {
    override var extraLaunchArguments: [String] { super.extraLaunchArguments + ["-TagwerkUITestTextSize", "accessibility5"] }

    func testActionCard_threeButtons_wrapInLargestTextSize() throws {
        openProposedCard()
        let decline = app.buttons["Verwerfen"].firstMatch
        let adjust = app.buttons["Anpassen"].firstMatch
        let confirm = app.buttons["Bestätigen"].firstMatch
        for button in [decline, adjust, confirm] { XCTAssertTrue(button.fastWaitForExistence(timeout: Self.timeout), "\(button) missing") }

        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "AX5-Chat-Vorschlag")
        let revise = app.buttons["Im Chat anpassen …"].firstMatch
        let input = app.textFields["chat.composer"].firstMatch
        XCTAssertTrue(revise.isHittable && input.isHittable)
        XCTAssertGreaterThan(revise.frame.height, 80, "The two-line action must contain its whole title")
        XCTAssertGreaterThanOrEqual(revise.frame.minY, confirm.frame.maxY)
        XCTAssertLessThanOrEqual(revise.frame.maxY, input.frame.minY)
        let screen = app.windows.firstMatch.frame
        for (name, button) in [("Verwerfen", decline), ("Anpassen", adjust), ("Bestätigen", confirm)] {
            XCTAssertGreaterThanOrEqual(button.frame.minX, screen.minX, "\(name) leaves the screen on the left")
            XCTAssertLessThanOrEqual(button.frame.maxX, screen.maxX + 1, "\(name) leaves the screen on the right")
            XCTAssertGreaterThanOrEqual(button.frame.width, Self.minimumTapTarget, "\(name) is too narrow")
            XCTAssertGreaterThanOrEqual(button.frame.height, Self.minimumTapTarget, "\(name) is too short")
        }
        XCTAssertLessThanOrEqual(decline.frame.maxY, adjust.frame.minY + 1)
        // "Bestätigen" in its own row below the other two (they may share a row or wrap themselves).
        XCTAssertGreaterThanOrEqual(confirm.frame.minY, max(decline.frame.maxY, adjust.frame.maxY) - 1,
                                    "\"Bestätigen\" must sit below \"Verwerfen\" and \"Anpassen\" in the largest text size "
                                    + "(Verwerfen \(decline.frame), Anpassen \(adjust.frame), Bestätigen \(confirm.frame))")
    }
}

/// The follow-up line of the sheet "Vorschlag anpassen": the answer of the demo ChatGPT fills the title field and carries the
/// mark of ChatGPT, "Rückgängig" brings back the title from before, and the card changes only with "Fertig".
final class AssistantCardFollowUpUITests: AssistantCardUITestCase {
    func testFollowUp_fillsFieldsUndoAndCardChangesOnlyWithDone() {
        openProposedCard()
        tapButton("Anpassen")
        let sheet = app.navigationBars["Vorschlag anpassen"]
        XCTAssertTrue(sheet.fastWaitForExistence(timeout: Self.timeout), "The sheet did not open")

        // A quick reply sends the message; the demo answer adds "(später)" to the title.
        let reply = app.buttons["Später"].firstMatch
        XCTAssertTrue(reply.fastWaitForExistence(timeout: Self.timeout), "The sheet has no quick reply")
        reply.tap()
        waitFor("von ChatGPT angepasst")
        let title = app.descendants(matching: .any)["proposal.title"].firstMatch
        eventually("The title field did not take the answer") { ((title.value as? String) ?? "").contains("(später)") }

        // The card behind the sheet has not changed yet.
        tapButton("Rückgängig")
        eventually("Rückgängig did not bring the title back") { ((title.value as? String) ?? "") == "Demo-Aufgabe" }

        // Answer again and take it over with "Fertig": the card shows the new title and the mark of ChatGPT.
        app.buttons["Später"].firstMatch.tap()
        eventually("The title field did not take the second answer") { ((title.value as? String) ?? "").contains("(später)") }
        sheet.buttons["Fertig"].tap()
        waitFor("Demo-Aufgabe (später)")
        waitFor("von ChatGPT angepasst")
        XCTAssertTrue(app.buttons["Bestätigen"].firstMatch.exists, "The adjusted card must stay a proposal")
    }
}

/// The chip over the input names the reference, "Senden" revises the open cards, the old card stays in the
/// chat as "Überarbeitet" and the demo ChatGPT proposes a new one (task B5).
final class AssistantReviseAllUITests: AssistantCardUITestCase {
    func testReviseAll_marksOldCardAsRevisedAndProposesNew() throws {
        openProposedCard()
        tapButton("Im Chat anpassen …")
        waitFor("Zum offenen Vorschlag")
        waitUntilScreenIsStable()
        let cancel = app.buttons["Bezug entfernen"].firstMatch
        XCTAssertTrue(cancel.isHittable)
        XCTAssertGreaterThanOrEqual(cancel.frame.height, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(cancel.frame.width, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "Chat › Vorschlag im Chat anpassen")
        let field = app.textFields["Nachricht …"].firstMatch
        field.tap()
        field.typeText("Lieber nächste Woche")
        tapButton("Senden")

        waitFor("Überarbeitet")
        // A new proposal follows; the chip is gone with the send.
        XCTAssertTrue(app.buttons["Bestätigen"].firstMatch.fastWaitForExistence(timeout: 20), "No new proposal after the revision")
        XCTAssertFalse(app.descendants(matching: .any)["Zum offenen Vorschlag"].exists, "The reference must end with the send")
    }
}

final class AssistantBatchLayoutUITests: AssistantCardUITestCase {
    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + ["-TagwerkUITestTwoProposals", "-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"]
    }

    func testRemovingRevisionReferenceKeepsBothSuggestionsPending() throws {
        openProposedCard()
        let confirm = app.buttons["Alle bestätigen (2)"].firstMatch
        let revise = app.buttons["Alle anpassen …"].firstMatch
        XCTAssertTrue(confirm.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        let input = app.textFields["chat.composer"].firstMatch
        XCTAssertTrue(revise.isHittable && confirm.isHittable)
        XCTAssertFalse(revise.frame.intersects(confirm.frame))
        XCTAssertLessThanOrEqual(confirm.frame.maxY, input.frame.minY)
        try Self.exportLayout(app, screen: "AX3-dark-Chat-Zwei-Vorschläge")
        revise.tap()
        waitFor("Zu allen 2 Vorschlägen")
        let cancel = app.buttons["Bezug entfernen"].firstMatch
        let keyboard = app.keyboards.firstMatch
        eventually("The keyboard must leave the revision reference and message field accessible") {
            keyboard.exists && input.isHittable && cancel.isHittable
                && cancel.frame.maxY <= input.frame.minY && input.frame.maxY <= keyboard.frame.minY + 1
        }
        waitUntilScreenIsStable()
        XCTAssertTrue(confirm.exists)
        XCTAssertLessThanOrEqual(confirm.frame.maxY, cancel.frame.minY)
        try Self.exportLayout(app, screen: "AX3-dark-Chat-Bezug")
        cancel.tap()
        XCTAssertTrue(revise.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(confirm.exists)
        XCTAssertFalse(cancel.exists)
        XCTAssertFalse(app.staticTexts["Überarbeitet"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Verworfen"].firstMatch.exists)
    }
}
