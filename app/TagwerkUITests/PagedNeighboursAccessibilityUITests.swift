import XCTest

/// The neighbour pages of `PagedContainer` (previous and next day, week, review week) are built beside the screen so a drag finds them
/// ready. Their accessibility elements must not stay in the tree: VoiceOver and the accessibility audits would walk through every page
/// twice more (measured on the day list: 432 elements in the tree, 195 of them beside the window), and tests would find same-named
/// controls that cannot be hit. `.accessibilityHidden(true)` alone does not remove them (see `PagedContainer.neighbour`). Elements without a label, value and identifier
/// (the empty containers of the scroll views) are not counted: they carry nothing to read or to find.
final class PagedNeighboursAccessibilityUITests: UITestCase {
    override var extraLaunchArguments: [String] { AuditAllowlist.fixedClockArguments }

    /// The elements of the tree that lie completely left or right of the window and carry a label, a value or an identifier. The
    /// launch marker of the UI test mode is not part of the app.
    private func namedElementsBesideTheWindow() throws -> [String] {
        let window = app.windows.firstMatch.frame
        var found: [String] = []
        func walk(_ node: any XCUIElementSnapshot) {
            let frame = node.frame
            let isBeside = frame.width > 0 && (frame.maxX <= window.minX + 1 || frame.minX >= window.maxX - 1)
            let hasName = !node.label.isEmpty || !node.identifier.isEmpty || node.value.map { !String(describing: $0).isEmpty } == true
            if isBeside, hasName, node.identifier != AccessibilityID.App.demoReady {
                found.append("type \(node.elementType.rawValue) label \"\(node.label)\" id \"\(node.identifier)\" @\(Int(frame.minX)),\(Int(frame.minY))")
            }
            node.children.forEach(walk)
        }
        walk(try app.snapshot())
        return found
    }

    private func assertNoNeighbourElements(_ screen: String, file: StaticString = #filePath, line: UInt = #line) throws {
        waitUntilScreenIsStable(file: file, line: line)
        let named = try namedElementsBesideTheWindow()
        XCTAssertTrue(named.isEmpty, "\(screen): \(named.count) elements of the neighbour pages are in the accessibility tree, first: \(named.prefix(5))",
                      file: file, line: line)
    }

    func testDayGridAndPaging() throws {
        waitFor("Sprechstunde")
        try assertNoNeighbourElements("Planen (Tag, Raster)")
        // Paging still works: the swipe brings the next day, and its neighbours are out of the tree again.
        app.swipeLeft()
        waitForDayCaption("Morgen")
        try assertNoNeighbourElements("Planen (Tag, Raster), Morgen")
        app.swipeRight()
        waitForDayCaption("Heute")
        try assertNoNeighbourElements("Planen (Tag, Raster), Heute")
    }

    func testDayList() throws {
        waitFor("Sprechstunde")
        tapButton("Als Liste zeigen")
        waitFor("Ablauf")
        try assertNoNeighbourElements("Planen (Tag, Liste)")
    }

    func testWeekAndMonth() throws {
        waitFor("Sprechstunde")
        tapButton("Woche")
        try assertNoNeighbourElements("Planen (Woche)")
        tapButton("Monat")
        try assertNoNeighbourElements("Planen (Monat)")
    }

    func testCaptureAndWeekReview() throws {
        tab("Erfassen")
        waitFor("Wochenrückblick, Woche")
        try assertNoNeighbourElements("Erfassen")
        onScreen(label: "Wochenrückblick, Woche.*", matching: true).tap()
        XCTAssertTrue(app.navigationBars["Wochenrückblick"].waitForExistence(timeout: Self.timeout))
        try assertNoNeighbourElements("Wochenrückblick")
    }
}
