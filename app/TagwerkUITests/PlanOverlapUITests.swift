import XCTest

/// Overlapping entries in the hour grid (BF1c): with large text the columns would be too narrow, so the entries become
/// one block. `-TagwerkDemoOverlap` adds consecutive groups at 13:30–14:30 and 14:30–14:45.
///
/// The decision by text size and width (collapse at the largest size, side by side at the standard size) is asked in
/// `GridCollapseLayoutTests` without an app launch. This is the one case that runs in the real grid, nightly only
/// (`nightly-only.txt`): the block, its VoiceOver label, the list behind it and the way from the list to an entry.
final class PlanOverlapUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkDemoOverlap", "-TagwerkUITestTextSize", "accessibility5"] + Self.morningClockArguments
    }

    private let titles = ["Projektbesprechung", "Zahnarzt Kontrolle", "Anruf Steuerberater"]

    private func button(startingWith prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// Scrolls the page up until the element can be tapped. The drag starts in the hour label column at the left edge, where
    /// no entry can take the touch (a swipe from the middle of the screen can start on an entry and then does not scroll).
    private func reveal(_ element: XCUIElement, maxDrags: Int = 26, file: StaticString = #filePath, line: UInt = #line) {
        waitUntilScreenIsStable()
        for _ in 0..<maxDrags {
            guard element.exists else { dragPage(towardsTop: false, inUpperHalf: true); continue }
            let frame = element.frame
            let middle = app.frame.height * 0.40
            if element.isHittable && abs(frame.midY - middle) < 40 { return }
            let delta = min(220, max(-220, middle - frame.midY))
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.49))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: delta)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
            waitUntilScreenIsStable()
        }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) is not reachable by scrolling", file: file, line: line)
    }

    func testOverlappingEntriesCollapseAtLargeText() throws {
        waitFor("Sprechstunde")
        // The demo seminar (twice) and the deadline overlap in the morning as well, so the block is found by its titles.
        let block = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "3 Termine", titles[0])).firstMatch
        reveal(block)
        // The block names the entries for VoiceOver as well.
        for title in titles { XCTAssertTrue(block.label.contains(title), "The block does not name \(title): \(block.label)") }
        // None of the three is a block of its own.
        XCTAssertFalse(button(startingWith: "Zahnarzt Kontrolle, ").exists)
        let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "3 Termine", "Rücksprache")).firstMatch
        XCTAssertTrue(next.exists)
        XCTAssertLessThanOrEqual(block.frame.maxY, next.frame.minY + 1)
        XCTAssertEqual(block.frame.height, next.frame.height * 4, accuracy: 2)
        try Self.exportLayout(app, screen: "overlap-timeline-large")
        block.tap()
        XCTAssertTrue(app.staticTexts["Zum Verschieben den Eintrag öffnen."].waitForExistence(timeout: Self.timeout), "The list does not open")
        for title in titles {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.exists, "\(title) is not in the list")
        }
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "overlap-list-large")
        // A row closes the list and opens the entry (after the sheet has gone).
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Zahnarzt Kontrolle")).firstMatch.tap()
        waitUntilGone(app.staticTexts["Zum Verschieben den Eintrag öffnen."])
        XCTAssertTrue(app.textFields["Zahnarzt Kontrolle"].waitForExistence(timeout: Self.timeout)
                      || app.staticTexts["Zahnarzt Kontrolle"].waitForExistence(timeout: Self.timeout), "The entry does not open")
    }
}
