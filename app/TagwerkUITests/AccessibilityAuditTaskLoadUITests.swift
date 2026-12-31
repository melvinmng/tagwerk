import XCTest

/// Accessibility audit of the page Einstellungen › Tagesplaner (day planner S2) and of the task editor with the rating "Anspruch" (S3),
/// default size and light. The AX5/dark variant is in `AccessibilityAuditTaskLoadLargeTextUITests`.
class TaskLoadAuditCase: TaskLoadUITestCase {
    override var extraLaunchArguments: [String] { AuditAllowlist.fixedClockArguments }

    func auditSettingsPage(_ audit: (String) throws -> Void) throws {
        openDayPlannerSettings()
        waitUntilScreenIsStable()
        try audit("Einstellungen › Tagesplaner")
    }

    func auditEditor(_ audit: (String) throws -> Void) throws {
        openEditorOfNewLocalTask()
        let rating = app.descendants(matching: .any)[AccessibilityID.TaskLoad.row].firstMatch
        dragUntilClearOfBars(rating, towardsTopWhileAbsent: false, what: "Anspruch")
        waitUntilScreenIsStable()
        try audit("Aufgaben › Editor")
    }
}

final class AccessibilityAuditTaskLoadUITests: TaskLoadAuditCase {
    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    func testAuditDayPlannerSettings() throws { try auditSettingsPage(audit) }
    func testAuditTaskEditor() throws {
        try auditEditor { screen in
            try AuditAllowlist.audit(app, screen: screen, for: .all.subtracting(.dynamicType))
        }
    }

    /// The clipping audit alone took 14.8 s of the 15 s available in run 51552850810.
    /// Start Dynamic Type with the same task in a fresh editor, before any other font changes.
    func testAuditTaskEditorTypeSizes() throws {
        try auditEditor { screen in
            UITestCase.waitUntilAppAnswersQuickly(app, threshold: 0.25)
            try AuditAllowlist.audit(app, screen: screen, for: .dynamicType)
        }
        waitUntilScreenIsStable()
        XCTAssertEqual(app.textFields[AccessibilityID.Tasks.editorTitle].firstMatch.value as? String, taskTitle)
        XCTAssertTrue(option("none").isSelected)
    }
}

/// AX5 and dark mode: clipped text and contrast (the Dynamic Type check belongs to the default-size run). With these text sizes the
/// variety is a menu picker.
final class AccessibilityAuditTaskLoadLargeTextUITests: TaskLoadAuditCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + AuditAllowlist.fixedClockArguments
    }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: "AX5/dark " + screen, for: [.textClipped, .contrast])
    }

    func testAuditDayPlannerSettingsLargestTextAndDark() throws { try auditSettingsPage(audit) }
    func testAuditTaskEditorLargestTextAndDark() throws {
        try auditEditor(audit)
        let quarter = app.buttons[AccessibilityID.TaskLoad.estimate(15)].firstMatch
        dragUntilClearOfBars(quarter, towardsTopWhileAbsent: true, what: "Quarter-hour preset")
        let half = app.buttons[AccessibilityID.TaskLoad.estimate(30)].firstMatch
        XCTAssertTrue(half.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(quarter.frame.height, half.frame.height, accuracy: 1, "The unit should stay next to the number")
        XCTAssertFalse(quarter.frame.intersects(half.frame))
        let none = app.buttons[AccessibilityID.TaskLoad.estimate(nil)].firstMatch
        guard none.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing empty estimate") }
        XCTAssertFalse(none.frame.intersects(quarter.frame))
        if app.frame.width >= 390 {
            XCTAssertEqual(none.frame.minY, quarter.frame.minY, accuracy: 1)
        }
        try audit("Aufgaben › Aufwand")
        // The accessibility pass can restore the editor to the previous rating row.
        dragUntilClearOfBars(quarter, towardsTopWhileAbsent: true, what: "Quarter-hour preset after audit")
        waitUntilScreenIsStable()
        XCTAssertTrue(isClearOfBars(quarter))
        quarter.tap()
        eventually("The estimate was not applied") { quarter.isSelected }
        XCTAssertFalse(none.isSelected)
        try Self.exportLayout(app, screen: "AX5/dark Aufgaben › Aufwand gewählt")

        for minutes in [45, 90] {
            let preset = app.buttons[AccessibilityID.TaskLoad.estimate(minutes)].firstMatch
            dragUntilClearOfBars(preset, towardsTopWhileAbsent: false, what: "\(minutes)-minute preset")
            XCTAssertEqual(preset.label, "\(minutes) Minuten")
            preset.tap()
            eventually("The \(minutes)-minute estimate was not applied") { preset.isSelected }
        }
    }
}
