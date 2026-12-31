import XCTest

final class GoalPlanHistoryUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestScreen", "settings.capture", "-TagwerkUITestGoalHistory"]
    }

    func testEarlierPlanRequiresConfirmationToChangeCurrentGoals() {
        openMoreGoals()
        assertTargetWeight(isOn: false)
        openEarlierPlan()
        let earlierScreen = app.navigationBars["Früherer Zielstand"]
        earlierScreen.buttons.firstMatch.tap()
        reopenMoreGoals()
        assertTargetWeight(isOn: false)

        openEarlierPlan()
        let offValue = app.descendants(matching: .any).matching(
            NSPredicate(format: "(label CONTAINS %@ AND label CONTAINS %@) OR (label == %@ AND value == %@)",
                        "Eiweiß", "Aus", "Eiweiß", "Aus")
        ).firstMatch
        scrollTo(offValue)
        openConfirmation().buttons["Abbrechen"].tap()
        XCTAssertTrue(earlierScreen.fastWaitForExistence(timeout: Self.timeout))
        earlierScreen.buttons.firstMatch.tap()
        reopenMoreGoals()
        assertTargetWeight(isOn: false)

        openEarlierPlan()
        openConfirmation().buttons["Ab heute übernehmen"].tap()
        reopenMoreGoals()
        assertTargetWeight(isOn: true)
    }

    private func openMoreGoals() {
        XCTAssertTrue(app.navigationBars["Erfassen"].fastWaitForExistence(timeout: Self.timeout))
        let link = app.buttons["Weitere Ziele und frühere Stände"].firstMatch
        scrollTo(link)
        link.tap()
        XCTAssertTrue(app.navigationBars["Weitere Ziele"].fastWaitForExistence(timeout: Self.timeout))
    }

    private func reopenMoreGoals() {
        let moreGoals = app.navigationBars["Weitere Ziele"]
        XCTAssertTrue(moreGoals.fastWaitForExistence(timeout: Self.timeout))
        moreGoals.buttons.firstMatch.tap()
        openMoreGoals()
    }

    private func openEarlierPlan() {
        let link = app.buttons[AccessibilityID.Capture.earlierGoalPlan].firstMatch
        scrollTo(link)
        link.tap()
        XCTAssertTrue(app.navigationBars["Früherer Zielstand"].fastWaitForExistence(timeout: Self.timeout))
    }

    private func assertTargetWeight(isOn: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.switches["targetWeightEnabled"].firstMatch
        scrollTo(toggle, file: file, line: line)
        XCTAssertEqual(toggle.value as? String, isOn ? "1" : "0", file: file, line: line)
    }

    private func openConfirmation() -> XCUIElement {
        let reuse = app.buttons["Ab heute übernehmen"].firstMatch
        scrollTo(reuse)
        reuse.tap()
        let alert = app.alerts["Zielstand übernehmen?"]
        XCTAssertTrue(alert.fastWaitForExistence(timeout: Self.timeout))
        return alert
    }
}
