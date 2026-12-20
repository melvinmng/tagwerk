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
    func testAuditTaskEditor() throws { try auditEditor(audit) }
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
    func testAuditTaskEditorLargestTextAndDark() throws { try auditEditor(audit) }
}
