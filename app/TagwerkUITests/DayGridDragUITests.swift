import XCTest

/// Dragging into the hour grid of "Planen" up to the end of the day. A task dragged from "Ohne Uhrzeit" scrolls the grid on its own
/// while the finger rests near the lower edge; at the end of the grid the page must stay where it is (it used to jump to the top, up
/// to the deadlines), and the drop after the end of work (18:00) must land there. The clock is pinned to the morning, the working
/// hours of the demo data are 09:00–18:00, so the grid shows 08:00 to 19:00.
final class DayGridDragUITests: UITestCase {
    override var extraLaunchArguments: [String] { Self.morningClockArguments }

    private static let gripLabel = "Ins Raster ziehen"
    /// The label of an entry in the grid: title, then the time range ("Literatur sichten, 18:45–19:45").
    private static let blockLabelPattern = "[^,]+, \\d{2}:\\d{2}–\\d{2}:\\d{2}.*"

    /// How long the finger rests at the lower edge: the grid needs about two seconds for the way to its end (more on a loaded runner), the rest is spent at the end.
    private static let restAtTheEnd: TimeInterval = 12

    private var windowFrame: CGRect { app.windows.firstMatch.frame }

    /// The elements with this label that lie inside the window and can be hit (an element of the grid scrolled out of view can stay in the
    /// tree).
    private func onScreenElements(label: String) -> [XCUIElement] {
        let window = windowFrame
        return app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
            .filter { $0.exists && $0.isHittable && window.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
    }

    /// The labels of all entries in the grid (events and blocks), also of those the panel or the tab bar covers.
    private func entryLabels() -> Set<String> {
        Set(app.buttons.matching(NSPredicate(format: "label MATCHES %@", Self.blockLabelPattern)).allElementsBoundByIndex.map(\.label))
    }

    /// Whether the time range of the label ("Title, 18:45–19:45") starts at or after 18:00, the end of the working hours.
    private func startsAfterTheEndOfWork(_ label: String) -> Bool {
        guard let range = label.range(of: ", \\d{2}:\\d{2}–", options: .regularExpression) else { return false }
        let start = label[range].dropFirst(2).prefix(2)
        return (Int(start) ?? 0) >= 18
    }

    /// Opens the panel "Ohne Uhrzeit" when it is closed (its state is stored per scene, an earlier test can have left it open).
    private func openPanel() {
        if !onScreenElements(label: Self.gripLabel).isEmpty { return }
        let header = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ohne Uhrzeit")).allElementsBoundByIndex
            .first { $0.exists && $0.isHittable }
        XCTAssertNotNil(header, "The panel \"Ohne Uhrzeit\" is not on screen")
        header?.tap()
        eventually("The panel did not open") { !self.onScreenElements(label: Self.gripLabel).isEmpty }
    }

    /// A point in the window, `distance` pt above the tab bar: inside the strip at the lower edge of the grid in which a dragged
    /// task scrolls the grid on its own, and inside the grid at its end (the grid ends 80 pt above the bottom bar).
    private func pointAboveTheTabBar(by distance: CGFloat) -> XCUICoordinate {
        let tabBar = app.tabBars.firstMatch
        let bottom = tabBar.exists ? tabBar.frame.minY : windowFrame.maxY
        return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: windowFrame.midX, dy: bottom - distance))
    }

    /// The page has not jumped to the top: the heading of the grid ("Ablauf", below the deadlines and the summary) lies above the
    /// window, because the page is scrolled to the end of the grid (a heading that is on screen means the page is at its top part).
    /// The row of 18:00 is not asked for: after a drop the panel returns and covers the lower part of the grid.
    private func assertGridStaysAtTheEnd(_ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let window = windowFrame
        let headings = app.staticTexts.matching(NSPredicate(format: "label == %@", "Ablauf")).allElementsBoundByIndex
            .filter { $0.exists && window.minX <= $0.frame.midX && $0.frame.midX <= window.maxX }
        XCTAssertTrue(headings.allSatisfy { $0.frame.maxY < window.minY + 100 },
                      "\(context): the page jumped to the top, \"Ablauf\" is at \(headings.map(\.frame))", file: file, line: line)
    }

    /// The task from the panel is dragged down to the lower edge, rests there while the grid scrolls to its end, and is dropped after
    /// the end of work. Before the fix the page jumped to the top as soon as the grid had reached its end.
    func testTaskDraggedToTheEndOfTheDayLandsAfterWorkAndTheGridStays() throws {
        waitFor("Sprechstunde")
        waitUntilScreenIsStable()
        openPanel()
        let grips = onScreenElements(label: Self.gripLabel)
        guard let grip = grips.first else { return XCTFail("No grip \"\(Self.gripLabel)\" on screen") }
        let before = entryLabels()
        try Self.exportLayout(app, screen: "Planen › Ohne Uhrzeit › Ziehpunkte")

        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: pointAboveTheTabBar(by: 100), withVelocity: .slow, thenHoldForDuration: Self.restAtTheEnd)
        waitUntilScreenIsStable()

        assertGridStaysAtTheEnd("After the drop at the end of the day")
        let added = entryLabels().subtracting(before)
        XCTAssertEqual(added.count, 1, "The drop did not add exactly one entry: \(added)")
        let landed = added.first ?? ""
        XCTAssertTrue(startsAfterTheEndOfWork(landed), "The task did not land after the end of work (18:00): \(landed)")
    }

    func testHoldEmptyGridAndDragOpensNewEventOnRelease() {
        waitFor("Sprechstunde")
        waitUntilScreenIsStable()
        if !onScreenElements(label: Self.gripLabel).isEmpty {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ohne Uhrzeit")).firstMatch.tap()
            waitUntilScreenIsStable()
        }
        let panel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ohne Uhrzeit")).firstMatch
        for _ in 0..<12 {
            if let hour = onScreenElements(label: "14:00").first, hour.frame.midY < panel.frame.minY - 30 { break }
            dragPage(towardsTop: false, inUpperHalf: true)
            waitUntilScreenIsStable()
        }
        guard let hour = onScreenElements(label: "14:00").first else { return XCTFail("Missing hour line") }
        XCTAssertLessThan(hour.frame.midY, panel.frame.minY)
        let target = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: windowFrame.midX, dy: hour.frame.midY))
        let before = entryLabels()
        target.withOffset(CGVector(dx: 0, dy: -45)).press(forDuration: 0.8, thenDragTo: target)
        let cancel = waitForSystemEventEditor()
        for (identifier, time, time12) in [("start-date-picker-cell", "14:00", "2:00PM"), ("end-date-picker-cell", "15:00", "3:00PM")] {
            let controls = app.buttons.matching(identifier: identifier)
            XCTAssertTrue(controls.element(boundBy: 1).waitForExistence(timeout: Self.timeout))
            XCTAssertTrue(controls.element(boundBy: 0).isHittable)
            // EventKit uses the device clock format independently of the app language.
            let shown = controls.element(boundBy: 1).label.filter { !$0.isWhitespace }.uppercased()
            XCTAssertTrue(shown == time || shown == time12, "Expected \(time), got \(shown)")
        }
        cancel.tap()
        waitUntilScreenIsStable()
        XCTAssertEqual(entryLabels(), before)
    }

    /// Dropping just before tomorrow's 17:00 appointment must leave the two cards together on screen.
    /// Opening tomorrow at its first appointment (09:30) instead would lose the drop position.
    func testEventDraggedToTomorrowKeepsTheDestinationSlotInView() throws {
        waitFor("Sprechstunde")
        waitUntilScreenIsStable()
        if !onScreenElements(label: Self.gripLabel).isEmpty {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ohne Uhrzeit")).firstMatch.tap()
            waitUntilScreenIsStable()
        }
        for _ in 0..<12 where onScreenElements(label: "18:00").isEmpty {
            dragPage(towardsTop: false, inUpperHalf: true)
        }
        waitUntilScreenIsStable()
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sprechstunde, ")).firstMatch
        XCTAssertTrue(entry.isHittable)
        let hour = try XCTUnwrap(onScreenElements(label: "16:00").first)
        let targetY = hour.frame.midY + 32
        let edge = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: windowFrame.maxX - 10, dy: targetY))
        entry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: edge, withVelocity: .fast, thenHoldForDuration: 0.7)

        waitForDayCaption("Morgen")
        waitUntilScreenIsStable()
        let moved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sprechstunde, 16:00–17:00")).firstMatch
        let existing = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sport, 17:00–18:00")).firstMatch
        XCTAssertTrue(moved.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(existing.exists)
        XCTAssertEqual(moved.frame.midY, targetY, accuracy: 10, "The grid jumped away from the drop")
        XCTAssertEqual(existing.frame.minY, moved.frame.maxY, accuracy: 2)
        XCTAssertFalse(entryLabels().contains { $0.hasPrefix("Seminar, ") })
        try Self.exportLayout(app, screen: "Planen › Termin am Folgetag")
    }

    /// An existing series asks for a scope before any write. The destination must already be on screen
    /// while the question is open. Cancelling restores the original day and occurrence.
    func testDraggingARecurringEventLeftShowsTodayBeforeConfirmingAndRestoresTomorrowOnCancel() throws {
        waitFor("Sprechstunde")
        tapButton("Nächster Tag")
        waitForDayCaption("Morgen")
        waitUntilScreenIsStable()
        let sport = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sport, 17:00–18:00")).firstMatch
        guard revealInDayView(sport) else { return }
        let edge = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 10, dy: sport.frame.midY - 64))
        sport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: edge, withVelocity: .fast, thenHoldForDuration: 0.7)

        XCTAssertTrue(app.buttons["Nur diesen Termin"].waitForExistence(timeout: Self.timeout))
        let today = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sprechstunde, 15:00–16:00")).firstMatch
        XCTAssertTrue(today.exists, "The original day is still behind the series question")
        let preview = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sport, 16:00–17:00")).firstMatch
        XCTAssertTrue(preview.exists)
        XCTAssertEqual(today.frame.maxY, preview.frame.minY, accuracy: 2)
        try Self.exportLayout(app, screen: "Planen › Serientermin am Vortag")
        // In a popover the system replaces the cancel button with the area outside the choices.
        let dismiss = app.otherElements["PopoverDismissRegion"].firstMatch
        if dismiss.exists {
            dismiss.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.75)).tap()
        } else {
            tapButton("Abbrechen")
        }
        XCTAssertTrue(app.buttons["Nur diesen Termin"].waitForNonExistence(timeout: Self.timeout))
        waitForDayCaption("Morgen")
        XCTAssertTrue(sport.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(today.exists)
        XCTAssertFalse(preview.exists)
    }

    /// An entry of the grid that is already there is dragged down to the end of work. The grid does not scroll while an entry is held
    /// (scrolling is blocked), so the page is moved to the end of the grid first.
    func testBlockDraggedAfterWorkStaysInTheGrid() {
        waitFor("Sprechstunde")
        waitUntilScreenIsStable()
        let end = onScreenElements(label: "18:00")
        for _ in 0..<12 where onScreenElements(label: "18:00").isEmpty { dragPage(towardsTop: false, inUpperHalf: true) }
        waitUntilScreenIsStable()
        XCTAssertFalse(onScreenElements(label: "18:00").isEmpty, "The grid did not scroll to its end (before: \(end.map(\.frame)))")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sprechstunde, ")).allElementsBoundByIndex
            .first { $0.exists && $0.isHittable && self.windowFrame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        guard let entry else { return XCTFail("\"Sprechstunde\" (15:00–16:00) is not in sight at the end of the grid") }
        let hourLine = onScreenElements(label: "18:00").first?.frame.midY ?? 0

        // The entry follows the finger by the distance it moves: its middle (15:30) goes to the middle of the hour 18:00–19:00.
        let start = entry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let target = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: entry.frame.midX, dy: hourLine + 32))
        start.press(forDuration: 1.0, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 1.0)
        waitUntilScreenIsStable()

        assertGridStaysAtTheEnd("After dragging the entry")
        let moved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sprechstunde, ")).allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(moved.contains { startsAfterTheEndOfWork($0) }, "The entry did not move after the end of work: \(moved)")
    }
}
