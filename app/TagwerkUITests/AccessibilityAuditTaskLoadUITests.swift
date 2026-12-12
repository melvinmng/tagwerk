import XCTest

/// Accessibility audit of the rating "Anspruch" in the task editor and of the page Einstellungen › Tagesplaner (day planner S2), each as
/// a test of its own with a fresh launch (default size, light). The AX5/dark variant is in `AccessibilityAuditTaskLoadLargeTextUITests`.
class TaskLoadAuditCase: TaskLoadUITestCase {
    override var extraLaunchArguments: [String] { AuditAllowlist.fixedClockArguments }

    func auditEditor(_ audit: (String) throws -> Void) throws {
        openEditorOfNewLocalTask()
        // The row is below the fold at the largest text size: scroll it fully into view before the audit.
        let row = app.descendants(matching: .any)[AccessibilityID.TaskLoad.row].firstMatch
        scrollTo(row)
        waitUntilScreenIsStable()
        try audit("Aufgabe bearbeiten (Anspruch)")
    }

    func auditSettingsPage(_ audit: (String) throws -> Void) throws {
        openDayPlannerSettings()
        waitUntilScreenIsStable()
        try audit("Einstellungen › Tagesplaner")
    }
}

final class AccessibilityAuditTaskLoadUITests: TaskLoadAuditCase {
    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: screen, for: .all)
    }

    func testAuditEditorRating() throws { try auditEditor(audit) }
    func testAuditDayPlannerSettings() throws { try auditSettingsPage(audit) }
}

/// AX5 and dark mode: clipped text and contrast (the Dynamic Type check belongs to the default-size run). With these text sizes the
/// choices of the rating are a menu and the variety is a menu picker.
final class AccessibilityAuditTaskLoadLargeTextUITests: TaskLoadAuditCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + AuditAllowlist.fixedClockArguments
    }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: "AX5/dark " + screen, for: [.textClipped, .contrast])
    }

    func testAuditEditorRatingLargestTextAndDark() throws { try auditEditor(audit) }
    func testAuditDayPlannerSettingsLargestTextAndDark() throws { try auditSettingsPage(audit) }
}
