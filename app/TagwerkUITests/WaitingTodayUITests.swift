import XCTest

/// Shared steps of the UI tests for the places of "Heute" that leave out resting waiting tasks and show due follow-ups (#454): the day
/// page ("Planen") as a list and as a grid with its panel, the drawer "Ungeplant" and the settings of the notifications. The demo data
/// holds six local tasks with a waiting mark (`-TagwerkUITestWaiting`): "Angebot Druckerei prüfen" and "Rückruf Steuerberater" are due
/// for a follow-up, "Vertrag zurückschicken" waits but is due today, and "Logo-Varianten", "Kaution zurück?" and "Folien einsammeln"
/// rest. The tests check identifiers and the beginning of texts, never a date. Every audit is one test with a fresh start and the
/// fixed clock.
@MainActor
class WaitingTodayUITestCase: WaitingUITestCase {
    /// The route `plan/unplanned` (widget "Ungeplant") opens the drawer at launch.
    override var extraLaunchArguments: [String] {
        waitingArguments + AuditAllowlist.fixedClockArguments
            + (name.contains("UnplannedDrawer") ? ["-TagwerkUITestRoute", "plan/unplanned"] : [])
    }

    /// The header of the section "Nachfassen" on the day page (list or grid).
    var followUpHeader: XCUIElement { app.staticTexts[AccessibilityID.PlanWaiting.followUp].firstMatch }

    /// The first line of the row "n wartende Aufgaben ruhen".
    var hintLine: XCUIElement { app.staticTexts[AccessibilityID.PlanWaiting.waitingHint].firstMatch }

    /// A text of the screen that begins with `prefix`.
    func text(beginningWith prefix: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// Plan › today as a list: aligns the grid to the clock, switches the page to the list and waits until it stands still.
    func showDayList(file: StaticString = #filePath, line: UInt = #line) {
        waitFor("Sprechstunde", file: file, line: line)
        alignDayGridToNow(file: file, line: line)
        let button = app.buttons["Als Liste zeigen"].firstMatch
        eventually("The button \"Als Liste zeigen\" of the shown day is not on screen", file: file, line: line) { button.exists && button.isHittable }
        button.tap()
        eventually("The day did not switch to the list", file: file, line: line) { self.app.buttons["Als Stundenraster zeigen"].firstMatch.exists }
        waitFor("Ablauf", file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
    }

    /// Drags the list up until `target` can be hit; `inspect` runs after every step, for checks over the whole list. At most 25 steps.
    func scrollThroughList(to target: XCUIElement, inspect: () -> Void = {}, file: StaticString = #filePath, line: UInt = #line) {
        var steps = 0
        inspect()
        while !(target.exists && target.isHittable), steps < 25 {
            dragPage(towardsTop: false)
            inspect()
            steps += 1
        }
        XCTAssertTrue(target.exists && target.isHittable, "\(target) is not reachable by scrolling", file: file, line: line)
    }

    /// Drags the list to its end (a drag no longer moves the last header "Überfällig"), checking after every step.
    func scrollToEndOfList(inspect: () -> Void = {}) {
        let header = app.staticTexts.matching(NSPredicate(format: "label == %@", "Überfällig"))
        func headerTop() -> CGFloat? {
            header.allElementsBoundByIndex.lazy.map(\.frame).first { $0.minX >= 0 && $0.minX < 100 }?.minY
        }
        var previousTop: CGFloat?
        inspect()
        for _ in 0..<25 {
            dragPage(towardsTop: false)
            inspect()
            let top = headerTop()
            if let top, let previousTop, abs(top - previousTop) < 1 { break }
            previousTop = top
        }
        waitUntilScreenIsStable()
    }

    /// Opens the panel "Ohne Uhrzeit" of the grid.
    func openPanel(file: StaticString = #filePath, line: UInt = #line) {
        let header = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ohne Uhrzeit")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: Self.timeout), "The panel \"Ohne Uhrzeit\" is missing", file: file, line: line)
        header.tap()
        eventually("The panel did not open", file: file, line: line) { self.followUpHeader.exists }
    }
}

final class WaitingTodayUITests: WaitingTodayUITestCase {
    func testDayPageShowsFollowUpSection() {
        showDayList()
        scrollThroughList(to: followUpHeader)
        XCTAssertTrue(app.staticTexts["Rückruf Steuerberater"].firstMatch.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Angebot Druckerei prüfen"].firstMatch.exists, "\"Angebot Druckerei prüfen\" is not in \"Nachfassen\"")
        XCTAssertTrue(text(beginningWith: "Anna Weber · Nachfassen").exists, "The follow-up line of the first row is missing")
        XCTAssertTrue(text(beginningWith: "Hr. Brandt · Nachfassen seit").exists, "The follow-up line of the overdue row is missing")
    }

    func testDormantTasksAreMissingOnTheDayPage() {
        showDayList()
        var sawBadge = false
        let resting = ["Logo-Varianten", "Kaution zurück?", "Folien einsammeln"]
        scrollToEndOfList {
            for title in resting {
                XCTAssertFalse(self.app.staticTexts[title].firstMatch.exists, "\(title) rests and must not be on the day page")
            }
            if self.app.staticTexts["wartet auf Kanzlei Brandt"].firstMatch.exists { sawBadge = true }
        }
        XCTAssertTrue(sawBadge, "\"Vertrag zurückschicken\" is due today and keeps its row with the waiting badge")
        XCTAssertTrue(app.staticTexts["Vertrag zurückschicken"].firstMatch.exists)
    }

    func testDormantHintOpensTasksWithWaitingExpanded() {
        showDayList()
        scrollThroughList(to: hintLine)
        XCTAssertTrue(hintLine.label.hasPrefix("3 wartende Aufgaben ruhen"), "The hint says: \(hintLine.label)")
        XCTAssertTrue(text(beginningWith: "nächste Wiedervorlage").exists, "The second line of the hint is missing")
        let show = app.buttons[AccessibilityID.PlanWaiting.hintShow].firstMatch
        XCTAssertTrue(show.isHittable, "The button \"Anzeigen\" is not on screen")
        show.tap()
        XCTAssertTrue(app.navigationBars["Aufgaben"].waitForExistence(timeout: Self.timeout), "The tab \"Aufgaben\" did not open")
        eventually("The waiting section did not open") { (self.waitingHeader.value as? String) == "aufgeklappt" }
        XCTAssertTrue(row("Logo-Varianten").waitForExistence(timeout: Self.timeout), "The resting task is not visible after opening the section")
    }

    func testFollowUpRowMenuOffersWaitingActions() {
        showDayList()
        let menu = app.buttons[AccessibilityID.PlanWaiting.actions("Angebot Druckerei prüfen")].firstMatch
        scrollThroughList(to: menu)
        menu.tap()
        XCTAssertTrue(app.buttons["Nachfassen verschieben"].firstMatch.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Zurück in den Ablauf"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Vermerk bearbeiten …"].firstMatch.exists)
        let answer = app.buttons["Antwort erhalten"].firstMatch
        waitUntilScreenIsStable()
        XCTAssertTrue(answer.isHittable)
        answer.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitUntilGone(answer)
        XCTAssertTrue(app.buttons["Heute einplanen"].firstMatch.waitForExistence(timeout: Self.timeout),
                      "The day page did not ask how to continue")
        app.buttons["Ohne Einplanung"].firstMatch.tap()
        eventually("The follow-up remained on the day page") { !menu.exists }
    }

    func testEmptyDayPageHasNoFollowUpSectionOrHint() {
        showDayList()
        scrollToEndOfList {
            XCTAssertFalse(self.followUpHeader.exists, "No marks, so no section \"Nachfassen\"")
            XCTAssertFalse(self.hintLine.exists, "No marks, so no hint line")
        }
        XCTAssertFalse(followUpHeader.exists || hintLine.exists)
    }

    func testFollowUpTodayButtonPlansTheTask() {
        showDayList()
        let title = app.staticTexts["Rückruf Steuerberater"].firstMatch
        scrollThroughList(to: title)
        let line = text(beginningWith: "Hr. Brandt · Nachfassen")
        XCTAssertTrue(line.exists, "The task does not stand under \"Nachfassen\"")
        // The button \"Heute\" stands in the row of the title.
        let buttons = app.buttons.matching(NSPredicate(format: "label == %@", "Heute")).allElementsBoundByIndex
            .filter { $0.isHittable && abs($0.frame.midY - title.frame.midY) < 40 }
        guard let button = buttons.first else { return XCTFail("The button \"Heute\" of the row is not on screen") }
        button.tap()
        eventually("The task still stands under \"Nachfassen\"") { !self.text(beginningWith: "Hr. Brandt · Nachfassen").exists }
        XCTAssertTrue(app.staticTexts["Rückruf Steuerberater"].firstMatch.exists, "The planned task is gone from the page")
    }

    func testDayGridPanelNamesTheFollowUps() throws {
        waitFor("Sprechstunde")
        alignDayGridToNow()
        let header = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "2 nachfassen")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: Self.timeout), "The closed panel does not name the follow-ups")
        openPanel()
        XCTAssertTrue(followUpHeader.exists)
        XCTAssertTrue(app.staticTexts["Angebot Druckerei prüfen"].firstMatch.exists)
        XCTAssertTrue(hintLine.exists, "The hint line is not in the panel")
        XCTAssertTrue(hintLine.label.hasPrefix("3 wartende Aufgaben ruhen"), "The hint says: \(hintLine.label)")
        try Self.exportLayout(app, screen: "Planen › Ohne Uhrzeit › Nachfassen")
    }

    func testDormantTasksAreMissingInTheUnplannedDrawer() {
        let search = app.textFields["Ungeplante suchen"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: Self.timeout), "The drawer \"Ungeplant\" did not appear")
        eventually("The drawer stayed collapsed") { search.isHittable }
        search.tap()
        search.typeText("Literatur")
        XCTAssertTrue(app.staticTexts["Literatur sichten"].firstMatch.waitForExistence(timeout: Self.timeout), "A task without a mark is missing")
        for title in ["Logo", "Kaution", "Folien"] {
            replaceText(of: search, with: title)
            // The drawer answers within a moment; a resting task never turns up.
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch.exists,
                           "A resting task is in the drawer \"Ungeplant\" (search \(title))")
        }
    }

    /// Opens the hit of the settings search for `query` that starts with `title`; the list shows the row of the hit.
    private func openSettingsHit(_ query: String, title: String) {
        tab("Einstellungen")
        let field = adaptiveListSearchField
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout), "The settings have no search field")
        field.tap()
        field.typeText(query)
        let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: Self.timeout), "The settings search has no hit \"\(title)\"")
        hit.tap()
    }

    func testFollowUpSwitchIsInNotificationSettings() {
        openSettingsHit("Wiedervorlage", title: "Wiedervorlagen")
        let toggle = app.switches[AccessibilityID.SettingsWaiting.followUpSwitch].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: Self.timeout), "The switch \"Wiedervorlagen\" is not in the settings")
        eventually("The switch \"Wiedervorlagen\" is not on screen") { toggle.isHittable }
        XCTAssertEqual(toggle.value as? String, "1", "The switch \"Wiedervorlagen\" is not on by default")
    }

    func testDefaultFollowUpIsAdjustable() {
        openSettingsHit("Nachfassen", title: "Nachfassen vorausgewählt")
        let picker = app.descendants(matching: .any)[AccessibilityID.SettingsWaiting.defaultFollowUp].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: Self.timeout), "The picker \"Nachfassen vorausgewählt\" is not in the settings")
        eventually("The picker is not on screen") { picker.isHittable }
        XCTAssertTrue(picker.label.contains("3 Tage vorher") || (picker.value as? String) == "3 Tage vorher",
                      "The default is not three days: \(picker.label) / \(String(describing: picker.value))")
        picker.tap()
        let week = app.buttons["7 Tage vorher"].firstMatch
        XCTAssertTrue(week.waitForExistence(timeout: Self.timeout), "The menu does not offer \"7 Tage vorher\"")
        XCTAssertTrue(app.buttons["Ohne"].firstMatch.exists, "The menu does not offer \"Ohne\"")
        week.tap()
        eventually("The picker did not take the choice") { picker.label.contains("7 Tage vorher") || (picker.value as? String) == "7 Tage vorher" }
        openTasks()
        scrollClearOfTabBar(row("Literatur sichten")).press(forDuration: 1.0)
        menuButton("Warte auf …").tap()
        let weekChoice = app.buttons[AccessibilityID.Waiting.followUpChoice("before-7")].firstMatch
        XCTAssertTrue(weekChoice.waitForExistence(timeout: Self.timeout), "The waiting sheet did not open")
        XCTAssertTrue(weekChoice.isSelected, "The waiting sheet did not use the saved default")
    }

    func testDayPageFollowUpAudit() throws {
        showDayList()
        dragUntilClearOfBars(followUpHeader, towardsTopWhileAbsent: false, what: "The follow-up header")
        let footer = app.staticTexts["Zählt erst zur Auslastung, wenn du es einplanst."].firstMatch
        let controlRowBottom = app.navigationBars.firstMatch.frame.maxY + 44
        let target = controlRowBottom + 100
        for _ in 0..<6 {
            guard followUpHeader.exists else { break }
            let delta = target - followUpHeader.frame.minY
            if abs(delta) <= 35 { break }
            dragPageSlowly(by: delta)
            waitUntilScreenIsStable()
        }
        XCTAssertTrue(isClearOfBars(followUpHeader), "The follow-up header must be visible for the audit")
        XCTAssertTrue(isClearOfBars(footer), "The follow-up footer must be visible for the audit")
        waitUntilScreenIsStable()
        // The system Dynamic Type pass moved this scrolled list and repeatedly reported zero-sized,
        // unnamed elements. Compare the rendered follow-up texts in separate launches instead.
        let standardHeights = followUpTextHeights()
        try AuditAllowlist.audit(app, screen: "Planen (Liste)", for: .textClipped)
        try AuditAllowlist.audit(app, screen: "Planen (Liste)", for: XCUIAccessibilityAuditType.all.subtracting([.textClipped, .dynamicType]))

        launchApp(extraArguments: ["-TagwerkUITestTextSize", "accessibility5"])
        showDayList()
        let enlargedHeights = followUpTextHeights()
        for (text, standardHeight) in standardHeights {
            XCTAssertGreaterThan(enlargedHeights[text] ?? 0, standardHeight, "\(text) did not grow at AX5")
        }
    }

    private func followUpTextHeights() -> [String: CGFloat] {
        let labels = ["Angebot Druckerei prüfen", "Anna Weber · Nachfassen", "Zählt erst zur Auslastung"]
        return Dictionary(uniqueKeysWithValues: labels.map { label in
            let element = text(beginningWith: label)
            dragUntilClearOfBars(element, towardsTopWhileAbsent: false, what: label)
            waitUntilScreenIsStable()
            XCTAssertTrue(isClearOfBars(element), "\(label) must be visible when measured")
            return (label, element.frame.height)
        })
    }

    func testDayGridPanelAudit() throws {
        waitFor("Sprechstunde")
        alignDayGridToNow()
        openPanel()
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Planen (Tag)", for: .all)
    }
}

/// AX5 and dark mode of the day page with follow-ups: clipped text and contrast. The standard test also measures text growth at AX5.
final class WaitingTodayLargeTextUITests: WaitingTodayUITestCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + super.extraLaunchArguments
    }

    func testAuditDayListFollowUpLargestTextAndDark() throws {
        showDayList()
        let nextDay = app.buttons["Nächster Tag"].firstMatch
        let scopes = app.buttons["Tag"].firstMatch
        let controlRowBottom = max(nextDay.frame.maxY, scopes.frame.maxY)
        scrollThroughList(to: followUpHeader)
        waitUntilScreenIsStable()
        // Align the section boundary, so the preceding multiline footer ends above the fixed day controls.
        for _ in 0..<6 {
            let delta = controlRowBottom + 8 - followUpHeader.frame.minY
            if abs(delta) < 5 { break }
            dragPageSlowly(by: delta)
            waitUntilScreenIsStable()
        }
        XCTAssertTrue(followUpHeader.isHittable && followUpHeader.frame.minY >= controlRowBottom)
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Liste)", for: [.textClipped, .contrast])
        // The badge follows this section. After an audit the list can also be back
        // at its beginning. Find the row directly, even on days with extra events.
        let waitingBadge = app.staticTexts["wartet auf Kanzlei Brandt"].firstMatch
        dragUntilClearOfBars(waitingBadge, towardsTopWhileAbsent: false, what: "The waiting badge")
        let title = app.staticTexts["Vertrag zurückschicken"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: Self.timeout))
        // The tall title precedes the badge. Keep both within the visible list, below the day switch.
        for _ in 0..<4 {
            let delta = controlRowBottom + 18 - title.frame.minY
            if abs(delta) < 6 { break }
            dragPageSlowly(by: delta)
            waitUntilScreenIsStable()
        }
        // When the waiting task is last, the large multiline footer straddles the tab bar.
        // Show the preceding task alongside the waiting task in this layout.
        let footer = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Tippe auf „Heute“")).firstMatch
        let bottom = app.tabBars.firstMatch.frame.minY
        if footer.exists, footer.frame.minY < bottom, footer.frame.maxY > bottom {
            dragPageSlowly(by: bottom - 16 - waitingBadge.frame.maxY)
            waitUntilScreenIsStable()
        }
        XCTAssertGreaterThanOrEqual(title.frame.minY, controlRowBottom)
        XCTAssertTrue(isClearOfBars(waitingBadge) && waitingBadge.frame.minY >= controlRowBottom,
                      "The waiting badge must be visible below the control row")
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen (Liste, unten)", for: [.textClipped, .contrast])
    }

    func testAuditDayGridPanelFollowUpLargestTextAndDark() throws {
        waitFor("Sprechstunde")
        alignDayGridToNow()
        openPanel()
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "AX5/dark Planen", for: [.textClipped, .contrast])
    }
}
