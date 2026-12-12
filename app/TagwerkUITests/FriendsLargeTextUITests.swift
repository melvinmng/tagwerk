import XCTest

/// The screens of the friends in the largest text size (AX5) and dark mode: clipped text and contrast (the Dynamic Type check is left
/// to the default-size audits in `FriendsUITests` and `FriendsManageUITests`). One audit per screen with a fresh start, as in
/// `ReminderDefaultsLargeTextUITests`. Nightly only (`nightly-only.txt`).
final class FriendsLargeTextUITests: FriendsUITestCase {
    override var extraLaunchArguments: [String] {
        friendsArguments + ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + AuditAllowlist.fixedClockArguments
    }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: "AX5/dark " + screen, for: [.textClipped, .contrast])
    }

    func testAuditFriendsListLargestTextAndDark() throws {
        openFriends()
        XCTAssertTrue(row("Jonas").waitForExistence(timeout: Self.timeout))
        try audit("Freunde")
    }

    func testAuditFriendPageLargestTextAndDark() throws {
        openFriends()
        openFriend("Jonas")
        try audit("Person")
    }

    func testAuditContactSheetLargestTextAndDark() throws {
        openFriends()
        openFriend("Jonas")
        openContactSheet()
        try audit("Kontakt festhalten")
    }

    func testAuditImportSheetLargestTextAndDark() throws {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addFromContacts)
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.importConfirm].waitForExistence(timeout: Self.timeout))
        try audit("Personen übernehmen")
    }

    func testAuditAddSheetLargestTextAndDark() throws {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addWithoutContact)
        XCTAssertTrue(app.textFields[AccessibilityID.Friends.addGivenName].waitForExistence(timeout: Self.timeout))
        try audit("Neue Person")
    }

    func testAuditFriendsSettingsLargestTextAndDark() throws {
        openFriendsSettings()
        try audit("Einstellungen › Freunde")
    }
}
