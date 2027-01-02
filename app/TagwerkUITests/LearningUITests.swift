import XCTest

@MainActor
final class LearningUITests: UITestCase {
    override var launchesInSetUp: Bool { false }

    private func openPlugins(_ modules: String, extra: [String] = []) {
        launchApp(extraArguments: Self.morningClockArguments + ["-TagwerkUITestModules", modules] + extra)
        tab("Plugins")
        XCTAssertTrue(app.navigationBars["Plugins"].fastWaitForExistence(timeout: Self.timeout))
    }

    private func row(_ id: String) -> XCUIElement {
        let button = app.buttons[id].firstMatch
        dragUntilClearOfBars(button, towardsTopWhileAbsent: false, what: id)
        XCTAssertGreaterThanOrEqual(button.frame.height, Self.minimumTapTarget)
        return button
    }

    func testCardsOnlyDistinguishesTheFirstDeckAndItsFirstCard() {
        openPlugins("recall")
        row("plugins.recall").tap()
        let addDeck = row("recall.newDeck")
        XCTAssertEqual(addDeck.label, "Lege deinen ersten Stapel an")
        XCTAssertEqual(app.buttons.matching(identifier: "recall.newDeck").count, 1)
        XCTAssertFalse(app.buttons["study.addGoal"].exists)
        XCTAssertFalse(app.staticTexts["Keine Karten fällig"].exists)
        XCTAssertFalse(app.buttons["recall.study"].exists)
        XCTAssertTrue(app.buttons["recall.transfer"].exists)
        addDeck.tap()
        typeIn("recall.name", text: "Orbit")
        row("recall.saveDeck").tap()
        let deck = row("recall.deck")
        XCTAssertFalse(app.staticTexts["Keine Karten fällig"].exists)
        deck.tap()
        XCTAssertEqual(row("recall.newCard").label, "Erste Lernkarte anlegen")
        XCTAssertEqual(app.buttons.matching(identifier: "recall.newCard").count, 1)
        XCTAssertFalse(app.staticTexts["Keine Karten fällig"].exists)
        XCTAssertFalse(app.buttons["recall.study"].exists)
    }

    func testRatingTheLastDueCardFinishesTheQueueButKeepsTheDeck() {
        openPlugins("recall", extra: ["-TagwerkUITestRecallDue"])
        row("plugins.recall").tap()
        let study = row("recall.study")
        XCTAssertTrue(app.staticTexts["Heute fällig oder neu: 1"].exists)
        XCTAssertFalse(app.staticTexts["Keine Karten fällig"].exists)
        study.tap()
        row("recall.flip").tap()
        row("recall.rate.easy").tap()
        XCTAssertTrue(app.staticTexts["recall.result"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Fertig")
        XCTAssertTrue(app.staticTexts["Keine Karten fällig"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(study.exists)
        XCTAssertEqual(row("recall.deck").label, "Planets")
    }
}
