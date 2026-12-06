import XCTest

/// Accessibility audit of the day list of "Planen" ("Als Liste zeigen"): the header "Ablauf", the capacity card, the rows of the day
/// with the lunch break and the task sections below them. The hour grid is covered by `AccessibilityAuditUITests` and
/// `AccessibilityAuditLargeTextUITests`; the list is a different layout of the same day and has findings of its own.
///
/// The day has no reminder here: the bell is covered by the name checks of `EventReminderMarkUITests`, and setting an alert first would add a
/// sheet round trip to every launch of an audit that is slow already.
///
/// Two tests with a fresh launch each (default size, light; AX5, dark), as the other audits of this target, so no launch runs long enough
/// to hit the audit timeout of the CI runners.
class DayListAuditCase: UITestCase {
    override var extraLaunchArguments: [String] { AuditAllowlist.fixedClockArguments }

    /// Aligns the grid to the clock (see `alignDayGridToNow`), then switches the page to the list and waits until it stands still.
    func showDayList(file: StaticString = #filePath, line: UInt = #line) {
        waitFor("Sprechstunde", file: file, line: line)
        alignDayGridToNow(file: file, line: line)
        // The neighbouring pages of the day view hold buttons with the same name outside the screen: take the one that can be hit. In the
        // largest text size the header "Ablauf" lies below the fold of the grid page, so the page is dragged until the button shows.
        let buttons = app.buttons.matching(NSPredicate(format: "label == %@", "Als Liste zeigen"))
        for _ in 0..<12 where !buttons.allElementsBoundByIndex.contains(where: { $0.exists && $0.isHittable }) { dragPage(towardsTop: false) }
        eventually("The button \"Als Liste zeigen\" of the shown day is not on screen", file: file, line: line) {
            buttons.allElementsBoundByIndex.contains { $0.exists && $0.isHittable }
        }
        buttons.allElementsBoundByIndex.first { $0.exists && $0.isHittable }?.tap()
        eventually("The day did not switch to the list", file: file, line: line) {
            self.app.buttons["Als Stundenraster zeigen"].firstMatch.exists
        }
        // "Ablauf" is the header of the rows: it is on screen in every text size, the lunch break is below the fold in the largest one.
        waitFor("Ablauf", file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
    }

    /// Drags the list up to its end: the task sections ("Geplant ohne Uhrzeit", "Heute offen, nicht zugeordnet", "Überfällig") lie below the rows.
    func scrollToEndOfList() {
        for _ in 0..<25 { dragPage(towardsTop: false) }
        waitUntilScreenIsStable()
    }
}

final class AccessibilityAuditDayListUITests: DayListAuditCase {
    func testAuditDayList() throws {
        showDayList()
        try AuditAllowlist.audit(app, screen: "Planen (Liste)", for: .all)
        // The task sections below the rows. Without the Dynamic Type check: the lower part of a list is where the audit reports a lack of
        // support from run to run (see the entries of `AuditAllowlist`), and the first part above covers the rows themselves.
        scrollToEndOfList()
        try AuditAllowlist.audit(app, screen: "Planen (Liste, unten)", for: XCUIAccessibilityAuditType.all.subtracting(.dynamicType))
    }
}

/// AX5 and dark mode of the day list: clipped text and contrast (the Dynamic Type check belongs to the default-size run, see
/// `AccessibilityAuditLargeTextUITests`).
final class AccessibilityAuditDayListLargeTextUITests: DayListAuditCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + AuditAllowlist.fixedClockArguments
    }

    func testAuditDayListLargestTextAndDark() throws {
        showDayList()
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Liste)", for: [.textClipped, .contrast])
        // The lunch break and the rows around it: the row whose time column broke into one character per line before the layout change.
        let lunch = app.staticTexts.matching(NSPredicate(format: "label == %@", "Mittagspause")).allElementsBoundByIndex
        for _ in 0..<25 where !lunch.contains(where: { $0.exists && $0.isHittable && isClearOfBars($0) }) { dragPage(towardsTop: false) }
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Liste, Mittagspause)", for: [.textClipped, .contrast])
        scrollToEndOfList()
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Liste, unten)", for: [.textClipped, .contrast])
    }
}
