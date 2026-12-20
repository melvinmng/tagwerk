import XCTest

final class WakeUITests: UITestCase {
    func testOpenAlarmAndConfigureChallengeWithoutScheduling() {
        tab("Plugins")
        let alarm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Wecker")).firstMatch
        XCTAssertTrue(alarm.waitForExistence(timeout: Self.timeout))
        alarm.tap()
        tapButton("Neuer Wecker")
        XCTAssertTrue(app.staticTexts["Keine Challenge"].waitForExistence(timeout: Self.timeout))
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
}
