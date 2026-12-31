import XCTest

@MainActor
final class StudyFocusUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        var arguments = Self.morningClockArguments + ["-TagwerkUITestModules", "studyGoals"]
        if name.contains("English") {
            arguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestTextSize", "accessibility5"]
        }
        return arguments
    }

    private func create(_ button: String, title: String) {
        let add = app.buttons[button].firstMatch
        dragUntilClearOfBars(add, towardsTopWhileAbsent: false, what: button)
        add.tap()
        let field = app.descendants(matching: .any)["study.title"].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        typeIn("study.title", text: title)
        tapButton("study.save")
        waitUntilGone(field)
    }

    private func openStart() {
        tab("Plugins")
        scrollTo(app.buttons["plugins.studyGoals"])
        tapButton("plugins.studyGoals")
        XCTAssertTrue(app.buttons["study.addGoal"].fastWaitForExistence(timeout: Self.timeout))
        create("study.addGoal", title: "Exam")
        create("study.addUnit", title: "Sample")
        let start = app.buttons["study.startFocus"].firstMatch
        dragUntilClearOfBars(start, towardsTopWhileAbsent: false, what: "Study focus")
        XCTAssertEqual(start.label, name.contains("English") ? "Start study focus for Sample" : "Lernfokus starten für Sample")
        XCTAssertEqual(start.value as? String, "Exam")
        XCTAssertGreaterThanOrEqual(start.frame.height, Self.minimumTapTarget)
        start.tap()
        XCTAssertTrue(app.buttons["focus.profile.choose"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapButton(AccessibilityID.Focus.startSheetStart)
        XCTAssertTrue(app.buttons[AccessibilityID.Focus.stop].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    private func finish() {
        let button = app.buttons["study.finish"].firstMatch
        dragUntilClearOfBars(button, towardsTopWhileAbsent: false, what: "Study completion")
        button.tap()
        XCTAssertTrue(app.buttons["study.closeReview"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testFinishAndRateStudyFocusEnglishAX5() throws {
        openStart()
        finish()
        XCTAssertTrue(app.staticTexts["Sample"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        let rating = app.buttons["study.rate.hard"].firstMatch
        dragUntilClearOfBars(rating, towardsTopWhileAbsent: false, what: "Recall rating")
        XCTAssertEqual(rating.label, "Shaky")
        XCTAssertEqual(rating.value as? String, "Recalled with difficulty")
        XCTAssertGreaterThanOrEqual(rating.frame.height, Self.minimumTapTarget)
        try AuditAllowlist.audit(app, screen: "Study focus rating AX5", for: [.textClipped, .sufficientElementDescription])
        rating.tap()
        let next = app.staticTexts["study.nextReview"].firstMatch
        XCTAssertTrue(next.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(next.label.hasPrefix("Next recall on "))
        XCTAssertFalse(rating.exists)
        let due = next.label
        tapButton("study.closeReview")
        waitUntilGone(next)
        let saved = app.staticTexts[due].firstMatch
        dragUntilClearOfBars(saved, towardsTopWhileAbsent: false, what: "Saved review date")
    }

    func testClosingTheReviewLeavesTheUnitUnrated() {
        openStart()
        finish()
        for (key, label) in [("easy", "Sitzt"), ("hard", "Wackelt"), ("again", "Neu")] {
            let button = app.buttons["study.rate.\(key)"].firstMatch
            dragUntilClearOfBars(button, towardsTopWhileAbsent: false, what: label)
            XCTAssertEqual(button.label, label)
        }
        tapButton("study.closeReview")
        waitUntilGone(app.buttons["study.closeReview"].firstMatch)
        XCTAssertTrue(app.staticTexts["Noch nicht bewertet"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["study.startFocus"].firstMatch.exists)
    }

    func testStoppingEarlySkipsTheReview() {
        openStart()
        tapButton(AccessibilityID.Focus.stop)
        waitUntilGone(app.buttons[AccessibilityID.Focus.stop].firstMatch)
        XCTAssertFalse(app.buttons["study.closeReview"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Noch nicht bewertet"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }
}
