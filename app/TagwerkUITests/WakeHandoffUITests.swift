import XCTest

final class WakeHandoffUITests: UITestCase {
    override var launchesInSetUp: Bool { false }

    func testFiveSecondPauseResumesWithoutLosingAnOpenDraft() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.wakeConfirmation"])
        let field = app.textFields["Titel"].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        replaceText(of: field, with: "Test")
        tapButton("Ablauf testen")
        let confirmation = app.buttons["Ich bin wach"].firstMatch
        let control = app.buttons["wake.sound.pause"].firstMatch
        let status = app.staticTexts["wake.sound.status"].firstMatch
        XCTAssertTrue(confirmation.fastWaitForExistence(timeout: Self.timeout))
        let clock = app.staticTexts["wake.confirm.time"].firstMatch
        XCTAssertTrue(clock.exists)
        XCTAssertLessThanOrEqual(clock.frame.maxY, confirmation.frame.minY)
        XCTAssertLessThanOrEqual(confirmation.frame.maxY, control.frame.minY)
        XCTAssertTrue(control.isHittable)
        eventually(timeout: 12, "The handoff pause did not end") {
            control.label == "5 s Ruhe" && status.label.contains("Tonstufe")
        }
        XCTAssertGreaterThanOrEqual(control.frame.height, Self.minimumTapTarget)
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

    func testVolumeDropPausesAnActiveChallengeAndPreservesTheAnswer() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.wakeConfirmation"])
        tapButton("Abtippen")
        let answer = app.textFields["Antwort"].firstMatch
        let control = app.buttons["wake.sound.pause"].firstMatch
        let status = app.staticTexts["wake.sound.status"].firstMatch
        XCTAssertTrue(answer.fastWaitForExistence(timeout: Self.timeout))
        eventually(timeout: 12, "Waiting for playback after the system handoff") {
            control.label == "5 s Ruhe" && status.label.contains("Tonstufe")
        }
        // First keystroke triggers a drop from the simulated audio route. Do not tap the pause button.
        answer.tap()
        answer.typeText("G")
        eventually("Lowering volume did not start a visible countdown") {
            control.label == "Ton an" && status.label.contains("Ton in")
        }
        XCTAssertEqual(answer.value as? String, "G")
        XCTAssertTrue(control.isHittable)
        try Self.exportLayout(app, screen: "Wecker › Leiser beim Abtippen")
        eventually(timeout: 10, "Playback did not resume on its own during the task") {
            control.label == "5 s Ruhe" && status.label.contains("Tonstufe")
        }
        XCTAssertEqual(answer.value as? String, "G")
        answer.typeText("uten Morgen")
        tapButton("Prüfen")
        waitUntilGone(control)
        XCTAssertTrue(app.buttons["Ablauf testen"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testMutedOutputKeepsTheAlarmUntilConfirmationAndCancelsRecovery() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.wakeConfirmation"])
        tapButton("Ohne Medienlautstärke testen")
        let warnings = app.descendants(matching: .any).matching(identifier: "wake.volume.warning")
        let warning = warnings.firstMatch
        XCTAssertTrue(warning.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(warnings.count, 1)
        XCTAssertEqual(warning.label, "Medienlautstärke auf null. Bitte lauter stellen.")
        let pause = app.buttons["wake.sound.pause"].firstMatch
        eventually(timeout: 12, "The handoff pause did not end at zero volume") { pause.label == "5 s Ruhe" }
        let confirmation = app.buttons["Ich bin wach"].firstMatch
        XCTAssertTrue(warning.exists && confirmation.isHittable && pause.isHittable)
        XCTAssertEqual(app.staticTexts["wake.sound.status"].firstMatch.label, "Ton stumm")
        XCTAssertLessThanOrEqual(confirmation.frame.maxY, warning.frame.minY)
        XCTAssertLessThanOrEqual(warning.frame.maxY, pause.frame.minY)
        try AuditAllowlist.audit(app, screen: "Wecker › Medienlautstärke null", for: [.textClipped, .contrast])
        confirmation.tap()
        waitUntilGone(confirmation)
        XCTAssertTrue(app.staticTexts["Ersatzalarm aufgehoben"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testLargeTextKeepsQuietAndEmergencyControlsAvailable() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.wakeConfirmation",
                                   "-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"])
        tapButton("Ablauf testen")
        let pause = app.buttons["wake.sound.pause"].firstMatch
        XCTAssertTrue(pause.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(pause.isHittable)
        let exit = app.buttons["Notausstieg"].firstMatch
        XCTAssertTrue(exit.isHittable)
        let status = app.staticTexts["wake.sound.status"].firstMatch
        XCTAssertTrue(status.exists)
        eventually(timeout: 12, "The handoff pause did not end at large type") { pause.label == "5 s Ruhe" }
        XCTAssertFalse(pause.frame.intersects(status.frame))
        try AuditAllowlist.audit(app, screen: "Wecker › Ruhe und Notausstieg", for: [.textClipped, .contrast])
        exit.tap()
        tapButton("Beenden")
        waitUntilGone(exit)
        XCTAssertTrue(app.buttons["Ablauf testen"].fastWaitForExistence(timeout: Self.timeout))
    }
}
