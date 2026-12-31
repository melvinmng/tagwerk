import XCTest

@MainActor
final class PatternLabUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        var arguments = ["-TagwerkUITestPatterns", "-TagwerkUITestNow", "2027-01-10T12:00"]
        if name.contains("English") {
            arguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestTextSize", "accessibility5"]
        }
        if name.contains("Disabled") { arguments += ["-TagwerkUITestModules", "capture"] }
        return arguments
    }

    private func reveal(_ id: String) -> XCUIElement {
        let element = app.descendants(matching: .any)[id].firstMatch
        dragUntilClearOfBars(element, towardsTopWhileAbsent: false, what: id)
        return element
    }

    private func openLab(english: Bool = false) {
        tab(english ? "Log" : "Erfassen")
        onScreen(label: english ? "Weekly review" : "Wochenrückblick").tap()
        let toggle = app.switches["patterns.enable"].firstMatch
        dragUntilClearOfBars(toggle, towardsTopWhileAbsent: false, what: "Pattern lab toggle")
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.buttons["patterns.open"].exists)
        if english { XCTAssertFalse(app.buttons["experiment.create"].exists) }
        tapSettingsSwitch(toggle)
        reveal("patterns.open").tap()
        XCTAssertTrue(app.navigationBars[english ? "Pattern lab" : "Musterlabor"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testWeeklyContrastAndDiscardablePrefill() {
        openLab()
        reveal("patterns.period").tap()
        onScreen(label: "Wochen").tap()
        reveal("patterns.compare").tap()
        XCTAssertTrue(reveal("patterns.n").label.contains("16"))
        XCTAssertTrue(reveal("patterns.interval").label.contains("95"))
        reveal("patterns.draft").tap()
        let setup = app.navigationBars["Experiment anlegen"]
        XCTAssertTrue(setup.fastWaitForExistence(timeout: Self.timeout))
        let question = reveal("experiment.question").value as? String
        XCTAssertTrue(question?.contains("Wasser") == true && question?.contains("Energieaufnahme") == true)
        tapButton("Abbrechen")
        tapButton("Entwurf verwerfen")
        waitUntilGone(setup)
        XCTAssertTrue(app.buttons["patterns.draft"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testBothFormatsOpenTheDocumentPickerAndAllowCancellation() {
        openLab()
        reveal("patterns.compare").tap()
        for id in ["patterns.csv", "patterns.json"] {
            let export = reveal(id)
            export.tap()
            // The picker can use the simulator language independently of the app.
            let cancel = onScreen(label: "Abbrechen|Cancel", matching: true)
            cancel.tap()
            eventually("The picker did not return to the comparison") { export.exists && export.isHittable }
            XCTAssertFalse(app.alerts["Export fehlgeschlagen"].exists)
        }
    }

    func testDifferentPairSuppressesSmallSample() {
        openLab()
        reveal("patterns.first").tap()
        onScreen(label: "Schritte").tap()
        reveal("patterns.compare").tap()
        XCTAssertTrue(reveal("patterns.small").label.contains("sieben"))
        XCTAssertFalse(app.buttons["patterns.draft"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["patterns.spearman"].exists)
    }

    func testEnglishDailyComparisonAtLargestTextWithModulesDisabled() throws {
        openLab(english: true)
        let first = reveal("patterns.first")
        XCTAssertEqual(first.label, "First signal")
        XCTAssertEqual(first.value as? String, "Water (ml)")
        first.tap()
        XCTAssertTrue(app.buttons["Steps"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["Sleep duration (min)"].exists)
        onScreen(label: "Water (ml)").tap()
        reveal("patterns.compare").tap()
        XCTAssertTrue(reveal("patterns.n").label.contains("112"))
        XCTAssertTrue(reveal("patterns.spearman").label.contains("Spearman"))
        try Self.exportLayout(app, screen: "Pattern lab AX5")
        XCTAssertEqual(reveal("patterns.csv").label, "Export CSV")
        XCTAssertEqual(reveal("patterns.json").label, "Export JSON")
        XCTAssertFalse(app.buttons["patterns.draft"].exists)
    }
}
