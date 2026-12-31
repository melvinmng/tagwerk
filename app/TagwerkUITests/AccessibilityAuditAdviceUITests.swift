import XCTest

/// Accessibility audit of the daily advice: the card with both sides and the list of all cards, each as a test of its own with a fresh
/// launch (default size, light), so no launch runs long enough to hit the audit timeout of the CI runners. The AX5/dark variant is in
/// `AccessibilityAuditAdviceLargeTextUITests`.
class AdviceAuditCase: UITestCase {
    override var extraLaunchArguments: [String] { AuditAllowlist.fixedClockArguments + Self.adviceArguments }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Opens the sheet from the row in "Planen" and waits until the front of the card stands still.
    func openAdviceSheet(file: StaticString = #filePath, line: UInt = #line) {
        _ = onScreenElement(AccessibilityID.Advice.row, revealingByScrollingUp: true, file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
        onScreenElement(AccessibilityID.Advice.row, file: file, line: line).tap()
        XCTAssertTrue(app.navigationBars["Rat des Tages"].fastWaitForExistence(timeout: Self.timeout), "The advice sheet did not open",
                      file: file, line: line)
        XCTAssertTrue(element(AccessibilityID.Advice.showAnswer).fastWaitForExistence(timeout: Self.timeout), file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
    }

    /// Keeps a screenshot of the screen in the result bundle (also of a passing test), so the screens of the advice can be looked at.
    func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func turnCard(file: StaticString = #filePath, line: UInt = #line) {
        let show = element(AccessibilityID.Advice.showAnswer)
        scrollTo(show, file: file, line: line)
        show.tap()
        XCTAssertTrue(element(AccessibilityID.Advice.sectionIdea).fastWaitForExistence(timeout: Self.timeout), "The card did not turn",
                      file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
    }

    func openList(file: StaticString = #filePath, line: UInt = #line) {
        let link = element(AccessibilityID.Advice.allCards)
        scrollTo(link)
        link.tap()
        XCTAssertTrue(element(AccessibilityID.Advice.part(1)).fastWaitForExistence(timeout: Self.timeout), "The list did not open",
                      file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
    }
}

final class AccessibilityAuditAdviceUITests: AdviceAuditCase {
    func testAuditAdviceCard() throws {
        openAdviceSheet()
        attachScreenshot("front")
        try AuditAllowlist.audit(app, screen: "Rat des Tages (Vorderseite)", for: .all)
        turnCard()
        attachScreenshot("back")
        try AuditAllowlist.audit(app, screen: "Rat des Tages (Rückseite)", for: .all)
    }

    func testAuditAdviceList() throws {
        openAdviceSheet()
        openList()
        attachScreenshot("list")
        try AuditAllowlist.audit(app, screen: "Rat des Tages (Alle Karten)", for: .all)
    }
}

/// AX5 and dark mode of the advice screens: clipped text and contrast (the Dynamic Type check belongs to the default-size run). Runs in
/// the nightly set only, like the AX5 variants of the other screens that change rarely.
final class AccessibilityAuditAdviceLargeTextUITests: AdviceAuditCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + AuditAllowlist.fixedClockArguments + Self.adviceArguments
    }

    func testAuditAdviceCardLargestTextAndDark() throws {
        openAdviceSheet()
        attachScreenshot("ax5-front")
        try AuditAllowlist.audit(app, screen: "AX5/dark Rat des Tages (Vorderseite)", for: [.textClipped, .contrast])
        turnCard()
        scrollPageClearOfBarEdges()
        attachScreenshot("ax5-back")
        try AuditAllowlist.audit(app, screen: "AX5/dark Rat des Tages (Rückseite)", for: [.textClipped, .contrast])
        // The tab bar in the accessibility tree belongs to the page behind
        // this sheet. Scroll until the whole button clears the sheet's own edges.
        let question = app.buttons[AccessibilityID.Advice.hideAnswer].firstMatch
        guard question.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing return to question") }
        let bottom = app.frame.maxY - 12
        for _ in 0..<18 {
            if question.frame.maxY <= bottom { break }
            dragPage(towardsTop: false)
        }
        waitUntilScreenIsStable()
        XCTAssertGreaterThanOrEqual(question.frame.minY, app.navigationBars["Rat des Tages"].frame.maxY)
        XCTAssertLessThanOrEqual(question.frame.maxY, bottom)
        XCTAssertTrue(question.isHittable)
        XCTAssertGreaterThanOrEqual(question.frame.height, Self.minimumTapTarget)
        attachScreenshot("ax5-back-bottom")
        try AuditAllowlist.audit(app, screen: "AX5/dark Rat des Tages (Rückseite, unten)", for: [.textClipped, .contrast])
        question.tap()
        XCTAssertTrue(element(AccessibilityID.Advice.showAnswer).fastWaitForExistence(timeout: Self.timeout))
    }

    func testAuditAdviceListLargestTextAndDark() throws {
        openAdviceSheet()
        openList()
        let search = adaptiveListSearchField
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout) && search.isHittable)
        try Self.exportLayout(app, screen: "AX5/dark Rat des Tages (Suche)")
        scrollPageClearOfBarEdges()
        attachScreenshot("ax5-list")
        try AuditAllowlist.audit(app, screen: "AX5/dark Rat des Tages (Alle Karten)", for: [.textClipped, .contrast])
    }
}
