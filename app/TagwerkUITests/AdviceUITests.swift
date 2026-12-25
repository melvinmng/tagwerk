import XCTest

/// The daily advice (#364): the row in "Planen", the card with its two sides, the list of all cards, the section of the morning
/// sheet and the switches of the settings. The tests check identifiers and fixed interface texts, never the wording of a card: the
/// card of the day changes with the date, and the texts belong to the deck.
extension UITestCase {
    /// The first element with this identifier that can be hit (a row scrolled out of view can stay in the tree).
    ///
    /// `revealingByScrollingUp` drags the page down until the element shows: "Planen" opens with the grid scrolled to the clock, so the
    /// cards in the head of the day lie above the visible part.
    func onScreenElement(_ identifier: String, revealingByScrollingUp: Bool = false, timeout: TimeInterval = UITestCase.timeout,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let query = app.descendants(matching: .any).matching(identifier: identifier)
        func hittable() -> XCUIElement? { query.allElementsBoundByIndex.first { $0.exists && $0.isHittable } }
        if revealingByScrollingUp {
            // The row also has to lie fully below the navigation bar and the control row of "Planen" under it (the day, week and
            // month switch and the arrows, a `safeAreaBar` that is no bar in the accessibility tree): a row that peeks out under them is
            // hittable, but a tap in its middle lands on them. Run 48557487976 (UI shard 2, both attempts): the row stood at y 133 to 184,
            // below the navigation bar (116) but under the switch (123 to 155), and the tap did not open the sheet. A drag leaves
            // momentum, so the screen settles before the position counts.
            let navigationBar = app.navigationBars.firstMatch
            let topControls = app.buttons.matching(NSPredicate(
                format: "label IN %@ OR label BEGINSWITH 'Vorherige' OR label BEGINSWITH 'Nächste'", ["Tag", "Woche", "Monat"]))
            func topEdge() -> CGFloat {
                let barBottom = navigationBar.frame.maxY
                // Only controls right under the navigation bar count, not buttons with the same words further down the page.
                let controls = topControls.allElementsBoundByIndex.map(\.frame).filter { $0.minY < barBottom + 60 && $0.height > 0 }
                return controls.map(\.maxY).reduce(barBottom, max)
            }
            func clearOfNavigationBar() -> Bool {
                guard let element = hittable() else { return false }
                return element.frame.minY >= topEdge()
            }
            var drags = 0
            while drags < 24 {
                waitUntilScreenIsStable(file: file, line: line)
                if clearOfNavigationBar() { break }
                let row = query.allElementsBoundByIndex.first { $0.exists && $0.frame.midX > 0 && $0.frame.midX < app.frame.width }
                if let row {
                    // At AX5 the first row starts several screens above the grid. The task panel
                    // occupies the lower half, so aim for the middle of the unobstructed area.
                    let panel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ohne Uhrzeit")).firstMatch
                    let bottom = panel.exists ? panel.frame.minY : app.frame.maxY
                    dragPageSlowly(by: (topEdge() + bottom) / 2 - row.frame.midY)
                } else {
                    dragPage(towardsTop: true, inUpperHalf: true)
                }
                drags += 1
            }
        }
        var found: XCUIElement?
        eventually(timeout: timeout, "\(identifier) is not on screen", file: file, line: line) {
            found = hittable()
            return found != nil
        }
        return found ?? query.firstMatch
    }
}

final class AdviceUITests: UITestCase {
    /// The advice is off in UI tests unless the launch argument asks for it, so the layout tests of "Planen" do not depend on it.
    override var extraLaunchArguments: [String] { Self.morningClockArguments + Self.adviceArguments }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The row opens the card as a sheet; "Antwort zeigen" turns it; the catalog lists all parts with today's card marked;
    /// after "Fertig" the row says "angesehen". The row also stands fully between the navigation bar and the tab bar.
    func testRowOpensCardFlipsAndListsAllCards() throws {
        let row = onScreenElement(AccessibilityID.Advice.row, revealingByScrollingUp: true)
        let navigationBar = app.navigationBars.firstMatch
        XCTAssertGreaterThanOrEqual(row.frame.minY, navigationBar.frame.maxY, "The row lies under the navigation bar")
        XCTAssertLessThanOrEqual(row.frame.maxY, app.tabBars.firstMatch.frame.minY, "The row lies under the tab bar")
        XCTAssertFalse(app.buttons["planning.day.overview"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Starten"].firstMatch.exists && app.staticTexts["Tagesstart"].firstMatch.exists)
        let dismiss = element(AccessibilityID.Advice.rowDismiss)
        XCTAssertTrue(dismiss.isHittable)
        XCTAssertGreaterThanOrEqual(dismiss.frame.width, Self.minimumTapTarget)
        XCTAssertLessThanOrEqual(row.frame.maxX, dismiss.frame.minX)
        try Self.exportLayout(app, screen: "Planen › Rat des Tages")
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
        try Self.exportLayout(app, screen: "Rat des Tages › Alle Karten")
        // The four Carnegie parts: each heading shows while the list is dragged down.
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
        eventually("The row does not say \"angesehen\" after the answer was shown") {
            self.app.descendants(matching: .any).matching(identifier: AccessibilityID.Advice.row).allElementsBoundByIndex
                .contains { $0.isHittable && $0.label.contains("angesehen") }
        }
    }

    /// The "×" removes the row for today. The morning sheet shows the section below "Fokus". In the settings the main switch takes the
    /// two place switches with it.
    func testDismissHidesRowAndSettingsSwitchHidesAdvice() {
        tab("Erfassen")
        captureButton("Tagesstart").tap()
        XCTAssertTrue(app.navigationBars["Tagesstart"].waitForExistence(timeout: Self.timeout), "The morning sheet did not open")
        let focus = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Fokus für heute")).firstMatch
        XCTAssertTrue(focus.waitForExistence(timeout: Self.timeout) && focus.isHittable)
        let showAnswer = element(AccessibilityID.Advice.showAnswer)
        scrollTo(showAnswer, maxSwipes: 12)
        XCTAssertFalse(focus.exists && showAnswer.frame.minY < focus.frame.minY, "Advice precedes the focus shortcut")
        tapButton("Abschließen")
        waitUntilGone(app.navigationBars["Tagesstart"])

        tab("Planen")
        _ = onScreenElement(AccessibilityID.Advice.row, revealingByScrollingUp: true)
        onScreenElement(AccessibilityID.Advice.rowDismiss).tap()
        eventually("The advice row stays after \"×\"") {
            !self.app.descendants(matching: .any).matching(identifier: AccessibilityID.Advice.row).allElementsBoundByIndex.contains { $0.isHittable }
        }

        tab("Einstellungen")
        openSettingsRow("Routinen")
        waitUntilScreenIsStable()
        let mainSwitch = app.switches[AccessibilityID.Advice.enabled]
        let planSwitch = app.switches[AccessibilityID.Advice.showsInPlan]
        // The form creates these rows lazily. Reveal the last one before checking the whole group.
        _ = scrollClearOfTabBar(planSwitch, maxSwipes: 14)
        waitUntilScreenIsStable()
        XCTAssertTrue(app.switches[AccessibilityID.Advice.showsInMorning].isHittable, "The morning switch is missing")
        XCTAssertTrue(planSwitch.isHittable, "The place switch for Planen is missing")
        tapSettingsSwitch(mainSwitch)
        waitUntilGone(app.switches[AccessibilityID.Advice.showsInMorning])
        XCTAssertFalse(app.switches[AccessibilityID.Advice.showsInPlan].exists, "The place switches stay after the main switch went off")
    }
}


/// Exercise a law with no question, motto or practice prompt. The clock cannot change the chosen format.
final class AdviceLawUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        Self.morningClockArguments + ["-TagwerkUITestAdvice", "-TagwerkUITestAdviceCard", "109"]
    }

    func testLawShowsTypedSectionsAndReturnsToFront() {
        onScreenElement(AccessibilityID.Advice.row, revealingByScrollingUp: true).tap()
        let front = app.staticTexts["advice.section.law"]
        XCTAssertTrue(front.waitForExistence(timeout: Self.timeout))
        app.buttons[AccessibilityID.Advice.showAnswer].tap()
        let origin = app.staticTexts["advice.section.origin"]
        XCTAssertTrue(origin.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts[AccessibilityID.Advice.motto].exists)
        XCTAssertFalse(app.staticTexts[AccessibilityID.Advice.sectionPractice].exists)
        let back = app.buttons[AccessibilityID.Advice.hideAnswer]
        scrollTo(back)
        back.tap()
        XCTAssertTrue(front.waitForExistence(timeout: Self.timeout))
    }
}
