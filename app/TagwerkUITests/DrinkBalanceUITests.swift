import XCTest

final class DrinkBalanceUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        Self.morningClockArguments + ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestTextSize", "accessibility3"]
    }

    func testLargeEnglishSummaryUpdatesAfterSaving() {
        tab("Log")
        let open = app.buttons["Drink"].firstMatch
        scrollClearOfTabBar(open).tap()

        let balance = app.descendants(matching: .any)[AccessibilityID.Capture.drinkBalance].firstMatch
        XCTAssertTrue(balance.waitForExistence(timeout: Self.timeout) && balance.isHittable)
        XCTAssertTrue(balance.label.contains("So far 0.75 L of 2.0 L"), balance.label)
        XCTAssertTrue(balance.label.contains("1.0 L after adding"), balance.label)
        XCTAssertTrue(balance.label.contains("1,000 ml left to reach the daily goal"), balance.label)

        let add = app.buttons["Add 250 ml"].firstMatch
        scrollTo(add)
        add.tap()
        eventually("The drink sheet did not close after saving") { !balance.exists }

        scrollClearOfTabBar(open).tap()
        eventually("The saved amount did not become part of the current balance") {
            balance.exists && balance.label.contains("So far 1.0 L of 2.0 L")
        }
        XCTAssertTrue(balance.label.contains("1.25 L after adding"), balance.label)
        XCTAssertTrue(balance.label.contains("750 ml left to reach the daily goal"), balance.label)
    }
}
