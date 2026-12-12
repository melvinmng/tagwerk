import XCTest

/// Accessibility audit of the page Einstellungen › Tagesplaner (day planner S2), default size and light. The AX5/dark variant is in
/// `AccessibilityAuditTaskLoadLargeTextUITests`. The task editor as a whole is not audited yet: its fields outside the rating show findings
/// that no entry of `AuditAllowlist` covers (run 49025211331), so the editor audit belongs to the strand that audits that screen.
class TaskLoadAuditCase: TaskLoadUITestCase {
    override var extraLaunchArguments: [String] { AuditAllowlist.fixedClockArguments }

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

    func testAuditDayPlannerSettings() throws { try auditSettingsPage(audit) }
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
}
