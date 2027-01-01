import XCTest

final class TrendDayCountsUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let clock = ["-TagwerkUITestNow", "2026-12-03T09:30"]
        if name.contains("English") {
            return clock + ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestTextSize", "accessibility3"]
        }
        return clock + ["-TagwerkUITestSparseLog"]
    }

    func testWaterOnlyDay() {
        tab("Erfassen")
        captureButton("330 Milliliter Wasser erfassen").tap()
        captureButton("Verlauf und Ziele").tap()
        XCTAssertTrue(app.navigationBars["Verlauf und Ziele"].fastWaitForExistence(timeout: Self.timeout))
        checkRow("Keine Kalorieneinträge", "0 Tage mit Eintrag")
        checkRow("Eiweiß", "0 Tage mit Eintrag")
        checkRow("Ballaststoffe", "0 Tage mit Eintrag")
        checkRow("Wasser", "1 Tag mit Eintrag")
    }

    func testEnglishCountsAtLargeText() {
        tab("Log")
        captureButton("Trends and goals").tap()
        XCTAssertTrue(app.navigationBars["Trends and goals"].fastWaitForExistence(timeout: Self.timeout))
        checkRow("Daily mean", "4 days with an entry")
        checkRow("Protein", "4 days with an entry")
        checkRow("Fiber", "0 days with an entry")
        checkRow("Water", "1 day with an entry")
    }

    /// The count must be part of the same accessibility element as the metric.
    private func checkRow(_ metric: String, _ count: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", metric, count)
        let row = app.descendants(matching: .any).matching(predicate).firstMatch
        scrollTo(row, file: file, line: line)
    }
}
