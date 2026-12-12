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

    private func openMenu(of title: String) {
        scrollClearOfTabBar(row(title)).press(forDuration: 1.0)
    }

    func testAuditWaitingListLargestTextAndDark() throws {
        openTasks()
        XCTAssertTrue(row("Angebot Druckerei prüfen").waitForExistence(timeout: Self.timeout))
        expandWaiting()
        scrollTo(row("Logo-Varianten"), maxSwipes: 20)
        try audit("Aufgaben (Warte auf)")
    }

    func testAuditWaitingSheetLargestTextAndDark() throws {
        openTasks()
        openMenu(of: "Einkaufen")
        onScreen(label: "Warte auf …").tap()
        XCTAssertTrue(app.buttons[AccessibilityID.Waiting.sheetSave].waitForExistence(timeout: Self.timeout))
        try audit("Warte auf … (Sheet)")
    }

    func testAuditAnswerDialogLargestTextAndDark() throws {
        openTasks()
        openMenu(of: "Angebot Druckerei prüfen")
        onScreen(label: "Antwort erhalten").tap()
        XCTAssertTrue(app.buttons["Heute einplanen"].firstMatch.waitForExistence(timeout: Self.timeout))
        try audit("Antwort erhalten (Dialog)")
    }

    func testAuditDetachedRowsLargestTextAndDark() throws {
        openTasks()
        expandWaiting()
        let row = app.descendants(matching: .any)[AccessibilityID.Waiting.detached("Steuerbescheid abwarten")].firstMatch
        scrollTo(row, maxSwipes: 24)
        try audit("Aufgaben (Hinweiszeilen)")
    }

    func testAuditEditorWaitingSectionLargestTextAndDark() throws {
        openTasks()
        scrollClearOfTabBar(row("Bericht überarbeiten")).tap()
        let toggle = app.switches[AccessibilityID.Waiting.editorToggle].firstMatch
        for _ in 0..<14 where !(toggle.exists && toggle.isHittable) { dragPage(towardsTop: false) }
        XCTAssertTrue(toggle.exists && toggle.isHittable, "The switch \"Wartet\" is not reachable")
        toggle.tap()
        try audit("Aufgabe bearbeiten (Warte auf)")
    }
}
