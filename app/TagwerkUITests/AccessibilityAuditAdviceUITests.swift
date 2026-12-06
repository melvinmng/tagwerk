import XCTest

/// Accessibility audit of the daily advice: the card with both sides and the list of all cards, each as a test of its own with a fresh
/// launch (default size, light), so no launch runs long enough to hit the audit timeout of the CI runners. The AX5/dark variant is in
/// `AccessibilityAuditAdviceLargeTextUITests`.
class AdviceAuditCase: UITestCase {
    override var extraLaunchArguments: [String] { AuditAllowlist.fixedClockArguments + ["-TagwerkUITestAdvice"] }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Opens the sheet from the row in "Planen" and waits until the front of the card stands still.
    func openAdviceSheet(file: StaticString = #filePath, line: UInt = #line) {
        let row = element(AccessibilityID.Advice.row)
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "The advice row is missing in Planen", file: file, line: line)
        row.tap()
        XCTAssertTrue(app.navigationBars["Rat des Tages"].waitForExistence(timeout: Self.timeout), "The advice sheet did not open",
                      file: file, line: line)
        XCTAssertTrue(element(AccessibilityID.Advice.showAnswer).waitForExistence(timeout: Self.timeout), file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
    }

    func turnCard(file: StaticString = #filePath, line: UInt = #line) {
        element(AccessibilityID.Advice.showAnswer).tap()
        XCTAssertTrue(element(AccessibilityID.Advice.sectionIdea).waitForExistence(timeout: Self.timeout), "The card did not turn",
                      file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
    }

    func openList(file: StaticString = #filePath, line: UInt = #line) {
        let link = element(AccessibilityID.Advice.allCards)
        scrollTo(link)
        link.tap()
        XCTAssertTrue(element(AccessibilityID.Advice.part(1)).waitForExistence(timeout: Self.timeout), "The list did not open",
                      file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
    }
}

final class AccessibilityAuditAdviceUITests: AdviceAuditCase {
    func testAuditAdviceCard() throws {
        openAdviceSheet()
        try AuditAllowlist.audit(app, screen: "Rat des Tages (Vorderseite)", for: .all)
        turnCard()
        try AuditAllowlist.audit(app, screen: "Rat des Tages (Rückseite)", for: .all)
    }

    func testAuditAdviceList() throws {
        openAdviceSheet()
        openList()
        try AuditAllowlist.audit(app, screen: "Rat des Tages (Alle Karten)", for: .all)
    }
}

/// AX5 and dark mode of the advice screens: clipped text and contrast (the Dynamic Type check belongs to the default-size run). Runs in
/// the nightly set only, like the AX5 variants of the other screens that change rarely.
final class AccessibilityAuditAdviceLargeTextUITests: AdviceAuditCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + AuditAllowlist.fixedClockArguments + ["-TagwerkUITestAdvice"]
    }

    func testAuditAdviceCardLargestTextAndDark() throws {
        openAdviceSheet()
        try AuditAllowlist.audit(app, screen: "AX5/dark Rat des Tages (Vorderseite)", for: [.textClipped, .contrast])
        turnCard()
        scrollPageClearOfBarEdges()
        try AuditAllowlist.audit(app, screen: "AX5/dark Rat des Tages (Rückseite)", for: [.textClipped, .contrast])
        // The lower part of the back (the practice tip and "Frage zeigen") lies below the fold in the largest size.
        for _ in 0..<6 { dragPage(towardsTop: false) }
        waitUntilScreenIsStable()
        scrollPageClearOfBarEdges()
        try AuditAllowlist.audit(app, screen: "AX5/dark Rat des Tages (Rückseite, unten)", for: [.textClipped, .contrast])
    }

    func testAuditAdviceListLargestTextAndDark() throws {
        openAdviceSheet()
        openList()
        scrollPageClearOfBarEdges()
        try AuditAllowlist.audit(app, screen: "AX5/dark Rat des Tages (Alle Karten)", for: [.textClipped, .contrast])
    }
}
