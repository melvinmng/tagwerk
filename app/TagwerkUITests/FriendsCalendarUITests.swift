import XCTest

@MainActor
class FriendsCalendarUITestCase: FriendsUITestCase {
    override var extraLaunchArguments: [String] { super.extraLaunchArguments + ["-TagwerkUITestFriendsCalendar"] }

    var question: XCUIElement { app.staticTexts[AccessibilityID.Friends.calendarQuestion].firstMatch }
    var accept: XCUIElement { app.buttons[AccessibilityID.Friends.calendarAccept].firstMatch }
    var decline: XCUIElement { app.buttons[AccessibilityID.Friends.calendarDecline].firstMatch }
    var explanation: XCUIElement { app.staticTexts[AccessibilityID.Friends.calendarExplanation].firstMatch }

    func openSuggestion() {
        openFriends()
        XCTAssertTrue(question.waitForExistence(timeout: Self.timeout), "The past calendar event was not suggested")
    }
}

final class FriendsCalendarUITests: FriendsCalendarUITestCase {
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
        XCTAssertTrue(row("Jonas").waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(question.waitForExistence(timeout: 3), "The declined event was suggested again")
    }

    func testNoSuggestionWithTheSwitchOff() {
        openFriendsSettings()
        let toggle = app.switches[AccessibilityID.Friends.settingsCalendar].firstMatch
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        eventually("Calendar suggestions did not switch off") { (toggle.value as? String) == "0" }
        openFriends()
        XCTAssertTrue(row("Jonas").waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(question.waitForExistence(timeout: 3), "A suggestion appeared with the switch off")
    }

    func testAuditCalendarSuggestion() throws {
        openSuggestion()
        // Keep the last visible overdue friend above the tab bar without scrolling the calendar explanation out of view.
        let lastOverdueRow = row("Ben")
        let tabBar = app.tabBars.firstMatch
        let navigationBar = app.navigationBars.firstMatch
        let rowTop = tabBar.frame.minY - lastOverdueRow.frame.height - 6
        dragPage(toPlace: lastOverdueRow, atTopBelowNavigationBar: rowTop - navigationBar.frame.maxY)
        XCTAssertTrue(isClearOfBars(explanation), "The calendar explanation is outside the visible list")
        try AuditAllowlist.audit(app, screen: "Freunde", for: .all)
    }
}

final class FriendsCalendarLargeTextUITests: FriendsCalendarUITestCase {
    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"]
    }

    func testAuditCalendarSuggestionLargestTextAndDark() throws {
        openSuggestion()
        try AuditAllowlist.audit(app, screen: "AX5/dark Freunde (Kalendervorschlag)", for: [.textClipped, .contrast])
        scrollTo(accept)
        XCTAssertGreaterThanOrEqual(accept.frame.height, 44)
        scrollTo(decline)
        XCTAssertGreaterThanOrEqual(decline.frame.height, 44)

        dragUntilClearOfBars(explanation, towardsTopWhileAbsent: false, what: "The calendar explanation")
        try AuditAllowlist.audit(app, screen: "AX5/dark Freunde (Kalendervorschlag)", for: [.textClipped, .contrast])

        dragUntilClearOfBars(decline, towardsTopWhileAbsent: true, what: "The decline button")
        decline.tap()
        eventually("The declined suggestion did not disappear") { !self.question.exists }
    }
}
