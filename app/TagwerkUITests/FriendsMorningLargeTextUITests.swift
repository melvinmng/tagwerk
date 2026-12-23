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
        XCTAssertTrue(undoButton.waitForExistence(timeout: Self.timeout) && undoButton.isHittable)
        XCTAssertLessThan(promptTitle.frame.maxY, undoButton.frame.minY)
        try audit("Kontakt festhalten (Rückfrage)")
        let save = app.buttons[AccessibilityID.Friends.contactSave].firstMatch
        let cancel = app.buttons[AccessibilityID.Friends.contactCancel].firstMatch

        // At AX5 a drag from the center starts on the "Wann" menu. Start in the form's trailing gutter so the list scrolls.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.56))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.28))
        for _ in 0..<8 {
            if save.exists && save.isHittable && cancel.exists && cancel.isHittable &&
                cancel.frame.maxY <= undoButton.frame.minY { break }
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            waitUntilScreenIsStable()
        }

        XCTAssertTrue(save.exists && save.isHittable, "The save button is not reachable by scrolling")
        XCTAssertTrue(cancel.exists && cancel.isHittable, "The cancel button is not reachable by scrolling")
        XCTAssertGreaterThanOrEqual(save.frame.height, 44)
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
        waitUntilScreenIsStable()
        XCTAssertLessThanOrEqual(cancel.frame.maxY, undoButton.frame.minY)
        try Self.exportLayout(app, screen: "AX5/dark Kontakt festhalten › Aktionen und Rückgängig")
        save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitUntilGone(promptTitle)
    }
}
