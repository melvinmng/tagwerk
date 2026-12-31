import XCTest

/// Audit in the largest text size (AX5) and in dark mode, with fresh launches for the scanner and project pages.
/// Checked: clipped text and contrast. The Dynamic Type check is left to the default-size audit: it switches the system text
/// size itself, so with the size forced inside the app it would report every text as unsupported.
final class AccessibilityAuditLargeTextUITests: UITestCase {
    // Forced inside the app (UI test mode): the simulator-wide settings of XCUIDevice and the launch argument
    // `-UIPreferredContentSizeCategoryName` had no effect on the SwiftUI app in the simulator of this Xcode version.
    override var extraLaunchArguments: [String] { ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark", "-TagwerkDemoFoodLookup"] + AuditAllowlist.fixedClockArguments }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: "AX5/dark " + screen, for: [.textClipped, .contrast])
    }

    func testAuditLargestTextAndDark() throws {
        waitFor("Sprechstunde")
        // Same reason as in the default-size run: without the trip to tomorrow and back, the audited part of the grid depends on how fast the
        // demo data arrived (with the seeding delayed by 6 s the now line lay at y 2020 pt instead of 367 pt).
        alignDayGridToNow()
        try audit("Planen")

        tab("Aufgaben")
        waitFor("Neue Aufgabe")
        try audit("Aufgaben")

        tab("Erfassen")
        // At AX5 the quick entry controls precede the daily totals.
        let budget = app.descendants(matching: .any).matching(identifier: AccessibilityID.Capture.budgetLine).firstMatch
        XCTAssertTrue(app.buttons["Wochenrückblick"].fastWaitForExistence(timeout: Self.timeout))
        try audit("Erfassen")
        dragUpUntilHittable(budget)
        XCTAssertTrue(budget.isHittable, "The budget line is not reachable")
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "AX5/dark Erfassen (Tagesbilanz)", for: [.textClipped])

        let reviewEntry = app.buttons["Wochenrückblick"].firstMatch
        XCTAssertTrue(reviewEntry.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(reviewEntry.isHittable, "The weekly review toolbar button is not reachable")
        reviewEntry.tap()
        XCTAssertTrue(app.navigationBars["Wochenrückblick"].fastWaitForExistence(timeout: Self.timeout))
        try audit("Wochenrückblick")
        dragUpUntilHittable(app.descendants(matching: .any).matching(identifier: AccessibilityID.WeekReview.trendLink).firstMatch)
        waitUntilScreenIsStable()
        // Only clipping: at this scroll position a row lies half behind the navigation bar, and the audit measures its contrast
        // against the glass of the bar (first run 2026-11-25: weekday mark "Di" at y = −14 pt), not against the list background.
        try AuditAllowlist.audit(app, screen: "AX5/dark Wochenrückblick (weiter unten)", for: [.textClipped])
        app.navigationBars.buttons.firstMatch.tap()

        openShoppingList()
        let instruction = app.staticTexts["Artikel eingeben und auf Plus tippen."].firstMatch
        XCTAssertTrue(instruction.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertLessThan(instruction.frame.maxY, app.textFields["Artikel hinzufügen"].firstMatch.frame.minY,
                          "The input bar covers the empty list guidance")
        let source = app.staticTexts["shopping.source"].firstMatch
        XCTAssertTrue(source.isHittable)
        XCTAssertLessThanOrEqual(source.frame.maxY, app.textFields["Artikel hinzufügen"].firstMatch.frame.minY + 1)
        let plus = app.buttons["shopping.add"].firstMatch
        XCTAssertTrue(plus.exists && !plus.isEnabled)
        XCTAssertGreaterThanOrEqual(plus.frame.height, Self.minimumTapTarget)
        XCTAssertLessThanOrEqual(plus.frame.maxY, app.tabBars.firstMatch.frame.minY + 1)
        try audit("Einkaufsliste")
    }

    func testAuditMealAndBarcodeLargestTextAndDark() throws {
        try auditBarcodeScan(audit)
    }

    func testAuditProjectProgressLargestTextAndDark() throws {
        try auditProjectProgress(audit)
    }
}
