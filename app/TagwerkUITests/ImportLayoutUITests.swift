import XCTest

/// Inspect the real import forms with in-process fixtures. No item is saved to a shared container.
final class ImportLayoutUITests: UITestCase {
    override var launchesInSetUp: Bool { false }

    private func inspect(_ target: String, title: String) throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "share.\(target)"])
        let bar = app.navigationBars[title].firstMatch
        guard bar.waitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing import preview for \(target)")
            return
        }
        let cancel = bar.buttons["Abbrechen"].firstMatch
        eventually("Cannot close import for \(target)") { cancel.exists && cancel.isHittable }
        try AuditAllowlist.audit(app, screen: "Teilen › \(title)", for: [.textClipped])
        cancel.tap()
        waitUntilGone(bar)
    }

    func testSharedTask() throws { try inspect("task", title: "Neue Aufgabe") }
    func testSharedMail() throws { try inspect("mailTask", title: "Mail zu Aufgabe") }
    func testSharedNote() throws { try inspect("note", title: "Neue Notiz") }
    func testSharedShoppingList() throws { try inspect("shopping", title: "Einkauf") }
    func testSharedRecipe() throws { try inspect("recipe", title: "Rezept hinzufügen") }
}

final class SetupLayoutUITests: UITestCase {
    func testRestartSetupAndSkipAvailableSteps() throws {
        tab("Einstellungen")
        let restart = app.buttons["Einrichtung erneut starten"].firstMatch
        scrollTo(restart, maxSwipes: 16)
        restart.tap()
        let setup = app.navigationBars["Willkommen"].firstMatch
        XCTAssertTrue(setup.waitForExistence(timeout: Self.timeout))
        for number in 1...6 {
            let title = app.staticTexts["setup.title.\(number)"].firstMatch
            // A previously connected account or an existing notification grant can skip the last steps.
            if number >= 5 && !title.waitForExistence(timeout: 2) { continue }
            XCTAssertTrue(title.waitForExistence(timeout: Self.timeout), "Missing setup step \(number)")
            try AuditAllowlist.audit(app, screen: "Einrichtung \(number)", for: [.textClipped])
            let skip = app.buttons["Überspringen"].firstMatch
            scrollTo(skip)
            skip.tap()
            waitUntilGone(title)
        }
        waitUntilGone(setup)
    }
}
