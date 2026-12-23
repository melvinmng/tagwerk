import XCTest

final class WakeHandoffUITests: UITestCase {
    override var launchesInSetUp: Bool { false }

    func testFiveSecondPauseResumesWithoutLosingAnOpenDraft() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.wakeConfirmation"])
        let field = app.textFields["Titel"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout))
        replaceText(of: field, with: "Test")
        tapButton("Ablauf testen")
        let confirmation = app.buttons["Ich bin wach"].firstMatch
        let control = app.buttons["wake.sound.pause"].firstMatch
        let status = app.staticTexts["wake.sound.status"].firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: Self.timeout))
        let clock = app.staticTexts["wake.confirm.time"].firstMatch
        XCTAssertTrue(clock.exists)
        XCTAssertLessThanOrEqual(clock.frame.maxY, confirmation.frame.minY)
        XCTAssertLessThanOrEqual(confirmation.frame.maxY, control.frame.minY)
        XCTAssertTrue(control.isHittable)
        XCTAssertEqual(control.label, "5 s Ruhe")
        XCTAssertGreaterThanOrEqual(control.frame.height, 44)
        try Self.exportLayout(app, screen: "Wecker › Bestätigung")
        control.tap()
        eventually("Pause did not start") { control.label == "Ton an" && status.label.contains("Ton in") }
        XCTAssertTrue(confirmation.isHittable)
        try Self.exportLayout(app, screen: "Wecker › Fünf Sekunden Ruhe")
        eventually(timeout: 12, "Sound control did not resume") { control.label == "5 s Ruhe" }
        control.tap()
        eventually("Missing manual resume") { control.label == "Ton an" }
        control.tap()
        eventually("Manual resume did not work") { control.label == "5 s Ruhe" }
        confirmation.tap()
        eventually("The alarm did not return to the unsaved draft") {
            field.isHittable && field.value as? String == "Test"
        }
    }

    func testLargeTextKeepsQuietAndEmergencyControlsAvailable() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.wakeConfirmation",
                                   "-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"])
        tapButton("Ablauf testen")
        let pause = app.buttons["wake.sound.pause"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(pause.isHittable)
        let exit = app.buttons["Notausstieg"].firstMatch
        XCTAssertTrue(exit.isHittable)
        let status = app.staticTexts["wake.sound.status"].firstMatch
        XCTAssertTrue(status.exists)
        XCTAssertFalse(pause.frame.intersects(status.frame))
        try AuditAllowlist.audit(app, screen: "Wecker › Ruhe und Notausstieg", for: [.textClipped, .contrast])
        exit.tap()
        tapButton("Beenden")
        XCTAssertTrue(app.buttons["Ablauf testen"].waitForExistence(timeout: Self.timeout))
    }
}
