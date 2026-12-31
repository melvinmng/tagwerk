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
        XCTAssertTrue(row("Jonas").fastWaitForExistence(timeout: Self.timeout))
        try audit("Freunde")
    }

    func testCircleFilterLargestTextAndDark() throws {
        openFriends()
        chooseCircle("Enge Freunde")
        XCTAssertGreaterThanOrEqual(circleFilter.frame.height, Self.minimumTapTarget)
        try audit("Freunde · Enge Freunde")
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
        let kind = app.buttons[AccessibilityID.Friends.contactKind].firstMatch
        XCTAssertTrue(kind.fastWaitForExistence(timeout: Self.timeout), "The large text layout must offer the full contact kind menu")
        XCTAssertGreaterThanOrEqual(kind.frame.height, Self.minimumTapTarget)
        try audit("Kontakt festhalten")
    }

    func testAuditImportSheetLargestTextAndDark() throws {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addFromContacts)
        XCTAssertTrue(app.buttons[AccessibilityID.Friends.importConfirm].fastWaitForExistence(timeout: Self.timeout))
        let circle = app.buttons[AccessibilityID.Friends.importCircle].firstMatch
        XCTAssertTrue(circle.isHittable)
        XCTAssertGreaterThan(circle.frame.height, 70, "The circle title and selected value must have separate lines at AX5")
        try audit("Personen übernehmen")
        let person = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Lea Hoffmann-Berg")).firstMatch
        scrollTo(person)
        try Self.exportLayout(app, screen: "AX5/dark Personen übernehmen › Namen")
    }

    func testAuditAddSheetLargestTextAndDark() throws {
        openFriends()
        openAddMenu(AccessibilityID.Friends.addWithoutContact)
        XCTAssertTrue(app.textFields[AccessibilityID.Friends.addGivenName].fastWaitForExistence(timeout: Self.timeout))
        try audit("Neue Person")
    }

    func testAuditFriendsSettingsLargestTextAndDark() throws {
        openFriendsSettings()
        try audit("Einstellungen › Freunde")
    }
}
