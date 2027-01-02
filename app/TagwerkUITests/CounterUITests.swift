import XCTest

final class CounterUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        let options = name.contains("English") ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB",
                                                  "-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] : []
        return Self.morningClockArguments + ["-TagwerkUITestModules", "counter"] + options
    }

    private func openCounter() {
        tab("Plugins")
        let plugin = app.buttons["plugins.counter"]
        scrollTo(plugin)
        plugin.tap()
        tapButton("counter.new")
        let warning = app.staticTexts["counter.cloudUpdate"].firstMatch
        XCTAssertTrue(warning.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(warning.label.contains(name.contains("English") ? "on all devices" : "auf allen Geräten"))
        XCTAssertTrue(warning.label.contains("iCloud"))
        scrollTo(app.textFields["counter.field"].firstMatch)
        typeIn("counter.field", text: "Example")
        tapButton("counter.commit")
        XCTAssertTrue(app.buttons["counter.tap"].waitForExistence(timeout: Self.timeout))
    }

    func testCountingFromPlugin() {
        openCounter()
        let surface = app.buttons["counter.tap"]
        func count(_ value: String) {
            eventually("Unexpected counter value") { surface.value as? String == value }
        }
        count("0")
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.4)).tap()
        count("1")
        tapButton("counter.step")
        replaceText(of: app.textFields["counter.field"], with: "5")
        tapButton("counter.commit")
        count("1")
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        count("6")
        tapButton("counter.save")
        typeIn("counter.field", text: "Checkpoint")
        tapButton("counter.commit")
        count("6")
        tapButton("counter.undo")
        count("1")
        tapButton("counter.reset")
        tapButton("Abbrechen")
        count("1")
        tapButton("counter.reset")
        tapButton("Zurücksetzen")
        count("0")
        tapButton("counter.history")
        let checkpoint = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", "Zwischenstand: Checkpoint")).firstMatch
        XCTAssertTrue(checkpoint.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Jahresübersicht")
        tapButton("counter.export")
        tapButton("Abbrechen")
        tapButton("counter.done")
        count("0")
        tapButton("counter.choose")
        tapButton("counter.done")
        count("0")
        app.navigationBars["Zähler"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Plugins"].waitForExistence(timeout: Self.timeout))
        tapButton("plugins.counter")
        count("0")
    }

    func testEnglishLargeText() throws {
        openCounter()
        XCTAssertTrue(app.navigationBars["Counter"].exists)
        try AuditAllowlist.audit(app, screen: "Counter", for: [.textClipped])
    }
}
