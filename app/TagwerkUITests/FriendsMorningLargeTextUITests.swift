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
        XCTAssertTrue(promptTitle.fastWaitForExistence(timeout: Self.timeout), "The question after ticking off the task did not open")
        XCTAssertTrue(undoButton.fastWaitForExistence(timeout: Self.timeout) && undoButton.isHittable)
        XCTAssertLessThan(promptTitle.frame.maxY, undoButton.frame.minY)
        try audit("Kontakt festhalten (Rückfrage)")
        let save = app.buttons[AccessibilityID.Friends.contactSave].firstMatch
        let cancel = app.buttons[AccessibilityID.Friends.contactCancel].firstMatch

        // Measure the visible form, including the text of the confirmation above the undo button.
        let form = app.collectionViews[AccessibilityID.Friends.contactForm].firstMatch
        XCTAssertTrue(form.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertLessThan(form.frame.maxY, undoButton.frame.minY)
        let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.84))
        let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.32))
        for _ in 0..<8 {
            if save.exists && save.isHittable && cancel.exists && cancel.isHittable &&
                cancel.frame.maxY <= form.frame.maxY { break }
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            waitUntilScreenIsStable()
        }

        XCTAssertTrue(save.exists && save.isHittable, "The save button is not reachable by scrolling")
        XCTAssertTrue(cancel.exists && cancel.isHittable, "The cancel button is not reachable by scrolling")
        XCTAssertGreaterThanOrEqual(save.frame.height, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(cancel.frame.height, Self.minimumTapTarget)
        waitUntilScreenIsStable()
        XCTAssertGreaterThanOrEqual(save.frame.minY, form.frame.minY)
        XCTAssertLessThanOrEqual(cancel.frame.maxY, form.frame.maxY)
        XCTAssertLessThanOrEqual(cancel.frame.maxY, undoButton.frame.minY)
        try Self.exportLayout(app, screen: "AX5/dark Kontakt festhalten › Aktionen und Rückgängig")
        save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitUntilGone(promptTitle)
    }
}
