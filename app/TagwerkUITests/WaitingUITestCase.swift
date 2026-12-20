import XCTest

/// Shared steps of the "Warte auf" UI tests (#451). The tests are split over several classes so the shards of the UI test job can
/// balance them (`ui-test-durations.txt`); every audit is one test with a fresh start and the fixed clock.
///
/// The demo data holds six local tasks with a waiting mark and two marks whose task is gone (`-TagwerkUITestWaiting`, see
/// `DemoData.seedWaiting`). The tests check identifiers and the beginning of texts, never a date. The advice card stays off (no
/// `-TagwerkUITestAdvice`), so the head of the list does not move.
@MainActor
class WaitingUITestCase: UITestCase {
    /// The audits run with the fixed clock, like the other audit classes.
    var auditLaunchArguments: [String] { name.contains("Audit") ? AuditAllowlist.fixedClockArguments : [] }

    /// The marks of the demo data. A test of the state without marks ("Empty" in its name) starts without them.
    var waitingArguments: [String] { name.contains("Empty") ? [] : ["-TagwerkUITestWaiting"] }

    override var extraLaunchArguments: [String] { waitingArguments + auditLaunchArguments }

    /// The head of the section "Warte auf" at the end of the task list: a button whose value is "eingeklappt" or "aufgeklappt".
    var waitingHeader: XCUIElement { app.buttons[AccessibilityID.Waiting.header].firstMatch }

    /// A task row of the list, by title.
    func row(_ title: String) -> XCUIElement { app.descendants(matching: .any)[AccessibilityID.Tasks.row(title)].firstMatch }

    /// The tab "Aufgaben".
    func openTasks(file: StaticString = #filePath, line: UInt = #line) {
        tab("Aufgaben", file: file, line: line)
    }

    /// Opens the section "Warte auf" when it is closed. The head lies at the end of the list, so it is brought above the tab bar
    /// first; a tap behind the bar would hit the bar.
    func expandWaiting(file: StaticString = #filePath, line: UInt = #line) {
        let undoButton = app.buttons["Rückgängig"].firstMatch
        let tabBar = app.tabBars.firstMatch
        func headerIsReachable() -> Bool {
            let lowerEdge = undoButton.exists ? undoButton.frame.minY - 32 : tabBar.frame.minY
            return waitingHeader.exists && waitingHeader.isHittable && waitingHeader.frame.midY < lowerEdge
        }
        for _ in 0..<40 {
            if headerIsReachable() {
                waitUntilScreenIsStable()
                if headerIsReachable() { break }
            }
            dragPage(towardsTop: false, inUpperHalf: true)
        }
        XCTAssertTrue(headerIsReachable(),
                      "The waiting section header is covered", file: file, line: line)
        guard (waitingHeader.value as? String) == "eingeklappt" else { return }
        // Use the point checked above. A synthesized tap can auto-scroll the row behind the undo capsule.
        waitingHeader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        eventually("The section \"Warte auf\" did not open", file: file, line: line) {
            (waitingHeader.value as? String) == "aufgeklappt"
        }
    }

    /// A button of the open long-press menu. The menu of a row is taller than the screen: the section "Warte auf" lies below the
    /// planning and due-date sections, so the entry is reached by scrolling the menu (as `UndoCapsuleUITests` does for "Erledigt").
    func menuButton(_ label: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        let entries = app.buttons.matching(NSPredicate(format: "label == %@", label))
        for _ in 0..<8 {
            if let entry = entries.allElementsBoundByIndex.first(where: { $0.exists && $0.frame.width > 100 && $0.isHittable }) {
                return entry
            }
            let menu = app.collectionViews.containing(NSPredicate(format: "label == %@", label)).firstMatch
            guard menu.exists,
                  let lowest = menu.buttons.allElementsBoundByIndex.filter({ $0.exists && $0.isHittable }).max(by: { $0.frame.midY < $1.frame.midY })
            else {
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                continue
            }
            let distance = min(250, lowest.frame.midY - menu.frame.minY - 20)
            guard distance > 40 else { break }
            let start = lowest.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)))
        }
        XCTFail("The menu entry \"\(label)\" could not be scrolled into reach", file: file, line: line)
        return entries.firstMatch
    }

    /// Bring the control inside the form's visible area before tapping. SwiftUI can report the row as hittable while
    /// the trailing control is still below the visible edge.
    func turnWaitingSwitchOn(file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.switches[AccessibilityID.Waiting.editorToggle].firstMatch
        dragUntilClearOfBars(toggle, towardsTopWhileAbsent: false, what: "The waiting switch", file: file, line: line)
        waitUntilScreenIsStable(file: file, line: line)
        guard isClearOfBars(toggle) else { return }
        let control = toggle.descendants(matching: .switch).firstMatch
        // The switch's off thumb is on the leading side of the control. On a busy runner
        // a tap just after scrolling can be lost, so retry once only if the value stays off.
        for attempt in 1...2 where (toggle.value as? String) == "0" {
            if control.exists && control.isHittable {
                control.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
            } else {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
            }
            let switchedOn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: toggle)
            if XCTWaiter.wait(for: [switchedOn], timeout: attempt == 1 ? 3 : Self.timeout) == .completed { break }
            print("The tap on the waiting switch changed nothing (attempt \(attempt) of 2)")
            waitUntilScreenIsStable(file: file, line: line)
        }
        guard (toggle.value as? String) == "1" else {
            XCTFail("The switch did not turn on", file: file, line: line)
            return
        }
        let person = app.textFields[AccessibilityID.Waiting.sheetPerson].firstMatch
        scrollTo(person, maxSwipes: 6, file: file, line: line)
    }

    func positionWaitingEditorForAudit() {
        let toggle = app.switches[AccessibilityID.Waiting.editorToggle].firstMatch
        let person = app.textFields[AccessibilityID.Waiting.sheetPerson].firstMatch
        // A short editor can reach the end of the form before the switch gets to the navigation bar.
        // Move the switch higher only when the name field needs the extra room.
        waitUntilScreenIsStable()
        let gap = toggle.frame.minY - app.navigationBars.firstMatch.frame.maxY
        if gap > 32 { dragPageSlowly(by: 16 - gap) }
        waitUntilScreenIsStable()
        XCTAssertTrue(isClearOfBars(toggle), "The waiting switch must be visible for the audit")
        XCTAssertTrue(isClearOfBars(person), "The waiting fields must be visible for the audit")
    }
}
