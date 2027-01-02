import XCTest

/// Inspect the real tab roots after switching tabs, including the toolbar and first interactive row.
final class MainTabLayoutUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let large = name.contains("LargestText") ? ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] : []
        let language = name.contains("English") ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"] : []
        return Self.morningClockArguments + large + language
    }

    private func inspectTabs(large: Bool) throws {
        let prefix = large ? "AX5/dark Tabs › " : "Tabs › "
        waitFor("Sprechstunde")
        for title in ["Aufgaben", "Erfassen", "Plugins", "Einstellungen"] {
            tab(title)
            let bar = app.navigationBars[title].firstMatch
            XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout), "Missing navigation title")
            waitUntilScreenIsStable()
            // A navigation bar can retain its accessibility name while the large title is covered.
            // Check the actual title alongside the controls, including at the largest text size.
            let heading = bar.staticTexts[title].firstMatch
            XCTAssertTrue(heading.fastWaitForExistence(timeout: Self.timeout), "Missing title text for \(title)")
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
            XCTAssertTrue(control.fastWaitForExistence(timeout: Self.timeout))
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
                try inspectSelection(large: large, english: false, prefix: prefix, bar: bar)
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
        XCTAssertTrue(app.buttons["Nächster Tag"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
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

    private func inspectSelection(large: Bool, english: Bool, prefix: String, bar: XCUIElement) throws {
        let select = bar.buttons[english ? "Select" : "Auswählen"].firstMatch
        select.tap()
        let done = bar.buttons[english ? "Done" : "Fertig"].firstMatch
        let all = bar.buttons[english ? "All" : "Alle"].firstMatch
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(all.isHittable)
        let task = "Bericht überarbeiten"
        let row = app.descendants(matching: .any)[AccessibilityID.Tasks.row(task)].firstMatch
        let complete = app.descendants(matching: .any)[AccessibilityID.Tasks.completion(task)].firstMatch
        let count = app.staticTexts[AccessibilityID.Tasks.selectionSummary].firstMatch
        XCTAssertTrue(count.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(count.label.hasPrefix(english ? "0 selected" : "0 ausgewählt"), count.label)
        let bounds = { (bar.frame.maxY, count.frame.minY - 8) }
        guard reveal(complete, bounds: bounds) else { return }
        XCTAssertEqual(complete.label, english ? "Complete “Bericht überarbeiten”" : "„Bericht überarbeiten“ erledigen")
        XCTAssertGreaterThanOrEqual(complete.frame.width, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(complete.frame.height, Self.minimumTapTarget)
        XCTAssertLessThanOrEqual(complete.frame.maxX, app.frame.maxX)
        guard reveal(row, bounds: bounds) else { return }
        if large {
            XCTAssertLessThanOrEqual(row.frame.maxY, complete.frame.minY)
        } else {
            XCTAssertFalse(row.frame.intersects(complete.frame))
        }
        let actions = app.buttons[english ? "Actions" : "Aktionen"].firstMatch
        XCTAssertFalse(actions.exists)
        try Self.exportLayout(app, screen: prefix + "Aufgaben auswählen")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        eventually("Tapping the title should select the task and reveal its actions") {
            count.label.hasPrefix(english ? "1 selected" : "1 ausgewählt") && actions.exists && actions.isHittable
        }
        XCTAssertFalse(app.buttons[english ? "Undo" : "Rückgängig"].firstMatch.exists)
        try Self.exportLayout(app, screen: prefix + "Eine Aufgabe ausgewählt")
        all.tap()
        eventually("The bulk selection must contain several tasks") {
            (Int(count.label.split(separator: " ").first ?? "") ?? 0) > 1
        }
        try Self.exportLayout(app, screen: prefix + "Mehrere Aufgaben ausgewählt")
        done.tap()
        XCTAssertTrue(select.fastWaitForExistence(timeout: Self.timeout))
    }

    func testEnglishSelectionAtLargestText() throws {
        tab("Tasks")
        try inspectSelection(large: true, english: true, prefix: "AX5 English ", bar: app.navigationBars["Tasks"].firstMatch)
    }

    func testMainTabs() throws { try inspectTabs(large: false) }
    func testMainTabsLargestText() throws { try inspectTabs(large: true) }
}
