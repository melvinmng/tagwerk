import XCTest

/// "Warte auf" in the task list (#453): the sections "Nachfassen" and "Warte auf", the badge under a title, setting a mark from the
/// context menu and answering or moving a follow-up. The people in the demo data (`-TagwerkUITestWaiting`) are invented. The tests
/// check identifiers and the beginning of texts, never a date. Every audit is one test with a fresh start and the fixed clock.
final class WaitingListUITests: WaitingUITestCase {
    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    /// The row's spoken text carries the badge ("wartet auf Anna Weber, nachfassen heute"), because a row is one accessibility element.
    private func label(of title: String) -> String {
        row(title).label
    }

    func testFollowUpSectionListsDueFollowUps() {
        openTasks()
        let offer = row("Angebot Druckerei prüfen")
        XCTAssertTrue(offer.waitForExistence(timeout: Self.timeout), "The due follow-up is missing")
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.Waiting.followUpHeader].firstMatch.exists, "The section \"Nachfassen\" is missing")
        XCTAssertTrue(row("Rückruf Steuerberater").exists, "The second due follow-up is missing")
        XCTAssertTrue(label(of: "Angebot Druckerei prüfen").contains("wartet auf Anna Weber, nachfassen"),
                      "The badge is not part of the row: \(label(of: "Angebot Druckerei prüfen"))")
        XCTAssertTrue(label(of: "Rückruf Steuerberater").contains("wartet auf Hr. Brandt, nachfassen seit"),
                      "The late follow-up does not say since when: \(label(of: "Rückruf Steuerberater"))")
    }

    func testWaitingSectionIsCollapsedAndExpands() {
        openTasks()
        scrollTo(waitingHeader, maxSwipes: 16)
        XCTAssertEqual(waitingHeader.value as? String, "eingeklappt")
        XCTAssertFalse(row("Logo-Varianten").exists, "A resting task is visible although the section is closed")
        expandWaiting()
        XCTAssertEqual(waitingHeader.value as? String, "aufgeklappt")
        scrollTo(row("Logo-Varianten"), maxSwipes: 8)
        XCTAssertTrue(row("Logo-Varianten").exists, "The resting task is missing in the open section")
        // A second tap closes the section again.
        scrollClearOfTabBar(waitingHeader, maxSwipes: 16).tap()
        eventually("The section \"Warte auf\" did not close") { (waitingHeader.value as? String) == "eingeklappt" }
        XCTAssertFalse(row("Logo-Varianten").exists, "The resting task stays visible after closing")
    }

    func testDormantTaskIsInNoDateSection() {
        openTasks()
        expandWaiting()
        let rows = app.descendants(matching: .any).matching(identifier: AccessibilityID.Tasks.row("Kaution zurück?"))
        scrollTo(rows.firstMatch, maxSwipes: 8)
        XCTAssertEqual(rows.count, 1, "A resting task stands exactly once in the list")
        XCTAssertTrue(label(of: "Kaution zurück?").contains("wartet, nachfassen"), "The task without a person says only \"wartet\": \(label(of: "Kaution zurück?"))")
    }

    func testDueTodayStaysInTodayWithBadge() {
        openTasks()
        let contract = row("Vertrag zurückschicken")
        scrollTo(contract, maxSwipes: 8)
        XCTAssertTrue(label(of: "Vertrag zurückschicken").contains("wartet auf Kanzlei Brandt"),
                      "The waiting task due today lost its badge: \(label(of: "Vertrag zurückschicken"))")
        XCTAssertTrue(label(of: "Vertrag zurückschicken").contains("fällig heute"), "The due date is gone: \(label(of: "Vertrag zurückschicken"))")
    }

    func testEmptyWithoutMarksShowsNoExtraSections() {
        openTasks()
        XCTAssertTrue(row("Bericht überarbeiten").waitForExistence(timeout: Self.timeout), "The demo tasks are missing")
        XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.Waiting.followUpHeader].firstMatch.exists)
        // The end of the list: swipe far enough to be sure the head of "Warte auf" would be built if it existed.
        for _ in 0..<10 { dragPage(towardsTop: false) }
        XCTAssertFalse(waitingHeader.exists, "Without marks the list has no section \"Warte auf\"")
    }

    func testWaitingListAudit() throws {
        openTasks()
        XCTAssertTrue(row("Angebot Druckerei prüfen").waitForExistence(timeout: Self.timeout))
        try audit("Aufgaben (Nachfassen)")
    }
}
