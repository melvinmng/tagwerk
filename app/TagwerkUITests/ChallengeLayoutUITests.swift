import XCTest

/// Audit each editor and preview using an unsaved step. No sensor, recording or alarm needs to start.
class ChallengeLayoutTestCase: UITestCase {
    override var launchesInSetUp: Bool { false }

    func inspect(_ kind: String, requiresSetup: Bool = false, largeText: Bool = false, prepared: Bool = false) throws {
        let appearance = largeText ? ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] : []
        let setup = prepared ? ["-TagwerkUITestChallengeReady"] : []
        launchApp(extraArguments: ["-TagwerkUITestScreen", "challenge.\(kind)"] + appearance + setup)
        let summary = app.descendants(matching: .any)["wake.challenge.summary"].firstMatch
        guard summary.fastWaitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing challenge summary for \(kind)")
            return
        }
        // The day/week/month picker can remain in the accessibility tree behind the sheet.
        let difficulty = app.segmentedControls["wake.challenge.difficulty"].firstMatch
        if largeText {
            let levels = (1...5).map { app.buttons["wake.challenge.level.\($0)"].firstMatch }
            scrollTo(levels[0])
            for i in levels.indices {
                XCTAssertTrue(levels[i].isHittable)
                XCTAssertGreaterThanOrEqual(levels[i].frame.width, Self.minimumTapTarget)
                XCTAssertGreaterThanOrEqual(levels[i].frame.height, Self.minimumTapTarget)
                if i > 0 { XCTAssertLessThanOrEqual(levels[i - 1].frame.maxX, levels[i].frame.minX) }
            }
            XCTAssertTrue(levels[1].isSelected)
            if kind == "symbol" {
                let question = app.descendants(matching: .any)["wake.challenge.example"].firstMatch
                levels[4].tap()
                eventually("Level 5 did not update the example") { levels[4].isSelected && question.label.contains("58") }
                levels[1].tap()
                eventually("Level 2 did not restore the example") { levels[1].isSelected && question.label.contains("19") }
            }
        } else {
            XCTAssertTrue(difficulty.fastWaitForExistence(timeout: Self.timeout))
            XCTAssertTrue(difficulty.isHittable)
            XCTAssertEqual(difficulty.buttons.count, 5)
        }
        try AuditAllowlist.audit(app, screen: "Wecker › \(kind)", for: [.textClipped])
        if kind == "math" {
            let example = app.descendants(matching: .any)["wake.challenge.example"].firstMatch
            XCTAssertTrue(example.fastWaitForExistence(timeout: Self.timeout))
            difficulty.buttons["4"].firstMatch.tap()
            eventually("The editor should show multiplication on level 4") { example.label.contains("45 × 7") }
            try Self.exportLayout(app, screen: "Wecker › Rechnen · Stufe 4")
            difficulty.buttons["2"].firstMatch.tap()
            eventually("The editor should return to addition on level 2") { example.label.contains("19 + 14") }
        }
        let preview = app.buttons["Challenge testen"].firstMatch
        for _ in 0..<8 {
            if preview.exists && preview.frame.midY < app.frame.maxY { break }
            app.swipeUp()
            waitUntilScreenIsStable()
        }
        XCTAssertTrue(preview.exists)
        XCTAssertEqual(preview.isEnabled, !requiresSetup)
        guard !requiresSetup else { return }
        scrollTo(preview)
        preview.tap()
        guard app.navigationBars["Vorschau"].fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("Missing preview for \(kind)")
        }
        XCTAssertTrue(app.buttons["Notausstieg"].firstMatch.isHittable)
        if kind == "symbol" {
            let labels = ["+", "−", "×", "÷"]
            let signs = labels.map { app.buttons["wake.sign." + $0].firstMatch }
            for (sign, label) in zip(signs, labels) {
                XCTAssertTrue(sign.exists)
                XCTAssertEqual(sign.label, label)
                XCTAssertGreaterThanOrEqual(sign.frame.width, Self.minimumTapTarget)
                XCTAssertGreaterThanOrEqual(sign.frame.height, Self.minimumTapTarget)
            }
            XCTAssertLessThanOrEqual(signs[0].frame.maxX, signs[1].frame.minX)
            XCTAssertLessThanOrEqual(signs[0].frame.maxY, signs[2].frame.minY)
        }
        let sensor = ["steps", "shake", "squat", "beat"].contains(kind)
        if sensor {
            let warning = kind == "beat" ? "Spracherkennung nicht verfügbar." : "Sensor nicht verfügbar."
            let notice = app.staticTexts[warning].firstMatch
            if prepared {
                let progress = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "0 von ")).firstMatch
                XCTAssertTrue(progress.fastWaitForExistence(timeout: Self.timeout))
                XCTAssertFalse(notice.exists)
            } else {
                XCTAssertTrue(notice.fastWaitForExistence(timeout: Self.timeout))
                XCTAssertFalse(app.staticTexts["Jetzt!"].exists)
                XCTAssertFalse(app.staticTexts["Gehe mit deinem iPhone weiter."].exists)
            }
        } else if prepared {
            XCTAssertTrue(app.buttons["Kamera öffnen"].firstMatch.exists)
        }
        if kind == "colors" || kind == "memory" || sensor {
            let alternative = app.buttons["Ersatzaufgabe"].firstMatch
            let pause = app.buttons["wake.sound.pause"].firstMatch
            XCTAssertTrue(alternative.isHittable && pause.isHittable)
            XCTAssertGreaterThanOrEqual(alternative.frame.height, Self.minimumTapTarget)
            XCTAssertLessThanOrEqual(alternative.frame.maxY + 10, pause.frame.minY)
            let level = app.staticTexts["wake.sound.status"].firstMatch
            XCTAssertEqual(level.label, "Test ohne Ton")
            XCTAssertLessThanOrEqual(alternative.frame.maxY + 10, level.frame.minY)
            if kind == "colors" {
                XCTAssertTrue(app.staticTexts["Noch 3 goldene Felder antippen"].firstMatch.exists)
            }
        }
        let state = sensor && !prepared ? " › nicht verfügbar" : ""
        try AuditAllowlist.audit(app, screen: "Wecker › Vorschau › \(kind)\(state)", for: [.textClipped, .contrast])
    }
}

final class PuzzleLayoutUITests: ChallengeLayoutTestCase {
    func testColors() throws { try inspect("colors") }
    func testTyping() throws { try inspect("typing", largeText: true) }
    func testMath() throws { try inspect("math") }
    func testSymbol() throws { try inspect("symbol", largeText: true) }
    func testMemory() throws { try inspect("memory") }

    func testEnglishTypingShowsTheSelectedPhraseInThePreview() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "challenge.typing", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"])
        let difficulty = app.segmentedControls["wake.challenge.difficulty"].firstMatch
        guard difficulty.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing difficulty picker") }
        difficulty.buttons["5"].firstMatch.tap()
        let phrase = "I am starting this new day with a clear mind"
        let summary = app.descendants(matching: .any)["wake.challenge.summary"].firstMatch
        eventually("Missing English typing prompt") { summary.exists && summary.label == phrase }
        try AuditAllowlist.audit(app, screen: "Alarms › Typing · Level 5", for: [.textClipped])
        let preview = app.buttons["Try challenge"].firstMatch
        scrollTo(preview)
        preview.tap()
        XCTAssertTrue(app.navigationBars["Preview"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts[phrase].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(app.staticTexts["wake.sound.status"].firstMatch.label, "Silent preview")
        try AuditAllowlist.audit(app, screen: "Alarms › Preview › Typing · Level 5", for: [.textClipped, .contrast])
    }
}

final class PhysicalChallengeLayoutUITests: ChallengeLayoutTestCase {
    func testSteps() throws { try inspect("steps", largeText: true) }
    func testStepsReady() throws { try inspect("steps", largeText: true, prepared: true) }
    func testSquats() throws { try inspect("squat", prepared: true) }
    func testShake() throws { try inspect("shake", prepared: true) }
    func testBarcode() throws { try inspect("code", requiresSetup: true) }
    func testReferencePhoto() throws { try inspect("photo", requiresSetup: true) }
    func testObject() throws { try inspect("hunt", requiresSetup: true) }
    func testBarcodePreview() throws { try inspect("code", largeText: true, prepared: true) }
    func testPhotoPreview() throws { try inspect("photo", prepared: true) }
    func testObjectPreview() throws { try inspect("hunt", prepared: true) }
    func testBeat() throws { try inspect("beat", largeText: true) }
    func testBeatReady() throws { try inspect("beat", largeText: true, prepared: true) }
}
