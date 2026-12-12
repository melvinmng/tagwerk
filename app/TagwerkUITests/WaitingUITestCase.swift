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
        scrollTo(waitingHeader, maxSwipes: 16, file: file, line: line)
        let coordinate = scrollClearOfTabBar(waitingHeader, maxSwipes: 16, file: file, line: line)
        guard (waitingHeader.value as? String) == "eingeklappt" else { return }
        coordinate.tap()
        eventually("The section \"Warte auf\" did not open", file: file, line: line) {
            (waitingHeader.value as? String) == "aufgeklappt"
        }
    }
}
