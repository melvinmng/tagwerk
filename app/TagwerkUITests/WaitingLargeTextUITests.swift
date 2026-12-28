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

    func testAuditFollowUpDatePickerLargestTextAndDark() throws {
        openTasks()
        openMenu(of: "Rückruf Steuerberater")
        menuButton("Nachfassen verschieben").tap()
        onScreen(label: "Datum wählen …").tap()
        let sheet = app.navigationBars["Nachfassen am"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: Self.timeout))
        let date = app.datePickers.firstMatch.buttons.firstMatch
        XCTAssertTrue(date.isHittable)
        XCTAssertFalse(date.label.isEmpty)
        XCTAssertTrue(app.buttons["Abbrechen"].firstMatch.isHittable)
        XCTAssertTrue(app.buttons["Übernehmen"].firstMatch.isHittable)
        try audit("Nachfassen am")
    }

    func testAuditAnswerDialogLargestTextAndDark() throws {
        openTasks()
        openMenu(of: "Angebot Druckerei prüfen")
        menuButton("Antwort erhalten").tap()
        XCTAssertTrue(app.buttons["Heute einplanen"].firstMatch.waitForExistence(timeout: Self.timeout))
        try audit("Antwort erhalten (Dialog)")
        let unplanned = app.buttons["Ohne Einplanung"].firstMatch
        // The tab bar belongs to the task list underneath this modal. Measure
        // the reply sheet's own navigation bar and visible list instead.
        let navigation = app.navigationBars["Antwort erhalten"].firstMatch
        for _ in 0..<6 {
            if unplanned.exists && unplanned.frame.maxY <= app.frame.maxY - 12 && unplanned.isHittable { break }
            dragPage(towardsTop: false)
        }
        waitUntilScreenIsStable()
        let list = app.collectionViews.containing(.button, identifier: "Ohne Einplanung").firstMatch
        guard navigation.exists, list.exists, unplanned.exists, unplanned.isHittable else {
            return XCTFail("The reply sheet did not expose its last action")
        }
        XCTAssertGreaterThanOrEqual(unplanned.frame.minY, navigation.frame.maxY)
        XCTAssertLessThanOrEqual(unplanned.frame.maxY, min(app.frame.maxY, list.frame.maxY) - 12)
        XCTAssertGreaterThanOrEqual(unplanned.frame.height, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "AX5/dark Antwort erhalten › Alle Aktionen")
        unplanned.tap()
        waitUntilGone(navigation)
        let undo = app.buttons.matching(NSPredicate(format: "label == %@", "Rückgängig")).firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: Self.timeout), "Resolving the reply must offer undo")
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
