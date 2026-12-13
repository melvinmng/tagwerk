import XCTest

/// The morning start with the suggestion, and the question after ticking off the task of a friend, in the largest text size (AX5) and
/// dark mode: clipped text and contrast. One audit per screen with a fresh start. Nightly only (`nightly-only.txt`).
final class FriendsMorningLargeTextUITests: FriendsMorningTestCase {
    override var extraLaunchArguments: [String] {
        friendsArguments + ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + AuditAllowlist.fixedClockArguments
    }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: "AX5/dark " + screen, for: [.textClipped, .contrast])
    }

    func testAuditMorningSuggestionLargestTextAndDark() throws {
        openMorningSheet()
        scrollToSuggestion()
        scrollPageClearOfBarEdges()
        try audit("Tagesstart (Freunde)")
    }

    func testAuditContactPromptLargestTextAndDark() throws {
        adoptSuggestionAndClose()
        completeTask(for: "Jonas")
        XCTAssertTrue(promptTitle.waitForExistence(timeout: Self.timeout), "The question after ticking off the task did not open")
        try audit("Kontakt festhalten (Rückfrage)")
        let save = app.buttons[AccessibilityID.Friends.contactSave].firstMatch
        let cancel = app.buttons[AccessibilityID.Friends.contactCancel].firstMatch
        scrollTo(save)
        XCTAssertGreaterThanOrEqual(save.frame.height, 44)
        scrollTo(cancel)
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
    }
}
