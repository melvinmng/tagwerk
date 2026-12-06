import XCTest

/// The daily advice (#364): the row in "Planen", the card with its two sides, the list of all cards, the section of the morning
/// sheet and the switches of the settings. The tests check identifiers and fixed interface texts, never the wording of a card: the
/// card of the day changes with the date, and the texts belong to the deck.
final class AdviceUITests: UITestCase {
    /// The advice is off in UI tests unless the launch argument asks for it, so the layout tests of "Planen" do not depend on it.
    override var extraLaunchArguments: [String] { Self.morningClockArguments + ["-TagwerkUITestAdvice"] }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The row opens the card as a sheet; "Antwort zeigen" turns it; "Alle 30 Karten" lists the four parts with today's card marked;
    /// after "Fertig" the row says "angesehen". The row also stands fully between the navigation bar and the tab bar.
    func testRowOpensCardFlipsAndListsAllCards() {
        let row = element(AccessibilityID.Advice.row)
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "The advice row is missing in Planen")
        let navigationBar = app.navigationBars.firstMatch
        XCTAssertGreaterThanOrEqual(row.frame.minY, navigationBar.frame.maxY, "The row lies under the navigation bar")
        XCTAssertLessThanOrEqual(row.frame.maxY, app.tabBars.firstMatch.frame.minY, "The row lies under the tab bar")
        XCTAssertTrue(row.label.contains("Karte"), "The row does not name the card: \(row.label)")
        row.tap()

        XCTAssertTrue(app.navigationBars["Rat des Tages"].waitForExistence(timeout: Self.timeout), "The advice sheet did not open")
        let showAnswer = element(AccessibilityID.Advice.showAnswer)
        XCTAssertTrue(showAnswer.waitForExistence(timeout: Self.timeout), "The front of the card has no \"Antwort zeigen\"")
        XCTAssertFalse(element(AccessibilityID.Advice.sectionIdea).exists, "The back shows before the card was turned")
        showAnswer.tap()
        XCTAssertTrue(element(AccessibilityID.Advice.sectionIdea).waitForExistence(timeout: Self.timeout), "The back has no \"Kernidee\"")
        XCTAssertTrue(element(AccessibilityID.Advice.motto).exists, "The back has no motto")

        element(AccessibilityID.Advice.allCards).tap()
        let firstPart = element(AccessibilityID.Advice.part(1))
        XCTAssertTrue(firstPart.waitForExistence(timeout: Self.timeout), "The list of all cards did not open")
        // The four parts: each heading shows while the list is dragged down.
        for part in 1...4 { scrollTo(element(AccessibilityID.Advice.part(part))) }
        // Today's card can lie in any part, and the list builds its rows lazily: look for the mark down the list, then up again.
        let today = element(AccessibilityID.Advice.todayRow)
        for _ in 0..<12 where !today.exists { dragPage(towardsTop: false) }
        for _ in 0..<24 where !today.exists { dragPage(towardsTop: true) }
        XCTAssertTrue(today.exists, "Today's card is not marked in the list")
        XCTAssertTrue(today.label.contains("Heute"), "The row of today's card has no mark \"Heute\": \(today.label)")

        app.navigationBars.buttons.firstMatch.tap()
        tapButton("Fertig")
        waitUntilGone(app.navigationBars["Rat des Tages"])
        eventually("The row does not say \"angesehen\" after the answer was shown") { self.element(AccessibilityID.Advice.row).label.contains("angesehen") }
    }

    /// The "×" removes the row for today. The morning sheet shows the section before "Fokus". In the settings the main switch takes the
    /// two place switches with it.
    func testDismissHidesRowAndSettingsSwitchHidesAdvice() {
        tab("Erfassen")
        onScreen(label: "Tagesstart.*", matching: true).tap()
        XCTAssertTrue(app.navigationBars["Tagesstart"].waitForExistence(timeout: Self.timeout), "The morning sheet did not open")
        let showAnswer = element(AccessibilityID.Advice.showAnswer)
        scrollTo(showAnswer, maxSwipes: 12)
        let focus = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Fokus für heute")).firstMatch
        scrollTo(focus, maxSwipes: 12)
        XCTAssertFalse(showAnswer.exists && showAnswer.frame.minY > focus.frame.minY, "The advice section comes after \"Fokus\"")
        tapButton("Abschließen")
        waitUntilGone(app.navigationBars["Tagesstart"])

        tab("Planen")
        let row = element(AccessibilityID.Advice.row)
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "The advice row is missing in Planen")
        element(AccessibilityID.Advice.rowDismiss).tap()
        waitUntilGone(row)

        tab("Einstellungen")
        openSettingsRow("Routinen")
        let mainSwitch = app.switches[AccessibilityID.Advice.enabled]
        scrollTo(mainSwitch, maxSwipes: 14)
        XCTAssertTrue(app.switches[AccessibilityID.Advice.showsInMorning].exists, "The place switch for the morning start is missing")
        XCTAssertTrue(app.switches[AccessibilityID.Advice.showsInPlan].exists, "The place switch for Planen is missing")
        mainSwitch.tap()
        waitUntilGone(app.switches[AccessibilityID.Advice.showsInMorning])
        XCTAssertFalse(app.switches[AccessibilityID.Advice.showsInPlan].exists, "The place switches stay after the main switch went off")
    }
}
