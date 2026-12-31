import XCTest

final class FriendNameUITests: FriendsUITestCase {
    func testRenameManualFriendAndFindNewName() {
        openFriends()
        openFriend("Jonas")
        tapButton(AccessibilityID.Friends.detailRename)
        let given = app.textFields[AccessibilityID.Friends.renameGivenName]
        let family = app.textFields[AccessibilityID.Friends.renameFamilyName]
        let save = app.buttons[AccessibilityID.Friends.renameSave]
        XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(given.value as? String, "Jonas")
        XCTAssertEqual(family.value as? String, "Weber")
        XCTAssertFalse(save.isEnabled)

        replaceText(of: given, with: "")
        replaceText(of: family, with: "")
        eventually("An empty name must disable saving") { !save.isEnabled }
        family.typeText("Winter")
        eventually("A last name alone must enable saving") { save.isEnabled }
        tapButton(AccessibilityID.Friends.renameCancel)
        waitUntilGone(save)
        XCTAssertTrue(app.navigationBars["Jonas Weber"].fastWaitForExistence(timeout: Self.timeout))

        tapButton(AccessibilityID.Friends.detailRename)
        XCTAssertTrue(given.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(given.value as? String, "Jonas")
        XCTAssertEqual(family.value as? String, "Weber")
        replaceText(of: given, with: "Jona")
        replaceText(of: family, with: "Winter")
        save.tap()
        waitUntilGone(save)
        XCTAssertTrue(app.navigationBars["Jona Winter"].fastWaitForExistence(timeout: Self.timeout))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row("Jona").fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(row("Jonas").exists)
        let search = adaptiveListSearchField
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("weber")
        waitUntilGone(row("Jona"))
        replaceText(of: search, with: "winter")
        XCTAssertTrue(row("Jona").fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(row("Jona").label.hasPrefix("Jona Winter"))
    }

    func testImportedFriendKeepsContactRefresh() {
        openFriends()
        openFriend("Lea")
        XCTAssertFalse(app.buttons[AccessibilityID.Friends.detailRename].exists)
        let refresh = app.buttons[AccessibilityID.Friends.detailRefresh]
        scrollTo(refresh)
        XCTAssertTrue(refresh.isEnabled)
    }
}
