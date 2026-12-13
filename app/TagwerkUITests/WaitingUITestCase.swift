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
        let lowerEdge = undoButton.exists ? undoButton.frame.minY - 12 : tabBar.frame.minY
        for _ in 0..<16 where !(waitingHeader.exists && waitingHeader.isHittable && waitingHeader.frame.midY < lowerEdge) {
            dragPage(towardsTop: false, inUpperHalf: true)
        }
        XCTAssertTrue(waitingHeader.exists && waitingHeader.isHittable && waitingHeader.frame.midY < lowerEdge,
                      "The waiting section header is covered", file: file, line: line)
        guard (waitingHeader.value as? String) == "eingeklappt" else { return }
        waitingHeader.tap()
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

    /// The switch "Wartet" of the editor. The element spans the row; only the switch at its trailing edge toggles.
    func turnWaitingSwitchOn(file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.switches[AccessibilityID.Waiting.editorToggle].firstMatch
        for _ in 0..<14 where !(toggle.exists && toggle.isHittable) { dragPage(towardsTop: false) }
        XCTAssertTrue(toggle.exists && toggle.isHittable, "The switch \"Wartet\" is not reachable", file: file, line: line)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(app.textFields[AccessibilityID.Waiting.sheetPerson].waitForExistence(timeout: Self.timeout),
                      "The switch did not open the fields of the mark", file: file, line: line)
    }
}
