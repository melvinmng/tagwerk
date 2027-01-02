import XCTest

final class DayOverrideUITests: UITestCase {
    // Demo data saves identical hours for Friday (a regular workday) and Saturday (normally off).
    override var extraLaunchArguments: [String] { ["-TagwerkUITestNow", "2026-12-11T09:30"] }

    private var dayOff: XCUIElement { app.switches["Freier Tag"].firstMatch }
    private var reset: XCUIElement { app.buttons["Auf Wochenplan zurücksetzen"].firstMatch }

    func testDayCancelsDraftAndRecognizesOverrideMatchingWeeklyHours() {
        waitFor("Sprechstunde")
        showDayListFromControls()
        let capacity = app.buttons[AccessibilityID.DayPlanner.capacity].firstMatch
        func openFriday() {
            dragUntilClearOfBars(capacity, towardsTopWhileAbsent: true, what: "Day capacity")
            capacity.tap()
            waitFor("Wochenplan für Freitag: 09:00–18:00")
            waitFor("Tagesausnahme gespeichert")
            XCTAssertTrue(reset.isEnabled)
            XCTAssertEqual(dayOff.value as? String, "0")
        }

        openFriday()
        setSwitchByDragging(dayOff, to: true)
        eventually("The draft should be a day off") { self.dayOff.value as? String == "1" }
        tapButton("Abbrechen")
        waitUntilGone(reset)
        openFriday()
    }

    func testMonthResetRestoresDayOffAndPreservesNeighboringOverride() {
        waitFor("Sprechstunde")
        tapButton("Monat")
        func openDay(_ number: Int) {
            let cell = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "\(number). Dezember 2026")).firstMatch
            XCTAssertTrue(cell.waitForExistence(timeout: Self.timeout))
            waitUntilScreenIsStable()
            cell.press(forDuration: 1)
            tapButton("Arbeitszeit an diesem Tag …")
            waitFor("Arbeitszeit an diesem Tag")
        }

        openDay(12)
        waitFor("Wochenplan für Samstag: Freier Tag")
        waitFor("Tagesausnahme gespeichert")
        XCTAssertEqual(dayOff.value as? String, "0")
        scrollTo(reset)
        reset.tap()
        waitUntilGone(reset)

        openDay(12)
        waitFor("Wochenplan für Samstag: Freier Tag")
        waitFor("Keine Tagesausnahme gespeichert")
        XCTAssertEqual(dayOff.value as? String, "1")
        XCTAssertTrue(reset.exists)
        XCTAssertFalse(reset.isEnabled)
        tapButton("Abbrechen")
        waitUntilGone(reset)

        openDay(11)
        waitFor("Wochenplan für Freitag: 09:00–18:00")
        waitFor("Tagesausnahme gespeichert")
        XCTAssertTrue(reset.isEnabled)
    }
}
