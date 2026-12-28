import XCTest

/// Inspect the real tab roots after switching tabs, including the toolbar and first interactive row.
final class MainTabLayoutUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        if name.contains("PlanDayControls") {
            return ["-TagwerkUITestNow", "2026-12-28T09:30", "-TagwerkUITestDark",
                    "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        }
        let large = name.contains("LargestText") ? ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] : []
        return Self.morningClockArguments + large
    }

    func testPlanDayControls() throws {
        let next = app.buttons["Next day"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "Plan-en-current")
        next.tap()
        let today = app.buttons["Today"].firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "Plan-en-tomorrow")
        XCTAssertTrue(today.isHittable)
        today.tap()
        XCTAssertTrue(today.waitForNonExistence(timeout: Self.timeout))
    }

    private func inspectTabs(large: Bool) throws {
        let prefix = large ? "AX5/dark Tabs › " : "Tabs › "
        waitFor("Sprechstunde")
        for title in ["Aufgaben", "Erfassen", "Plugins", "Einstellungen"] {
            tab(title)
            let bar = app.navigationBars[title].firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: Self.timeout), "Missing navigation title")
            waitUntilScreenIsStable()
            // A navigation bar can retain its accessibility name while the large title is covered.
            // Check the actual title alongside the controls, including at the largest text size.
            let heading = bar.staticTexts[title].firstMatch
            XCTAssertTrue(heading.waitForExistence(timeout: Self.timeout), "Missing title text for \(title)")
            let titleFrame = heading.frame
            let actionFrame = bar.buttons.firstMatch.frame
            XCTAssertFalse(titleFrame.isEmpty)
            XCTAssertTrue(app.frame.contains(titleFrame))
            XCTAssertGreaterThanOrEqual(titleFrame.midY, actionFrame.minY)
            XCTAssertLessThanOrEqual(titleFrame.midY, actionFrame.maxY)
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
            if title == "Erfassen" {
                let assistant = bar.buttons["Assistent"].firstMatch
                XCTAssertTrue(assistant.isHittable)
                XCTAssertLessThanOrEqual(control.frame.maxX, assistant.frame.minX)
            }
            try Self.exportLayout(app, screen: prefix + title)
            if title == "Aufgaben" {
                for label in ["Auswählen", "Suchen", "Neue Aufgabe", "Assistent"] {
                    let action = bar.buttons[label].firstMatch
                    XCTAssertTrue(action.isHittable, "Task action not reachable: \(label)")
                    XCTAssertFalse(action.frame.intersects(titleFrame), "The title covers \(label)")
                }
                bar.buttons["Auswählen"].firstMatch.tap()
                let done = bar.buttons["Fertig"].firstMatch
                XCTAssertTrue(done.waitForExistence(timeout: Self.timeout))
                XCTAssertTrue(bar.buttons["Alle"].firstMatch.isHittable)
                let task = "Bericht überarbeiten"
                let row = app.descendants(matching: .any)[AccessibilityID.Tasks.row(task)].firstMatch
                let complete = app.descendants(matching: .any)[AccessibilityID.Tasks.completion(task)].firstMatch
                let count = app.staticTexts[AccessibilityID.Tasks.selectionSummary].firstMatch
                XCTAssertTrue(count.waitForExistence(timeout: Self.timeout))
                let footerTop = count.frame.minY - 8 // Top padding of the empty selection bar.
                // At AX5 the title can still be tappable after its top-aligned checkmark has scrolled behind the bar.
                guard reveal(row, bounds: { (bar.frame.maxY, footerTop) }) else { return }
                eventually("Selection and completion need distinct, reachable targets") {
                    row.exists && complete.exists && row.isHittable && complete.isHittable && row.frame.maxX <= complete.frame.minX
                }
                XCTAssertGreaterThanOrEqual(complete.frame.minY, bar.frame.maxY)
                XCTAssertLessThanOrEqual(complete.frame.maxY, footerTop)
                XCTAssertGreaterThanOrEqual(complete.frame.width, Self.minimumTapTarget)
                XCTAssertGreaterThanOrEqual(complete.frame.height, Self.minimumTapTarget)
                let actions = app.buttons["Aktionen"].firstMatch
                XCTAssertFalse(actions.exists)
                try Self.exportLayout(app, screen: prefix + "Aufgaben auswählen")
                row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                eventually("Tapping the title should select the task and reveal its actions") {
                    count.exists && count.label.hasPrefix("1 ausgewählt") && actions.exists && actions.isHittable
                }
                XCTAssertFalse(app.buttons["Rückgängig"].firstMatch.exists)
                try Self.exportLayout(app, screen: prefix + "Eine Aufgabe ausgewählt")
                done.tap()
                XCTAssertTrue(bar.buttons["Auswählen"].firstMatch.waitForExistence(timeout: Self.timeout))
            }
            if large && title == "Aufgaben" {
                if !control.exists || !control.isHittable || control.frame.minY < bar.frame.maxY {
                    dragPage(towardsTop: true, inUpperHalf: true)
                }
                XCTAssertTrue(control.isHittable)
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
