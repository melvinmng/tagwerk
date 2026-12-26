import XCTest

/// Check the visible position against the bottom of the real calendar controls.
/// The clock is pinned so the result does not depend on the time on the runner.
final class NowMarkerUITests: UITestCase {
    override var launchesInSetUp: Bool { false }

    private func openToday(at time: String) throws {
        // A Monday, so an accidental weekday selection under the middle of a card is observable.
        launchApp(extraArguments: ["-TagwerkUITestNow", "2026-12-14T\(time)"])
        waitFor("Sprechstunde")
        waitFor("Jetzt, \(time)")
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "Planen › Heute um \(time)")
    }

    private func assertAtTop(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let control = app.buttons["Nächster Tag"].firstMatch
        let marker = onScreen(.any, label: label, file: file, line: line)
        let distance = marker.frame.midY - control.frame.maxY
        // The bottom padding of the header and the inset for the time capsule.
        XCTAssertEqual(distance, 22, accuracy: 10, "\(label) did not open just below the header", file: file, line: line)
    }

    func testOpeningWithoutARunningEventStartsAtTheCurrentMinute() throws {
        try openToday(at: "09:30")
        assertAtTop("Jetzt, 09:30")
    }

    func testLastMinuteCanStillOpenAtTheTop() throws {
        try openToday(at: "23:59")
        assertAtTop("Jetzt, 23:59")
        dragPage(towardsTop: true)
        waitUntilScreenIsStable()
        _ = onScreen(.staticText, label: "23:00")
        showDayListFromControls()
        waitFor("Ablauf")
        tapButton("Als Stundenraster zeigen")
        waitFor("Jetzt, 23:59")
        waitUntilScreenIsStable()
        assertAtTop("Jetzt, 23:59")
    }

    func testDraggingTheRunningAppointmentDownKeepsTheDay() throws {
        try openToday(at: "15:30")
        assertAtTop("15:00")
        let entry = onScreen(label: "Sprechstunde, läuft, noch 30 Minuten.*", matching: true)
        // Pick up where the weekday strip will appear and drag exactly two hours down.
        let start = entry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let end = start.withOffset(CGVector(dx: 0, dy: 128))
        start.press(forDuration: 0.8, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        waitUntilScreenIsStable()
        waitForDayCaption("Heute")
        _ = onScreen(label: "Sprechstunde, 17:00–18:00.*", matching: true)
    }

    /// "Heute" aligns the grid to "now" again (PL4b): the page is dragged down to its top, which moves the capsule into the
    /// lower half of the screen; a trip to tomorrow and back aligns to the start of the seminar again.
    /// The day view is paged: the neighbouring days stay beside the window in the tree, each with its own copy of the capsule and of the
    /// day caption, so the checks only look at the copy that is inside the window (frame) or that can be hit.
    func testHeuteAlignsTheGridToNowAgain() throws {
        try openToday(at: "10:30")
        assertAtTop("10:00")
        let start = onScreen(.staticText, label: "10:00")
        let now = onScreen(.any, label: "Jetzt, 10:30")
        XCTAssertEqual(now.frame.midY - start.frame.midY, 32, accuracy: 1)
        let half = app.windows.firstMatch.frame.height / 2
        // The page is dragged down to its top (drags of a fixed length instead of fast swipes, which keep scrolling by inertia while
        // the frame is read): the capsule is below the middle then, or already below the lower edge of the screen.
        for _ in 0..<4 { dragPage(towardsTop: true) }
        waitUntilScreenIsStable()
        eventually("The grid did not scroll away from the current time") { (self.capsuleOfShownPage()?.frame.midY ?? 0) > half }
        // The automatic layout correction on tab return must leave a manual position intact.
        tab("Aufgaben")
        waitFor("Neue Aufgabe")
        tab("Planen")
        waitFor("Nächster Tag")
        waitUntilScreenIsStable()
        XCTAssertGreaterThan(capsuleOfShownPage()?.frame.midY ?? 0, half,
                             "Returning to the tab lost a manual scroll position")
        tapButton("Nächster Tag")
        waitForDayCaption("Morgen")
        tapButton("Heute")
        waitForDayCaption("Heute")
        _ = onScreen(.any, label: "Jetzt, 10:30")
        eventually("\"Heute\" did not align the grid to the current time (capsule at \(capsuleOfShownPage()?.frame.midY ?? -1), middle \(half))") {
            guard let capsule = self.capsuleOfShownPage() else { return false }
            return capsule.isHittable && capsule.frame.midY < half
        }
        waitUntilScreenIsStable()
        assertAtTop("10:00")
    }

    /// The copy of the capsule on the page that is shown: its centre lies inside the window; the previews of the neighbouring days lie
    /// beside it. `nil` while the shown page has none.
    private func capsuleOfShownPage() -> XCUIElement? {
        let window = app.windows.firstMatch.frame
        return app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Jetzt, 10:30")).allElementsBoundByIndex
            .first { $0.exists && window.minX <= $0.frame.midX && $0.frame.midX <= window.maxX }
    }
}
