import XCTest

final class WakeUITests: UITestCase {
    private func openEditor() {
        tab("Plugins")
        let alarm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Wecker")).firstMatch
        XCTAssertTrue(alarm.waitForExistence(timeout: Self.timeout))
        alarm.tap()
        tapButton("Neuer Wecker")
        XCTAssertTrue(app.staticTexts["Keine Challenge"].waitForExistence(timeout: Self.timeout))
    }

    private func tapFormButton(_ title: String) {
        let button = app.buttons[title].firstMatch
        scrollTo(button)
        waitUntilScreenIsStable()
        // The form can expose just the top edge of the row. Drag below the time wheel.
        if button.frame.maxY > app.frame.maxY - 44 {
            let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
            origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: -240)),
                         withVelocity: .slow, thenHoldForDuration: 0.3)
            waitUntilScreenIsStable()
        }
        XCTAssertTrue(button.isHittable)
        XCTAssertLessThanOrEqual(button.frame.maxY, app.frame.maxY)
        button.tap()
    }

    func testOpenAlarmAndConfigureChallengeWithoutScheduling() {
        openEditor()
        let weekdays = (1...7).map { app.switches["weekday.\($0)"].firstMatch }
        let monday = weekdays[1]
        let daily = app.switches["wake.daily"].firstMatch
        XCTAssertTrue(monday.waitForExistence(timeout: Self.timeout))
        monday.tap()
        eventually("Monday was not selected") { monday.value as? String == "1" }
        daily.tap()
        eventually("Daily did not select all seven days") {
            weekdays.allSatisfy { $0.value as? String == "1" }
        }
        daily.tap()
        eventually("Daily did not reset the schedule") {
            weekdays.allSatisfy { $0.value as? String == "0" }
        }
        tapFormButton("Challenge hinzufügen")
        tapButton("Rechnen")
        tapFormButton("wake.step.math")
        XCTAssertTrue(app.navigationBars["Rechnen"].waitForExistence(timeout: Self.timeout))
        app.navigationBars["Rechnen"].buttons.firstMatch.tap()
        tapFormButton("Bearbeiten")
        tapButton("Keine Challenge")
        XCTAssertTrue(app.staticTexts["Keine Challenge"].waitForExistence(timeout: Self.timeout))
        let check = app.switches["Wach-Prüfung"].firstMatch
        scrollTo(check)
        XCTAssertTrue(check.isHittable)
        tapButton("Abbrechen")
        XCTAssertTrue(app.buttons["Neuer Wecker"].waitForExistence(timeout: Self.timeout))
    }

    func testOfflineTypingThenMath() {
        openEditor()
        for title in ["Abtippen", "Rechnen"] {
            tapFormButton("Challenge hinzufügen")
            tapButton(title)
        }
        let preview = app.buttons["Ablauf testen"]
        tapFormButton("Ablauf testen")
        let prompt = app.staticTexts["Heute starte ich wach"]
        XCTAssertTrue(prompt.waitForExistence(timeout: Self.timeout))
        typeIn("Antwort", text: "Heute starte ich wach")
        tapButton("Prüfen")
        let sum = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+ [+] [0-9]+")).firstMatch
        guard sum.waitForExistence(timeout: Self.timeout) else { return XCTFail("Math did not follow typing") }
        let operands = sum.label.components(separatedBy: " + ").compactMap { Int($0) }
        XCTAssertEqual(operands.count, 2)
        typeIn("Antwort", text: String(operands.reduce(0, +)))
        tapButton("Prüfen")
        XCTAssertTrue(preview.waitForExistence(timeout: Self.timeout))
    }

    func testStandaloneCheckDoesNotRequireFirstStep() {
        openEditor()
        let check = app.switches["Wach-Prüfung"].firstMatch
        scrollTo(check)
        // The switch can be hittable at the very bottom while the newly inserted row
        // is outside the form's visible area and has no accessibility element yet.
        if check.frame.maxY > app.frame.maxY - 180 {
            // Start below the wheel. A drag on the wheel changes the alarm time.
            let origin = app.staticTexts["Keine Challenge"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: -265)),
                         withVelocity: .slow, thenHoldForDuration: 0.3)
            waitUntilScreenIsStable()
        }
        check.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        eventually("Wake check did not switch on") { check.value as? String == "1" }
        let delay = app.descendants(matching: .any)["wake.check.delay"].firstMatch
        XCTAssertTrue(delay.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(delay.value as? String, "5 min")
        replaceStepperValue(delay, text: "17")
        eventually("The typed delay was not applied") { delay.value as? String == "17 min" }
        XCTAssertTrue(app.buttons["Sichern"].isEnabled)
        tapButton("Abbrechen")
    }
}
