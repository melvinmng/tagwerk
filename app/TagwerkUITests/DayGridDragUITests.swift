import XCTest

/// Dragging into the hour grid of "Planen" up to the end of the day. A task dragged from "Ohne Uhrzeit" scrolls the grid on its own
/// while the finger rests near the lower edge; at the end of the grid the page must stay where it is (it used to jump to the top, up
/// to the deadlines), and the drop after the end of work (18:00) must land there. The clock is pinned to the morning, the working
/// hours of the demo data are 09:00–18:00, but the grid covers the entire day.
final class DayGridDragUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        // Tuesday, so the third column of the weekday strip is tomorrow.
        if name.contains("WeekdayColumn") { return ["-TagwerkUITestNow", "2026-12-15T09:30"] }
        return Self.morningClockArguments
    }

    private static let gripLabel = "Ins Raster ziehen"
    /// The label of an entry in the grid: title, then the time range ("Literatur sichten, 18:45–19:45").
    private static let blockLabelPattern = "[^,]+, \\d{2}:\\d{2}–\\d{2}:\\d{2}.*"

    /// How long the finger rests at the lower edge: the grid needs about two seconds for the way to its end (more on a loaded runner), the rest is spent at the end.
    private static let restAtTheEnd: TimeInterval = 12

    private var windowFrame: CGRect { app.windows.firstMatch.frame }
    private var panel: XCUIElement { app.buttons["planning.day.untimed"].firstMatch }
    private var appointment: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sprechstunde, ")).firstMatch
    }

    private func closePanel() {
        if !onScreenElements(label: Self.gripLabel).isEmpty {
            panel.tap()
            waitUntilScreenIsStable()
        }
    }

    /// Begin from a visible appointment with room above and below it. The destination hour
    /// is deliberately off screen, so only scrolling during the hold can reach it.
    private func prepareAppointment() {
        waitFor("Sprechstunde")
        waitUntilScreenIsStable()
        closePanel()
        let header = app.buttons["Nächster Tag"].firstMatch.frame.maxY
        let center = (header + panel.frame.minY) / 2
        let navigation = app.navigationBars.firstMatch
        let top = center - appointment.frame.height / 2 - (navigation.exists ? navigation.frame.maxY : 0)
        dragPage(toPlace: appointment, atTopBelowNavigationBar: top)
        XCTAssertTrue(appointment.isHittable)
        XCTAssertTrue(appointment.label.contains("15:00–16:00"))
    }

    private func moveAppointment(to point: CGPoint, hold: TimeInterval) {
        let target = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y))
        appointment.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: target, withVelocity: .default, thenHoldForDuration: hold)
        waitUntilScreenIsStable()
    }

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
        closePanel()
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
        for (identifier, time, time12) in [("start-date-picker-cell", "14:00", "2:00PM"), ("end-date-picker-cell", "15:00", "3:00PM")] {
            let controls = app.buttons.matching(identifier: identifier)
            XCTAssertTrue(controls.element(boundBy: 1).waitForExistence(timeout: Self.timeout))
            XCTAssertTrue(controls.element(boundBy: 0).isHittable)
            // EventKit uses the device clock format independently of the app language.
            let shown = controls.element(boundBy: 1).label.filter { !$0.isWhitespace }.uppercased()
            XCTAssertTrue(shown == time || shown == time12, "Expected \(time), got \(shown)")
        }
        app.buttons["cancel-button"].tap()
        waitUntilScreenIsStable()
        XCTAssertEqual(entryLabels(), before)
    }

    /// The hour labels remain one hour apart at the original scale, including after work.
    func testFullDayGridKeepsHourlyScale() {
        waitFor("Sprechstunde")
        waitUntilScreenIsStable()
        closePanel()
        for _ in 0..<18 where onScreenElements(label: "00:00").isEmpty { dragPage(towardsTop: true) }
        waitUntilScreenIsStable()
        guard let midnight = onScreenElements(label: "00:00").first,
              let one = onScreenElements(label: "01:00").first else { return XCTFail("Missing early hours") }
        XCTAssertEqual(one.frame.midY - midnight.frame.midY, 64, accuracy: 1)
        for _ in 0..<24 where onScreenElements(label: "23:00").isEmpty { dragPage(towardsTop: false, inUpperHalf: true) }
        waitUntilScreenIsStable()
        guard let last = onScreenElements(label: "23:00").first,
              let previous = onScreenElements(label: "22:00").first else { return XCTFail("Missing late hours") }
        XCTAssertEqual(last.frame.midY - previous.frame.midY, 64, accuracy: 1)
    }

    func testHeldAppointmentScrollsTo23AndSurvivesADayChange() throws {
        prepareAppointment()
        XCTAssertTrue(onScreenElements(label: "23:00").isEmpty)
        // At the scroll limit the card's centre sits half an hour above midnight.
        moveAppointment(to: CGPoint(x: appointment.frame.midX, y: panel.frame.minY - 32), hold: Self.restAtTheEnd)
        waitForDayCaption("Heute")
        let moved = onScreen(label: "Sprechstunde, 23:00–00:00.*", matching: true)
        let hour = onScreen(.staticText, label: "23:00")
        XCTAssertEqual(moved.frame.minY, hour.frame.midY, accuracy: 2)
        XCTAssertLessThanOrEqual(moved.frame.maxY, panel.frame.minY + 1)
        try Self.exportLayout(app, screen: "Planen › Sprechstunde um 23 Uhr")

        // A pending preview alone cannot survive the round trip through another day.
        tapButton("Nächster Tag")
        waitForDayCaption("Morgen")
        tapButton("Heute")
        waitForDayCaption("Heute")
        waitUntilScreenIsStable()
        for _ in 0..<12 where !appointment.isHittable { dragPage(towardsTop: false, inUpperHalf: true) }
        _ = onScreen(label: "Sprechstunde, 23:00–00:00.*", matching: true)
    }

    func testLongAppointmentCanStartAt23AndContinueTomorrow() throws {
        waitFor("Sprechstunde")
        waitUntilScreenIsStable()
        closePanel()
        let seminar = onScreen(label: "Seminar, 10:00–12:30.*", matching: true)
        // Pick it up half an hour from the start, then rest half an hour above midnight.
        let start = seminar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let end = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: seminar.frame.midX, dy: panel.frame.minY - 32))
        start.press(forDuration: 0.8, thenDragTo: end, withVelocity: .default, thenHoldForDuration: Self.restAtTheEnd)
        waitUntilScreenIsStable()
        waitForDayCaption("Heute")
        let moved = onScreen(label: "Seminar, 23:00–01:30.*", matching: true)
        XCTAssertEqual(moved.frame.minY, onScreen(.staticText, label: "23:00").frame.midY, accuracy: 2)
        try Self.exportLayout(app, screen: "Planen › Seminar über Mitternacht")
        tapButton("Nächster Tag")
        waitForDayCaption("Morgen")
        for _ in 0..<18 where onScreenElements(label: "00:00").isEmpty { dragPage(towardsTop: true) }
        let continuation = onScreen(label: "Seminar, 23:00–01:30.*", matching: true)
        XCTAssertEqual(continuation.frame.minY, onScreen(.staticText, label: "00:00").frame.midY, accuracy: 2)
        XCTAssertEqual(continuation.frame.height, 96, accuracy: 2)
    }

    func testHeldAppointmentScrollsUpToMidnightBelowTheWeekdayStrip() {
        prepareAppointment()
        XCTAssertTrue(onScreenElements(label: "00:00").isEmpty)
        let header = app.buttons["Nächster Tag"].firstMatch.frame.maxY
        moveAppointment(to: CGPoint(x: appointment.frame.midX, y: header + 82), hold: Self.restAtTheEnd)
        waitForDayCaption("Heute")
        let moved = onScreen(label: "Sprechstunde, 00:00–01:00.*", matching: true)
        let midnight = onScreen(.staticText, label: "00:00")
        XCTAssertEqual(moved.frame.minY, midnight.frame.midY, accuracy: 2)
        XCTAssertGreaterThan(moved.frame.minY, header)
    }

    func testHoldingAtTheSideChangesDayWithoutChangingTime() {
        prepareAppointment()
        // Hold past the first change (350 ms), release before the next one (1.2 s).
        moveAppointment(to: CGPoint(x: windowFrame.maxX - 16, y: appointment.frame.midY), hold: 0.65)
        waitForDayCaption("Morgen")
        XCTAssertTrue(appointment.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(appointment.label.contains("15:00–16:00"), appointment.label)
    }

    func testChoosingAWeekdayColumnKeepsTheTime() {
        prepareAppointment()
        let header = app.buttons["Nächster Tag"].firstMatch.frame.maxY
        let wednesday = windowFrame.minX + windowFrame.width * 2.5 / 7
        moveAppointment(to: CGPoint(x: wednesday, y: header + 30), hold: 0.5)
        waitForDayCaption("Morgen")
        XCTAssertTrue(appointment.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(appointment.label.contains("15:00–16:00"), appointment.label)
    }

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
