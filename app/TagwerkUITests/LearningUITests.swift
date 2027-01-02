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

    func testGoalsOnlyExampleExplainsBookingAndRecallWithoutCreatingAUnit() {
        openPlugins("studyGoals")
        row("plugins.studyGoals").tap()
        let example = app.descendants(matching: .any)["study.example"].firstMatch
        dragUntilClearOfBars(example, towardsTopWhileAbsent: false, what: "Exam example")
        XCTAssertEqual(example.label, "Beispiel · Statistik am 18. Juni")
        XCTAssertGreaterThanOrEqual(example.frame.height, Self.minimumTapTarget)
        XCTAssertFalse(app.buttons["recall.newDeck"].exists)
        example.tap()
        let time = app.staticTexts["study.example.time"].firstMatch
        XCTAssertTrue(time.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(time.label.contains("Konfidenzintervalle"))
        XCTAssertTrue(time.label.contains("30 Minuten"))
        XCTAssertTrue(time.label.contains("5 Minuten"))
        let booking = app.staticTexts["study.example.booking"].firstMatch
        scrollTo(booking)
        XCTAssertTrue(booking.label.contains("Tagesplan bestätigst"))
        let recall = app.staticTexts["study.example.recall"].firstMatch
        scrollTo(recall)
        XCTAssertTrue(recall.label.contains("aus dem Kopf"))
        XCTAssertTrue(recall.label.contains("nächste Wiederholung"))
        XCTAssertFalse(app.buttons["study.addUnit"].exists)
        XCTAssertFalse(app.buttons["study.select"].exists)
        let add = app.buttons["study.addGoal"].firstMatch
        dragUntilClearOfBars(add, towardsTopWhileAbsent: true, what: "Add goal")
        add.tap()
        typeIn("study.title", text: "Orbit")
        tapButton("study.save")
        let hint = app.staticTexts["study.firstUnit"].firstMatch
        XCTAssertTrue(hint.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(example.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "study.addUnit").count, 1)
        XCTAssertFalse(app.staticTexts["study.summary"].exists)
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
