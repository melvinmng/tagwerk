import XCTest

@MainActor
class FriendsCalendarUITestCase: FriendsUITestCase {
    override var extraLaunchArguments: [String] { super.extraLaunchArguments + ["-TagwerkUITestFriendsCalendar"] }

    var review: XCUIElement { app.buttons["friends.reviewMeetings"].firstMatch }
    var question: XCUIElement { app.staticTexts[AccessibilityID.Friends.calendarQuestion].firstMatch }
    var accept: XCUIElement { app.buttons[AccessibilityID.Friends.calendarAccept].firstMatch }
    var decline: XCUIElement { app.buttons[AccessibilityID.Friends.calendarDecline].firstMatch }
    var explanation: XCUIElement { app.staticTexts[AccessibilityID.Friends.calendarExplanation].firstMatch }

    func openSuggestion() {
        openFriends()
        XCTAssertTrue(review.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(question.exists)
        review.tap()
        XCTAssertTrue(question.fastWaitForExistence(timeout: Self.timeout), "The past calendar event was not suggested")
    }
}

final class FriendsCalendarUITests: FriendsCalendarUITestCase {
    func testCircleFilterHidesCalendarSuggestionsUntilAllIsSelected() {
        openSuggestion()
        chooseCircle("Bekannte")
        waitUntilGone(review)
        waitUntilGone(question)
        XCTAssertTrue(row("Ben").waitForExistence(timeout: Self.timeout))
        chooseCircle("Alle")
        XCTAssertTrue(question.waitForExistence(timeout: Self.timeout))
    }

    func testSuggestionFromPastEvent() {
        openSuggestion()
        XCTAssertTrue(question.label.hasPrefix("Am "))
        XCTAssertTrue(question.label.hasSuffix("Tim getroffen?"))
        XCTAssertTrue(app.staticTexts["Bouldern mit Tim"].exists)
    }

    func testAcceptLogsMeeting() {
        openSuggestion()
        accept.tap()
        eventually("The suggestion did not disappear") { !self.question.exists }
        dragUntilClearOfBars(row("Tim"), towardsTopWhileAbsent: false, what: "Tim after meeting acceptance")
        openFriend("Tim")
        let history = app.descendants(matching: .any).matching(identifier: AccessibilityID.Friends.historyRow)
        scrollTo(history.firstMatch)
        XCTAssertEqual(history.count, 2, "The calendar meeting did not reach Tim's history")
    }

    func testDeclineIsRememberedWhenTheListReopens() {
        openSuggestion()
        decline.tap()
        eventually("The declined suggestion did not disappear") { !self.question.exists }
        app.navigationBars["Freunde"].buttons.firstMatch.tap()
        openFriends()
        XCTAssertTrue(row("Jonas").fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(review.waitForExistence(timeout: 3), "The declined event was suggested again")
    }

    func testNoSuggestionWithTheSwitchOff() {
        openFriendsSettings()
        let toggle = app.switches[AccessibilityID.Friends.settingsCalendar].firstMatch
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        tapSettingsSwitch(toggle)
        eventually("Calendar suggestions did not switch off") { (toggle.value as? String) == "0" }
        openFriends()
        XCTAssertTrue(row("Jonas").fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(review.waitForExistence(timeout: 3), "A suggestion appeared with the switch off")
    }

    func testAuditCalendarSuggestion() throws {
        openSuggestion()
        // Keep the last visible overdue friend clear of the tab bar. Within 26 pt, the bar covers at least half the following row.
        let lastOverdueRow = row("Ben")
        let tabBar = app.tabBars.firstMatch
        let safeGap: ClosedRange<CGFloat> = 4...26
        let preferredGap = (safeGap.lowerBound + safeGap.upperBound) / 2
        for _ in 0..<4 {
            let gap = tabBar.frame.minY - lastOverdueRow.frame.maxY
            if safeGap.contains(gap) { break }
            dragPageSlowly(by: gap - preferredGap)
            waitUntilScreenIsStable()
        }
        XCTAssertTrue(isClearOfBars(lastOverdueRow), "The last overdue friend overlaps a bar")
        XCTAssertTrue(isClearOfBars(explanation), "The calendar explanation is outside the visible list")
        try AuditAllowlist.audit(app, screen: "Freunde", for: .all)
    }
}

final class FriendsCalendarLargeTextUITests: FriendsCalendarUITestCase {
    override var launchesInSetUp: Bool { false }

    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + ["-TagwerkUITestDark"]
    }

    func testAuditCalendarSuggestionLargestTextAndDark() throws {
        launchApp()
        openSuggestion()
        dragUntilClearOfBars(explanation, towardsTopWhileAbsent: false, what: "The standard-size calendar explanation")
        let standardHeight = explanation.frame.height

        launchApp(extraArguments: ["-TagwerkUITestTextSize", "accessibility5"])
        openSuggestion()
        try AuditAllowlist.audit(app, screen: "AX5/dark Freunde (Kalendervorschlag)", for: [.textClipped, .contrast])
        scrollTo(accept)
        XCTAssertGreaterThanOrEqual(accept.frame.height, Self.minimumTapTarget)
        scrollTo(decline)
        XCTAssertGreaterThanOrEqual(decline.frame.height, Self.minimumTapTarget)

        dragUntilClearOfBars(explanation, towardsTopWhileAbsent: false, what: "The calendar explanation")
        XCTAssertGreaterThan(explanation.frame.height, standardHeight, "The calendar explanation did not grow at AX5")
        try AuditAllowlist.audit(app, screen: "AX5/dark Freunde (Kalendervorschlag)", for: [.textClipped, .contrast])

        dragUntilClearOfBars(decline, towardsTopWhileAbsent: true, what: "The decline button")
        decline.tap()
        eventually("The declined suggestion did not disappear") { !self.question.exists }
    }
}
