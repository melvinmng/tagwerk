import XCTest

/// Audit each editor with an isolated unsaved step. No sensor, recording or alarm needs to start.
class ChallengeLayoutTestCase: UITestCase {
    override var launchesInSetUp: Bool { false }

    func inspect(_ kind: String, requiresSetup: Bool = false, largeText: Bool = false) throws {
        let appearance = largeText ? ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] : []
        launchApp(extraArguments: ["-TagwerkUITestScreen", "challenge.\(kind)"] + appearance)
        let summary = app.descendants(matching: .any)["wake.challenge.summary"].firstMatch
        guard summary.waitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing challenge summary for \(kind)")
            return
        }
        let difficulty = app.segmentedControls.firstMatch
        XCTAssertTrue(difficulty.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(difficulty.buttons.count, 5)
        try AuditAllowlist.audit(app, screen: "Wecker › \(kind)", for: [.textClipped])
        let preview = app.buttons["Challenge testen"].firstMatch
        for _ in 0..<8 {
            if preview.exists && preview.frame.midY < app.frame.maxY { break }
            app.swipeUp()
            waitUntilScreenIsStable()
        }
        XCTAssertTrue(preview.exists)
        XCTAssertEqual(preview.isEnabled, !requiresSetup)
    }
}

final class PuzzleLayoutUITests: ChallengeLayoutTestCase {
    func testColors() throws { try inspect("colors") }
    func testTyping() throws { try inspect("typing", largeText: true) }
    func testMath() throws { try inspect("math") }
    func testSymbol() throws { try inspect("symbol") }
    func testMemory() throws { try inspect("memory") }
}

final class PhysicalChallengeLayoutUITests: ChallengeLayoutTestCase {
    func testSteps() throws { try inspect("steps", largeText: true) }
    func testSquats() throws { try inspect("squat") }
    func testShake() throws { try inspect("shake") }
    func testBarcode() throws { try inspect("code", requiresSetup: true) }
    func testReferencePhoto() throws { try inspect("photo", requiresSetup: true) }
    func testObject() throws { try inspect("hunt", requiresSetup: true) }
    func testBeat() throws { try inspect("beat", largeText: true) }
}
