import XCTest

@MainActor
final class SleepWeekUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let fixed = ["-TagwerkUITestNow", "2026-12-24T09:30", "-TagwerkUITestTextSize", "accessibility5"]
        return name.contains("English") ? fixed + ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"] : fixed
    }

    func testGermanSleepConsentAndReviewAX5() throws { try checkSleep(english: false) }
    func testEnglishSleepConsentAndReviewAX5() throws { try checkSleep(english: true) }

    private func checkSleep(english: Bool) throws {
        tab("Plugins")
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", english ? "Alarm" : "Wecker")).firstMatch
        scrollClearOfNotice(tile)
        tile.tap()
        let sleep = app.buttons[english ? "Sleep & sounds" : "Schlaf & Geräusche"].firstMatch
        scrollTo(sleep)
        sleep.tap()
        XCTAssertTrue(app.navigationBars[english ? "Sleep" : "Schlaf"].fastWaitForExistence(timeout: Self.timeout))
        let read = app.switches["sleep.health.read"].firstMatch
        dragUntilClearOfBars(read, towardsTopWhileAbsent: false, what: "Read sleep")
        XCTAssertEqual(read.label, english ? "Read sleep from Health" : "Schlaf aus Health lesen")
        XCTAssertEqual(read.value as? String, "0")
        read.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        eventually("Read preference was not applied") { read.value as? String == "1" }
        let write = app.switches["sleep.health.write"].firstMatch
        dragUntilClearOfBars(write, towardsTopWhileAbsent: false, what: "Write time in bed")
        XCTAssertEqual(write.value as? String, "0")
        XCTAssertEqual(write.label, english ? "Save new time in bed to Health" : "Neue Bettzeiten in Health sichern")
        try AuditAllowlist.audit(app, screen: "Sleep preferences AX5", for: [.textClipped])

        tab(english ? "Log" : "Erfassen")
        onScreen(label: english ? "Weekly review" : "Wochenrückblick").tap()
        let row = app.descendants(matching: .any)["week.sleep.asleep"].firstMatch
        scrollTo(row, maxSwipes: 24)
        XCTAssertTrue(row.label.contains(english ? "Asleep" : "Geschlafen"), row.label)
        XCTAssertTrue(row.label.contains(english ? "Days recorded: 2" : "Erfasste Tage: 2"), row.label)
        XCTAssertTrue(row.label.contains(english ? "Mean change in end time: 30" : "Mittlere Abweichung der Endzeit: 30"), row.label)
        try AuditAllowlist.audit(app, screen: "Weekly sleep AX5", for: [.textClipped])
    }
}
