import XCTest

/// The screens of "Warte auf" in the largest text size (AX5) and dark mode: clipped text and contrast (the Dynamic Type check is left to
/// the default-size audits in `WaitingListUITests` and `WaitingManageUITests`). One audit per screen with a fresh start, as in
/// `FriendsLargeTextUITests`. Nightly only (`nightly-only.txt`).
final class WaitingLargeTextUITests: WaitingUITestCase {
    override var extraLaunchArguments: [String] {
        waitingArguments + ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + AuditAllowlist.fixedClockArguments
    }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: "AX5/dark " + screen, for: [.textClipped, .contrast])
    }

    private func taskOnScreen(_ title: String) -> XCUIElement {
        let task = row(title)
        dragUntilClearOfBars(task, towardsTopWhileAbsent: false, what: title)
        return task
    }

    private func openMenu(of title: String) {
        taskOnScreen(title).press(forDuration: 1.0)
    }

    func testAuditWaitingListLargestTextAndDark() throws {
        openTasks()
        expandWaiting()
        XCTAssertGreaterThanOrEqual(waitingHeader.frame.height, Self.minimumTapTarget)
        let logo = taskOnScreen("Logo-Varianten")
        XCTAssertTrue(logo.label.contains("Mira"))
        XCTAssertTrue(logo.label.contains("nachfassen"))
        try audit("Aufgaben")
    }

    func testAuditWaitingSheetLargestTextAndDark() throws {
        openTasks()
        openMenu(of: "Einkaufen")
        menuButton("Warte auf …").tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Waiting.sheetSave].waitForExistence(timeout: Self.timeout))
        try audit("Warte auf … (Sheet)")
    }

    func testAuditAnswerDialogLargestTextAndDark() throws {
        openTasks()
        openMenu(of: "Angebot Druckerei prüfen")
        menuButton("Antwort erhalten").tap()
        XCTAssertTrue(app.buttons["Heute einplanen"].firstMatch.waitForExistence(timeout: Self.timeout))
        try audit("Antwort erhalten (Dialog)")
        let unplanned = app.buttons["Ohne Einplanung"].firstMatch
        dragUntilClearOfBars(unplanned, towardsTopWhileAbsent: false, what: "Keep unscheduled")
        XCTAssertGreaterThanOrEqual(unplanned.frame.height, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "AX5/dark Antwort erhalten › Alle Aktionen")
    }

    func testAuditDetachedRowsLargestTextAndDark() throws {
        openTasks()
        expandWaiting()
        let remove = app.buttons[AccessibilityID.Waiting.removeDetached("Steuerbescheid abwarten")].firstMatch
        dragUntilClearOfBars(remove, towardsTopWhileAbsent: false, what: "The remove button")
        try audit("Aufgaben")
    }

    func testAuditEditorWaitingSectionLargestTextAndDark() throws {
        openTasks()
        taskOnScreen("Bericht überarbeiten").tap()
        turnWaitingSwitchOn()
        let choice = app.buttons[AccessibilityID.Waiting.followUpChoice("3")].firstMatch
        dragUntilClearOfBars(choice, towardsTopWhileAbsent: false, what: "The follow-up date choice")
        waitUntilScreenIsStable()
        XCTAssertGreaterThan(choice.frame.height, 44, "The follow-up choice did not grow at AX5")
        try audit("Aufgabe bearbeiten (Warte auf)")
    }
}
