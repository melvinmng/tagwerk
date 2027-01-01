import XCTest

final class PlanDayControlsUITests: UITestCase {
    override var launchesInSetUp: Bool { false }

    func testLocalDayPreview() {
        launchApp(extraArguments: Self.morningClockArguments + ["-TagwerkLocalPreview"])
        let button = app.buttons["local.explain_local_day"].firstMatch
        guard revealInDayView(button) else { return }
        XCTAssertEqual(button.label, "Tagesübersicht lokal erklären")
        button.tap()
        waitFor("Zeit für offene Aufgaben")
        XCTAssertFalse(app.buttons["Als neue Notiz sichern"].exists)
        tapButton("Schließen")
        waitUntilGone(app.navigationBars["Lokale Vorschau"])
    }

    func testDayControls() throws {
        try checkDayControls("en", english: true)
        try checkDayControls("de", english: false)
    }

    func testDayControlsAtYearBoundary() throws {
        try checkDayControls("en-XXXL", english: true, date: "2026-12-31", textSize: "xxxLarge")
        try checkDayControls("de-320", english: false, date: "2026-12-31", narrow: true)
        try checkDayControls("en-AX5", english: true, date: "2027-01-01", textSize: "accessibility5")
    }

    private func checkDayControls(_ variant: String, english: Bool, date: String = "2026-12-28",
                                  textSize: String? = nil, narrow: Bool = false) throws {
        let stacked = textSize == "accessibility5"
        var arguments = ["-TagwerkUITestNow", date + "T09:30", "-TagwerkUITestDark"]
        if english { arguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"] }
        if let textSize { arguments += ["-TagwerkUITestTextSize", textSize] }
        if narrow { arguments.append("-TagwerkUITestNarrow") }
        launchApp(extraArguments: arguments)
        defer { app.terminate() }
        let next = app.buttons[english ? "Next day" : "Nächster Tag"].firstMatch
        let previous = app.buttons[english ? "Previous day" : "Vorheriger Tag"].firstMatch
        let today = app.buttons[english ? "Today" : "Heute"].firstMatch
        let toggle = app.buttons[english ? "Show as list" : "Als Liste zeigen"].firstMatch
        let scopes = english ? ["Day", "Week", "Month"] : ["Tag", "Woche", "Monat"]
        XCTAssertTrue(next.waitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        let center = next.frame.midY
        try Self.exportLayout(app, screen: "Plan-\(variant)-current")
        for (direction, arrow) in [("tomorrow", next), ("yesterday", previous)] {
            arrow.tap()
            XCTAssertTrue(today.waitForExistence(timeout: Self.timeout))
            waitUntilScreenIsStable()
            try Self.exportLayout(app, screen: "Plan-\(variant)-\(direction)")
            let choices = scopes.map { app.buttons[$0].firstMatch }
            let controls = choices + [today, toggle, previous, next]
            XCTAssertTrue(app.buttons[AccessibilityID.EventProbe.plusMenu].firstMatch.isHittable)
            XCTAssertTrue(app.buttons[english ? "Search" : "Suchen"].firstMatch.isHittable)
            // Read each frame once per stable day. Keep hittability checks live.
            let frames = controls.map(\.frame)
            if narrow { XCTAssertLessThanOrEqual(frames[frames.count - 1].maxX - frames[0].minX, 320) }
            for (index, control) in controls.enumerated() {
                XCTAssertTrue(control.isHittable, "\(variant): \(control.label)")
                XCTAssertEqual(frames[index].midY, stacked && index < choices.count ? frames[0].midY : center,
                               accuracy: 2, "\(variant): \(control.label)")
            }
            for (left, right) in zip(frames, frames.dropFirst()) where left.midY == right.midY {
                XCTAssertLessThanOrEqual(left.maxX, right.minX + 1)
            }
            today.tap()
            XCTAssertTrue(today.waitForNonExistence(timeout: Self.timeout))
        }
    }
}
