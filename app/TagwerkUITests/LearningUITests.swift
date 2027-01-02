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

    func testCreateDocumentFromLearningAndPracticeItsCardsDirectly() {
        openPlugins("notes,recall")
        row("plugins.learning").tap()
        row("learning.add").tap()
        tapButton("Dokument erstellen")
        let first = app.descendants(matching: .any)["learning.line.0"].firstMatch
        XCTAssertTrue(first.fastWaitForExistence(timeout: Self.timeout))
        replaceText(of: first, with: "Planet == Mars")
        let count = app.staticTexts["learning.count"].firstMatch
        eventually("Missing live card count") { count.label.contains("1") }
        tapButton("learning.save")
        waitUntilGone(first)
        XCTAssertTrue(row("learning.document").label.contains("Planet"))
        row("learning.practice").tap()
        let front = app.staticTexts["recall.side"].firstMatch
        XCTAssertTrue(front.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(front.value as? String, "Planet")
    }

    func testCancelMarkdownPreviewLeavesDashboardUnchanged() {
        openPlugins("notes,recall", extra: ["-TagwerkUITestLearningMarkdown"])
        row("plugins.learning").tap()
        row("learning.add").tap()
        tapButton("Lerninhalte importieren")
        row("learning.transfer.file").tap()
        let preview = app.staticTexts["Planet → Mars"].firstMatch
        dragUntilClearOfBars(preview, towardsTopWhileAbsent: false, what: "Markdown card preview")
        XCTAssertTrue(preview.exists)
        row("learning.transfer.cancel").tap()
        waitUntilGone(preview)
        tapButton("learning.transfer.close")
        XCTAssertTrue(app.buttons["learning.add"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["learning.document"].exists)
        XCTAssertFalse(app.buttons["learning.practice"].exists)
    }

    func testCreateOcclusionFromDocumentAndReviewWithoutDrawing() {
        openPlugins("notes,recall", extra: ["-TagwerkUITestLearningImage"])
        row("plugins.learning").tap()
        XCTAssertTrue(row("learning.document").label.contains("Diagram"))
        row("learning.actions").tap()
        tapButton("Bildabdeckung")
        row("learning.addMask").tap()
        let save = app.buttons["learning.saveMasks"].firstMatch
        XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(save.isEnabled)
        typeIn("learning.maskQuestion", text: "Color?")
        typeIn("learning.maskAnswer", text: "Blue")
        eventually("Missing mask alternatives") { save.isEnabled }
        save.tap()
        waitUntilGone(save)
        row("learning.practice").tap()
        let side = app.staticTexts["recall.side"].firstMatch
        eventually("Missing image question") { side.exists && side.value as? String == "Color?" }
        row("recall.flip").tap()
        eventually("Missing image answer") { side.exists && side.value as? String == "Blue" }
        row("recall.rate.easy").tap()
        tapButton("Fertig")
        waitUntilGone(side)
        let practice = row("learning.practice")
        XCTAssertFalse(practice.isEnabled)
        XCTAssertTrue(practice.label.contains("0 fällig"))
    }

    func testInsertWebLinkWithDelimiterInLabelAndURLWithoutCreatingACard() {
        openPlugins("notes,recall")
        row("plugins.learning").tap()
        row("learning.add").tap()
        tapButton("Dokument erstellen")
        row("learning.line.actions.0").tap()
        tapButton("Link einfügen")
        typeIn("learning.link.label", text: "A == B")
        typeIn("learning.link.address", text: "https://example.org/a?x==y")
        tapButton("learning.link.insert")
        let first = app.descendants(matching: .any)["learning.line.0"].firstMatch
        eventually("Missing link in outline") {
            (first.value as? String)?.contains("[A == B](https://example.org/a?x==y)") == true
        }
        let count = app.staticTexts["learning.count"].firstMatch
        XCTAssertTrue(count.label.contains("0"))
        tapButton("learning.save")
        waitUntilGone(first)
        XCTAssertFalse(app.buttons["learning.practice"].exists)
    }

    func testPracticeFolderAndReopenItsDocumentInOrderAfterRating() {
        openPlugins("notes,recall")
        row("plugins.learning").tap()
        row("learning.add").tap()
        tapButton("Ordner erstellen")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout))
        let name = alert.textFields.firstMatch
        name.tap()
        name.typeText("Winter")
        alert.buttons["Erstellen"].tap()
        waitUntilGone(alert)
        XCTAssertTrue(row("learning.folder").label.contains("Winter"))
        row("learning.actions").tap()
        tapButton("Dokument erstellen")
        let line = app.descendants(matching: .any)["learning.line.0"].firstMatch
        XCTAssertTrue(line.fastWaitForExistence(timeout: Self.timeout))
        replaceText(of: line, with: "Orbit == Bahn")
        tapButton("learning.save")
        waitUntilGone(line)
        let practice = row("learning.practice")
        XCTAssertTrue(practice.label.contains("Winter"))
        practice.tap()
        row("recall.flip").tap()
        row("recall.rate.easy").tap()
        tapButton("Fertig")
        let actions = app.buttons.matching(identifier: "learning.actions")
        eventually("Folder and document should both offer actions") { actions.count == 2 }
        actions.element(boundBy: 1).tap()
        tapButton("In Reihenfolge üben")
        let front = app.staticTexts["recall.side"].firstMatch
        XCTAssertTrue(front.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(front.value as? String, "Orbit")
    }

    func testBothOffHidesLearningAndEnablingGoalsAloneDoesNotGrantWidgetAccess() {
        openPlugins("none")
        let manage = row("plugins.manageModules")
        XCTAssertFalse(app.buttons["plugins.learning"].exists)
        manage.tap()
        let goals = app.switches["settings.module.studyGoals"].firstMatch
        let cards = app.switches["settings.module.recall"].firstMatch
        dragUntilClearOfBars(goals, towardsTopWhileAbsent: false, what: "Goals switch")
        XCTAssertEqual(goals.value as? String, "0")
        tapSettingsSwitch(goals)
        eventually("Goals remained disabled") { goals.value as? String == "1" }
        dragUntilClearOfBars(cards, towardsTopWhileAbsent: false, what: "Cards switch")
        XCTAssertEqual(cards.value as? String, "0")
        XCTAssertFalse(app.switches["recall.widget"].exists)
        tapSettingsSwitch(cards)
        let widget = app.switches["recall.widget"].firstMatch
        dragUntilClearOfBars(widget, towardsTopWhileAbsent: false, what: "Widget consent")
        XCTAssertEqual(widget.value as? String, "0")
    }

    func testBothOnShowOneLearningEntryAndOneQueueEnglishAX5() {
        openPlugins("studyGoals,recall", extra: [
            "-TagwerkUITestRecallDue", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB",
            "-TagwerkUITestTextSize", "accessibility5"
        ])
        let entry = row("plugins.learning")
        XCTAssertEqual(entry.label, "Learning")
        XCTAssertEqual(app.buttons.matching(identifier: "plugins.learning").count, 1)
        XCTAssertFalse(app.buttons["plugins.recall"].exists)
        XCTAssertFalse(app.buttons["plugins.studyGoals"].exists)
        entry.tap()
        XCTAssertTrue(app.navigationBars["Learning"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(row("recall.study").label, "Start practice")
        XCTAssertEqual(app.buttons.matching(identifier: "recall.study").count, 1)
        _ = row("study.addGoal")
        XCTAssertEqual(row("study.example").label, "Example · Statistics on June 18")
        _ = row("recall.deck")
        _ = row("recall.transfer")
        XCTAssertFalse(app.switches["recall.widget"].exists)
    }

    func testDisabledCardsWidgetLinkKeepsGoalsSeparate() {
        launchApp(extraArguments: ["-TagwerkUITestModules", "studyGoals", "-TagwerkUITestRoute", "recall/study"])
        XCTAssertTrue(app.navigationBars["Module verwalten"].fastWaitForExistence(timeout: Self.timeout))
        let cards = app.switches["settings.module.recall"].firstMatch
        dragUntilClearOfBars(cards, towardsTopWhileAbsent: false, what: "Disabled cards")
        XCTAssertEqual(cards.value as? String, "0")
        XCTAssertFalse(app.staticTexts["recall.side"].exists)
        XCTAssertFalse(app.switches["recall.widget"].exists)
    }

    func testGoalsOnlyExampleExplainsBookingAndRecallWithoutCreatingAUnit() {
        openPlugins("studyGoals")
        row("plugins.learning").tap()
        let example = row("study.example")
        XCTAssertEqual(example.label, "Beispiel · Statistik am 18. Juni")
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

    func testMarkedFolderOpensTheSameNotesAndCanBeRemovedFromLearning() {
        openPlugins("studyGoals,notes")
        row("plugins.learning").tap()
        XCTAssertFalse(app.buttons["learning.folder"].exists)
        row("learning.folders").tap()
        let choice = app.switches["Studium"].firstMatch
        dragUntilClearOfBars(choice, towardsTopWhileAbsent: false, what: "Shared study folder")
        XCTAssertEqual(choice.value as? String, "0")
        tapSettingsSwitch(choice)
        eventually("Folder remained unmarked") { choice.value as? String == "1" }
        app.navigationBars["Lernordner"].buttons.firstMatch.tap()
        let folder = row("learning.folder")
        XCTAssertEqual(folder.label, "Studium")
        XCTAssertEqual(app.buttons.matching(identifier: "learning.folder").count, 1)
        folder.tap()
        XCTAssertTrue(app.navigationBars["Studium"].fastWaitForExistence(timeout: Self.timeout))
        let original = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Literaturliste")).firstMatch
        XCTAssertTrue(original.fastWaitForExistence(timeout: Self.timeout))
        app.navigationBars["Studium"].buttons.firstMatch.tap()
        row("learning.folders").tap()
        dragUntilClearOfBars(choice, towardsTopWhileAbsent: false, what: "Selected study folder")
        XCTAssertEqual(choice.value as? String, "1")
        tapSettingsSwitch(choice)
        eventually("Folder remained marked") { choice.value as? String == "0" }
        app.navigationBars["Lernordner"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Lernen"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(folder.exists)
    }

    func testCardsOnlyDistinguishesTheFirstDeckAndItsFirstCard() {
        openPlugins("recall")
        row("plugins.learning").tap()
        let addDeck = row("recall.newDeck")
        XCTAssertEqual(addDeck.label, "Lege deinen ersten Stapel an")
        XCTAssertEqual(app.buttons.matching(identifier: "recall.newDeck").count, 1)
        XCTAssertFalse(app.buttons["study.addGoal"].exists)
        XCTAssertFalse(app.buttons["learning.folders"].exists)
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
        row("plugins.learning").tap()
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
        XCTAssertEqual(app.staticTexts["learning.streak"].firstMatch.label, "Lernserie in Tagen: 1")
        XCTAssertEqual(row("recall.deck").label, "Planets")
    }
}
