import XCTest

final class EventTemplateUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        Self.morningClockArguments + ["-TagwerkUITestReadOnlyCalendar", "Demo Termine"]
    }

    func testReadOnlyEventOpensNewDraftAndCancelLeavesDayUnchanged() {
        waitFor("Sprechstunde")
        waitUntilScreenIsStable()
        let appointments = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sprechstunde, "))
        let original = appointments.firstMatch
        guard revealInDayView(original) else { return }
        let before = appointments.allElementsBoundByIndex.map(\.label).sorted()
        XCTAssertTrue(original.label.contains("15:00–16:00"))
        original.tap()

        let details = app.navigationBars["Termin"]
        XCTAssertTrue(details.fastWaitForExistence(timeout: Self.timeout))
        let useTemplate = app.buttons["Als Vorlage verwenden"].firstMatch
        scrollClearOfNotice(useTemplate, inHalfSheet: true)
        useTemplate.tap()

        let cancel = waitForSystemEventEditor()
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "value == %@", "Sprechstunde")).firstMatch
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        // The editor uses the device's clock format. At 09:30 the suggested start is 10:00.
        for (row, time) in [("start-date-picker-cell", "10:00"), ("end-date-picker-cell", "11:00")] {
            let button = systemEventTimeButton(in: row)
            let shown = button.label.filter { !$0.isWhitespace }.uppercased()
            XCTAssertTrue(shown == time || shown == time + "AM", "Expected \(time), got \(shown)")
        }
        cancel.tap()
        let discard = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'verwerfen' OR label BEGINSWITH[c] 'Discard'")).firstMatch
        eventually("The editor did not respond to cancellation") { !cancel.exists || discard.exists }
        if discard.exists { discard.tap() }
        waitUntilGone(cancel)
        tapButton("Fertig")
        waitUntilGone(details)
        waitUntilScreenIsStable()
        XCTAssertEqual(appointments.allElementsBoundByIndex.map(\.label).sorted(), before)
    }
}
