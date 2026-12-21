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

    func testOpenAlarmAndConfigureChallengeWithoutScheduling() {
        openEditor()
        let monday = app.descendants(matching: .any)["weekday.2"].firstMatch
        let daily = app.descendants(matching: .any)["wake.daily"].firstMatch
        XCTAssertTrue(monday.waitForExistence(timeout: Self.timeout))
        monday.tap()
        eventually("Monday was not selected") { monday.isSelected }
        daily.tap()
        eventually("Daily did not select Sunday") { self.app.descendants(matching: .any)["weekday.1"].firstMatch.isSelected }
        daily.tap()
        eventually("Daily did not reset the schedule") { !monday.isSelected && !daily.isSelected }
        let add = app.buttons["Challenge hinzufügen"]
        scrollTo(add)
        add.tap()
        tapButton("Rechnen")
        let check = app.switches["Wach-Prüfung"].firstMatch
        scrollTo(check)
        XCTAssertTrue(check.isHittable)
        tapButton("Abbrechen")
        XCTAssertTrue(app.buttons["Neuer Wecker"].waitForExistence(timeout: Self.timeout))
    }

    func testOfflineTypingThenMath() {
        openEditor()
        for title in ["Abtippen", "Rechnen"] {
            let add = app.buttons["Challenge hinzufügen"]
            scrollTo(add)
            add.tap()
            tapButton(title)
        }
        let preview = app.buttons["Ablauf testen"]
        scrollTo(preview)
        preview.tap()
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
