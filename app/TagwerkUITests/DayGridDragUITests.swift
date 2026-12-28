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
    private static let hourHeight: CGFloat = 64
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

    /// Centre the part of the drag that must fit on screen. For an edge gesture
    /// only the original card is visible. A normal drag needs room for both ends.
    private func prepareAppointment(visibleTravelHours: Int = 0) {
        waitFor("Sprechstunde")
        waitUntilScreenIsStable()
        closePanel()
        let header = app.buttons["Nächster Tag"].firstMatch.frame.maxY
        let travel = CGFloat(visibleTravelHours) * Self.hourHeight
        let center = (header + panel.frame.minY - travel) / 2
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
        let cancel = waitForSystemEventEditor()
        for (identifier, time, time12) in [("start-date-picker-cell", "14:00", "2:00PM"), ("end-date-picker-cell", "15:00", "3:00PM")] {
            let timeButton = systemEventTimeButton(in: identifier)
            // EventKit uses the device clock format independently of the app language.
            let shown = timeButton.label.filter { !$0.isWhitespace }.uppercased()
            XCTAssertTrue(shown == time || shown == time12, "Expected \(time), got \(shown)")
        }
        cancel.tap()
        waitUntilScreenIsStable()
        XCTAssertEqual(entryLabels(), before)
    }

    /// Dropping just before tomorrow's 17:00 appointment must leave the two cards together on screen.
    /// Opening tomorrow at its first appointment (09:30) instead would lose the drop position.
    func testEventDraggedToTomorrowKeepsTheDestinationSlotInView() throws {
        prepareAppointment(visibleTravelHours: 2)
        let hour = try XCTUnwrap(onScreenElements(label: "16:00").first)
        let targetY = hour.frame.midY + 32
        let edge = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: windowFrame.maxX - 10, dy: targetY))
        appointment.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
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

        // The Today button disappears on the way back. On narrow devices this
        // changes the height of the pinned controls in the opposite direction.
        let leftEdge = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 10, dy: targetY))
        moved.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: leftEdge, withVelocity: .fast, thenHoldForDuration: 0.7)
        waitForDayCaption("Heute")
        waitUntilScreenIsStable()
        let returned = onScreen(label: "Sprechstunde, 16:00–17:00.*", matching: true)
        XCTAssertEqual(returned.frame.midY, targetY, accuracy: 10, "The grid jumped on the return to today")
        XCTAssertFalse(existing.exists)
        try Self.exportLayout(app, screen: "Planen › Termin zurück auf heute")
    }

    /// An existing series asks for a scope before any write. The destination must already be on screen
    /// while the question is open. Cancelling restores the original day and occurrence.
    func testDraggingARecurringEventLeftShowsTodayBeforeConfirmingAndRestoresTomorrowOnCancel() throws {
        waitFor("Sprechstunde")
        tapButton("Nächster Tag")
        waitForDayCaption("Morgen")
        waitUntilScreenIsStable()
        let sport = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sport, 17:00–18:00")).firstMatch
        XCTAssertTrue(sport.waitForExistence(timeout: Self.timeout))
        // Cross the upper scroll band diagonally on every run. Its position relative
        // to the card would otherwise depend on the summary and the day's first event.
        let header = app.buttons["Nächster Tag"].firstMatch.frame.maxY
        let cardTop = header + 76 + Self.hourHeight / 2
        dragPage(toPlace: sport, atTopBelowNavigationBar: cardTop - app.navigationBars.firstMatch.frame.maxY)
        XCTAssertTrue(sport.isHittable)
        let targetY = sport.frame.midY - Self.hourHeight
        let edge = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 10, dy: targetY))
        sport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: edge, withVelocity: .fast, thenHoldForDuration: 0.7)

        XCTAssertTrue(app.buttons["Nur diesen Termin"].waitForExistence(timeout: Self.timeout))
        let today = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sprechstunde, 15:00–16:00")).firstMatch
        XCTAssertTrue(today.exists, "The original day is still behind the series question")
        let preview = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sport, 16:00–17:00")).firstMatch
        XCTAssertTrue(preview.exists, "The diagonal drag should move the occurrence exactly one hour earlier")
        XCTAssertEqual(preview.frame.midY, targetY, accuracy: 2)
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

    /// The hour labels remain one hour apart at the original scale, including after work.
    func testFullDayGridKeepsHourlyScale() {
        waitFor("Sprechstunde")
        waitUntilScreenIsStable()
        closePanel()
        for _ in 0..<18 where onScreenElements(label: "00:00").isEmpty { dragPage(towardsTop: true) }
        waitUntilScreenIsStable()
        guard let midnight = onScreenElements(label: "00:00").first,
              let one = onScreenElements(label: "01:00").first else { return XCTFail("Missing early hours") }
        XCTAssertEqual(one.frame.midY - midnight.frame.midY, Self.hourHeight, accuracy: 1)
        for _ in 0..<24 where onScreenElements(label: "23:00").isEmpty { dragPage(towardsTop: false, inUpperHalf: true) }
        waitUntilScreenIsStable()
        guard let last = onScreenElements(label: "23:00").first,
              let previous = onScreenElements(label: "22:00").first else { return XCTFail("Missing late hours") }
        XCTAssertEqual(last.frame.midY - previous.frame.midY, Self.hourHeight, accuracy: 1)
    }

    func testHeldAppointmentScrollsTo23AndSurvivesADayChange() throws {
        prepareAppointment()
        XCTAssertTrue(onScreenElements(label: "23:00").isEmpty)
        // At the scroll limit the card's centre sits half an hour above midnight.
        let startMeasure = ProcessInfo.processInfo.systemUptime
        moveAppointment(to: CGPoint(x: appointment.frame.midX, y: panel.frame.minY - Self.hourHeight / 2), hold: Self.restAtTheEnd)
        waitForDayCaption("Heute")
        let moved = onScreen(label: "Sprechstunde, 23:00–00:00.*", matching: true)
        let hour = onScreen(.staticText, label: "23:00")
        XCTAssertEqual(moved.frame.minY, hour.frame.midY, accuracy: 2)
        XCTAssertLessThanOrEqual(moved.frame.maxY, panel.frame.minY + 1)
        print("TWPERF UI dropAt23=\(Int((ProcessInfo.processInfo.systemUptime - startMeasure) * 1000))ms")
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
            .withOffset(CGVector(dx: seminar.frame.midX, dy: panel.frame.minY - Self.hourHeight / 2))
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

    /// Both hours are visible. A hittable hour label alone is insufficient because
    /// the centre of its card can still lie inside the edge zone or behind the panel.
    func testBlockDraggedAfterWorkStaysInTheGrid() {
        prepareAppointment(visibleTravelHours: 3)
        let hourLine = onScreen(.staticText, label: "18:00").frame.midY
        let target = CGPoint(x: appointment.frame.midX, y: hourLine + Self.hourHeight / 2)
        XCTAssertEqual(target.y - appointment.frame.midY, 3 * Self.hourHeight, accuracy: 2)
        XCTAssertLessThan(target.y, panel.frame.minY - 60)
        moveAppointment(to: target, hold: 1)

        let moved = onScreen(label: "Sprechstunde, 18:00–19:00.*", matching: true)
        XCTAssertEqual(moved.frame.minY, hourLine, accuracy: 2)
        XCTAssertEqual(onScreen(.staticText, label: "18:00").frame.midY, hourLine, accuracy: 1)
    }
}
