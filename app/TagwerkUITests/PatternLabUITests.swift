import XCTest

@MainActor
final class PatternLabUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        var arguments = ["-TagwerkUITestPatterns", "-TagwerkUITestNow", "2027-01-10T12:00"]
        if name.contains("English") {
            arguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB", "-TagwerkUITestTextSize", "accessibility5"]
        }
        if name.contains("GermanTimeInBed") { arguments += ["-TagwerkUITestTextSize", "accessibility5"] }
        if name.contains("Disabled") { arguments += ["-TagwerkUITestModules", "capture"] }
        return arguments
    }

    private func reveal(_ id: String) -> XCUIElement {
        let element = app.descendants(matching: .any)[id].firstMatch
        scrollTo(element, maxSwipes: 24)
        return element
    }

    private func openLab(english: Bool = false) {
        tab(english ? "Log" : "Erfassen")
        onScreen(label: english ? "Weekly review" : "Wochenrückblick").tap()
        let toggle = app.switches["patterns.enable"].firstMatch
        // The switch is the final section after a long, variable-height review.
        let bottom = app.tabBars.firstMatch.frame.minY
        for _ in 0..<12 {
            if toggle.exists && toggle.isHittable && toggle.frame.maxY < bottom { break }
            app.swipeUp()
        }
        _ = scrollClearOfTabBar(toggle, maxSwipes: 12)
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.buttons["patterns.open"].exists)
        if name.contains("Disabled") { XCTAssertFalse(app.buttons["experiment.create"].exists) }
        tapSettingsSwitch(toggle)
        eventually("Pattern lab did not turn on") { toggle.exists && toggle.value as? String == "1" }
        scrollClearOfTabBar(app.buttons["patterns.open"].firstMatch, maxSwipes: 12).tap()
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
            // Files loads out of process. Its navigation bar can appear before
            // the cancel button is exposed in the accessibility hierarchy.
            let picker = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"].firstMatch
            let cancel = picker.buttons.matching(NSPredicate(format: "label IN %@", ["Abbrechen", "Cancel"])).firstMatch
            eventually(timeout: 4 * Self.timeout, "Files did not offer cancellation for \(id)") {
                picker.exists && cancel.exists && cancel.isHittable
            }
            cancel.tap()
            waitUntilGone(picker)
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

    func testGermanTimeInBedAX5() throws { try checkTimeInBed(english: false) }
    func testEnglishTimeInBedAX5() throws { try checkTimeInBed(english: true) }

    private func checkTimeInBed(english: Bool) throws {
        openLab(english: english)
        let first = reveal("patterns.first")
        first.tap()
        let title = english ? "Time in bed (min)" : "Bettzeit (Min.)"
        onScreen(label: title).tap()
        eventually("Missing accessible timer value") { first.value as? String == title }
        XCTAssertEqual(first.label, english ? "First signal" : "Erstes Signal")
        let source = app.staticTexts["patterns.first.source"].firstMatch
        XCTAssertTrue(source.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(source.label.contains(english ? "not sleep" : "keine Schlafdauer"), source.label)
        XCTAssertTrue(source.label.contains(english ? "count once" : "zählen einmal"), source.label)
        try AuditAllowlist.audit(app, screen: "Pattern time in bed AX5", for: [.textClipped])
        reveal("patterns.compare").tap()
        XCTAssertTrue(reveal("patterns.n").label.contains("0"))
        _ = reveal("patterns.small")
        XCTAssertFalse(app.buttons["patterns.csv"].exists)
        XCTAssertFalse(app.buttons["patterns.json"].exists)
    }

    func testEnglishDailyComparisonAtLargestTextWithModulesDisabled() throws {
        openLab(english: true)
        let first = reveal("patterns.first")
        XCTAssertEqual(first.label, "First signal")
        XCTAssertEqual(first.value as? String, "Water (ml)")
        first.tap()
        XCTAssertTrue(app.buttons["Steps"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["Time in bed (min)"].exists)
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
