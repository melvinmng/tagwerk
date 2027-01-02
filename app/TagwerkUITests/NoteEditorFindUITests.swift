import XCTest

/// Find runs in the note's own text editor. The first authentication enables protection, the next denies
/// the first manual unlock after relocking, and the final one allows the user to reopen the note.
final class NoteEditorFindUITests: NoteLockUITestCase {
    override var authenticationAnswers: String { "succeed,fail,succeed" }

    private var findField: XCUIElement {
        // UIKit can expose the find input as either a search field or a text field.
        app.descendants(matching: .any).matching(NSPredicate(
            format: "elementType IN %@", [XCUIElement.ElementType.searchField.rawValue, XCUIElement.ElementType.textField.rawValue]
        )).firstMatch
    }

    private func find(_ query: String) {
        tapButton("Mehr")
        tapButton("In Notiz suchen")
        XCTAssertTrue(findField.fastWaitForExistence(timeout: Self.timeout), "The find navigator did not open")
        replaceText(of: findField, with: query)
        eventually("The search field did not receive the query") { (findField.value as? String)?.contains(query) == true }
    }

    func testFindInLongDraftNavigatesBothWaysWithoutEditing() throws {
        openOwnNotes()
        let note = card(Self.ideasTitle)
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout))
        note.tap()
        tapButton("Mehr")
        tapButton("Bearbeiten")
        XCTAssertTrue(app.keyboards.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        let editor = app.textViews.firstMatch
        let suffix = "\n739" + String(repeating: "\n", count: 48) + "739"
        let draft = try XCTUnwrap(editor.value as? String) + suffix
        app.typeText(suffix)
        eventually("The draft is incomplete") { editor.value as? String == draft }

        find("739")
        // The system supplies the direction buttons in the device language.
        for pattern in [".*(nächst|weiter|next).*", ".*(vorherig|vorig|rückwärts|previous).*"] {
            let arrow = app.buttons.matching(NSPredicate(format: "label MATCHES[cd] %@", pattern)).firstMatch
            eventually("Missing or disabled find direction: \(pattern)") { arrow.exists && arrow.isHittable && arrow.isEnabled }
            arrow.tap()
            XCTAssertEqual(editor.value as? String, draft)
        }
        app.navigationBars.buttons["Fertig"].firstMatch.tap()
        waitUntilGone(findField)
        XCTAssertTrue(pageText(Self.ideasTitle).fastWaitForExistence(timeout: 3 * Self.timeout))
        tapButton("Mehr")
        tapButton("Bearbeiten")
        XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(editor.value as? String, draft)
        XCTAssertFalse(findField.exists)
    }

    func testLockDismissesFindOpenedFromPageAndDoesNotRestoreIt() {
        openOwnNotes()
        lockWithIntro(Self.giftTitle)
        card(Self.giftTitle).tap()
        XCTAssertTrue(pageText(Self.giftPreview).fastWaitForExistence(timeout: 3 * Self.timeout))
        find("Kochbuch")
        tapButton("Mehr")
        tapButton("Jetzt sperren")
        XCTAssertTrue(app.descendants(matching: .any)["lock.note"].fastWaitForExistence(timeout: Self.timeout))
        waitUntilGone(findField)
        XCTAssertFalse(app.textViews.firstMatch.exists)
        // The editor never automatically reauthenticates after an explicit lock.
        tapButton("lock.open")
        waitUntilScreenIsStable()
        XCTAssertTrue(app.descendants(matching: .any)["lock.note"].exists)
        XCTAssertFalse(pageText(Self.giftPreview).exists)
        XCTAssertFalse(findField.exists)
        tapButton("lock.open")
        XCTAssertTrue(pageText(Self.giftPreview).fastWaitForExistence(timeout: 3 * Self.timeout))
        tapButton("Mehr")
        tapButton("Bearbeiten")
        XCTAssertTrue(app.textViews.firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(findField.exists, "The find field returned after unlocking")
    }
}
