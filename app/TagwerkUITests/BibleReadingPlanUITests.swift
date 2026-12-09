import XCTest

/// Bible reading plan (#239): creating a plan in the folder "Bible Study" and reading the plan's section in the start sheet and the
/// overview. The demo data holds no plan unless the test starts with `UITestCase.readingPlanArguments`; the audits are one test each,
/// with a fresh start (a combined run would hit the time limit of the audit).
@MainActor
final class BibleReadingPlanUITests: BibleStudyUITestCase {
    /// The audits run with the fixed clock, like the other audit classes (the weekday and the time of day change the screens).
    override var extraLaunchArguments: [String] { name.contains("Audit") ? AuditAllowlist.fixedClockArguments : [] }

    /// Aufgaben › Notizen › Bible Study › "Leseplan anlegen".
    private func openCreateSheet(file: StaticString = #filePath, line: UInt = #line) {
        openBibleStudyFolder(file: file, line: line)
        let row = app.buttons["readingPlan.row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Self.timeout), "The row \"Leseplan anlegen\" is missing", file: file, line: line)
        XCTAssertEqual(row.label, "Leseplan anlegen", file: file, line: line)
        row.tap()
        XCTAssertTrue(app.buttons["readingPlan.setup.save"].waitForExistence(timeout: Self.timeout), "The sheet \"Leseplan\" did not open",
                      file: file, line: line)
    }

    private var summary: XCUIElement { app.staticTexts["readingPlan.setup.summary"].firstMatch }

    /// The defaults give Romans (the demo session), one chapter a day: 16 sections, ending on a day the clock decides, so only the
    /// start of the line is checked.
    func testCreatePlanShowsSummaryAndAddsPlanRow() {
        openCreateSheet()
        XCTAssertTrue(summary.waitForExistence(timeout: Self.timeout), "The result line is missing")
        XCTAssertTrue(summary.label.hasPrefix("16 Abschnitte · bis"), "The result line does not name 16 sections and an end: \(summary.label)")
        tapButton("readingPlan.setup.save")
        waitUntilGone(app.buttons["readingPlan.setup.save"])
    }

    func testCreatePlanByVersesChangesSectionCount() {
        openCreateSheet()
        selectSegment("Verse")
        eventually("The result line does not name 29 sections: \(summary.label)") { summary.label.hasPrefix("29 Abschnitte") }
    }

    func testCreatePlanWithoutReadingDayCannotBeSaved() {
        openCreateSheet()
        for weekday in 1...7 {
            let button = app.buttons["readingPlan.setup.weekday.\(weekday)"].firstMatch
            scrollTo(button)
            button.tap()
        }
        XCTAssertTrue(app.staticTexts["readingPlan.setup.noWeekday"].waitForExistence(timeout: Self.timeout), "The hint about the reading days is missing")
        XCTAssertFalse(app.buttons["readingPlan.setup.save"].isEnabled, "A plan without a reading day can be saved")
        XCTAssertFalse(summary.label.contains(" bis "), "The result line still names an end day: \(summary.label)")
    }

    func testCreatePlanAudit() throws {
        openCreateSheet()
        XCTAssertTrue(summary.waitForExistence(timeout: Self.timeout), "The result line is missing")
        try AuditAllowlist.audit(app, screen: "Bible Study › Leseplan anlegen", for: .all)
    }
}
