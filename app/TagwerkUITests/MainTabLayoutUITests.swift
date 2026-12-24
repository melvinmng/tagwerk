import XCTest

/// Inspect the real tab roots after switching tabs, including the toolbar and first interactive row.
final class MainTabLayoutUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let large = name.contains("LargestText") ? ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] : []
        return Self.morningClockArguments + large
    }

    private func inspectTabs(large: Bool) throws {
        let prefix = large ? "AX5/dark Tabs › " : "Tabs › "
        waitFor("Sprechstunde")
        for title in ["Aufgaben", "Erfassen", "Plugins", "Einstellungen"] {
            tab(title)
            let bar = app.navigationBars[title].firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: Self.timeout), "Missing navigation title")
            waitUntilScreenIsStable()
            let control: XCUIElement
            switch title {
            case "Aufgaben":
                control = large
                    ? app.buttons[AccessibilityID.Tasks.sourceFilter].firstMatch
                    : app.segmentedControls[AccessibilityID.Tasks.sourceFilter].buttons["Alle"].firstMatch
            case "Erfassen":
                control = app.buttons["Wochenrückblick"].firstMatch
            case "Plugins":
                control = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Wecker")).firstMatch
            default:
                control = adaptiveListSearchField
            }
            XCTAssertTrue(control.waitForExistence(timeout: Self.timeout))
            XCTAssertTrue(control.isHittable)
            XCTAssertGreaterThanOrEqual(control.frame.minX, 0)
            XCTAssertLessThanOrEqual(control.frame.maxX, app.frame.maxX)
            try Self.exportLayout(app, screen: prefix + title)
            if large && title == "Aufgaben" {
                XCTAssertGreaterThanOrEqual(control.frame.height, 43.5)
                control.tap()
                tapButton("Lokal")
                eventually("Selecting a source did not update the filter") { (control.value as? String) == "Lokal" }
                try Self.exportLayout(app, screen: prefix + "Aufgaben lokal")
            }
        }
        tab("Planen")
        XCTAssertTrue(app.buttons["Nächster Tag"].firstMatch.waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: prefix + "Planen")
        let now = onScreen(.any, label: "Jetzt, 09:30")
        XCTAssertTrue(now.isHittable, "The current time disappeared when returning to the plan")
        if !large {
            // Opening a different tab and returning must not leave the merge
            // actions on screen with the actual question behind the date bar.
            let controls = app.buttons["Nächster Tag"].firstMatch
            let top = controls.frame.maxY
            let window = app.frame
            let decisions = app.buttons.matching(NSPredicate(format: "label == %@", "Zusammenfassen"))
            func onScreen(_ frame: CGRect) -> Bool {
                window.contains(CGPoint(x: frame.midX, y: frame.midY))
            }
            for decision in decisions.allElementsBoundByIndex {
                let action = decision.frame
                guard onScreen(action), action.midY > top else { continue }
                let questions = app.descendants(matching: .any).matching(identifier: "plan.merge.question")
                XCTAssertTrue(questions.allElementsBoundByIndex.contains {
                    onScreen($0.frame) && $0.frame.minY >= top && $0.frame.maxY < action.minY
                }, "The calendar decision must be visible together with its question")
            }
        }
    }

    func testMainTabs() throws { try inspectTabs(large: false) }
    func testMainTabsLargestText() throws { try inspectTabs(large: true) }
}
