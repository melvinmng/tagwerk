import XCTest

final class TelemetryUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        name.contains("IndependentConsent") ? ["-TagwerkUITestTelemetryOffline"] : []
    }

    func testConfirmedTaskReceiptShowsOnlyAllowedFieldsAndClearsOnWithdrawal() throws {
        tab("Einstellungen")
        let privacy = app.buttons["Datenschutz"].firstMatch
        scrollTo(privacy, maxSwipes: 16)
        privacy.tap()
        tapButton("Tagwerk verbessern")
        let usage = app.switches["telemetry.usage"].firstMatch
        XCTAssertTrue(usage.fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "Datenschutz › Tagwerk verbessern", for: [.textClipped])
        scrollTo(usage)
        setSwitchByDragging(usage, to: true)
        eventually("Usage did not opt in") { usage.value as? String == "1" }
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        let title = "Synthetic privacy marker"
        typeIn("Titel", text: title)
        tapButton("Hinzufügen")
        waitUntilGone(app.navigationBars["Neue Aufgabe"].firstMatch)
        tab("Einstellungen")
        let pending = app.staticTexts["telemetry.pending.usage"].firstMatch
        scrollTo(pending)
        // Exercise the normal batching interval with the in-memory receipt transport.
        let show = app.buttons["Letzte Sendung anzeigen"].firstMatch
        XCTAssertTrue(show.fastWaitForExistence(timeout: 45))
        scrollTo(show)
        show.tap()
        let receipt = app.descendants(matching: .any)["telemetry.receipt.usage"].firstMatch
        scrollTo(receipt)
        let json = receipt.label
        XCTAssertFalse(json.contains(title))
        let batch = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(Set(batch.keys), ["schema", "version", "build", "channel", "session", "events"])
        XCTAssertEqual(batch["channel"] as? String, "usage")
        let events = try XCTUnwrap(batch["events"] as? [[String: Any]])
        XCTAssertEqual(batch["schema"] as? Int, 2)
        XCTAssertEqual(events.compactMap { $0["kind"] as? String }, ["tabs_tasks", "task_saved", "tabs_settings"])
        let event = try XCTUnwrap(events.first { $0["kind"] as? String == "task_saved" })
        XCTAssertEqual(Set(event.keys), ["seq", "offset", "kind", "duration"])
        XCTAssertEqual(event["kind"] as? String, "task_saved")
        // Reopen at the top so expanding the receipt cannot move the switch during withdrawal.
        app.navigationBars["Tagwerk verbessern"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Datenschutz"].fastWaitForExistence(timeout: Self.timeout))
        tapButton("Tagwerk verbessern")
        XCTAssertTrue(usage.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(usage.value as? String, "1")
        // The longer consent notice leaves the receipt in a lazy section below the fold.
        scrollTo(show)
        XCTAssertTrue(show.fastWaitForExistence(timeout: Self.timeout))
        dragUntilClearOfBars(usage, towardsTopWhileAbsent: true, what: "Usage consent")
        setSwitchByDragging(usage, to: false)
        eventually("Usage did not withdraw") { usage.value as? String == "0" }
        scrollTo(pending)
        let usageRow = app.cells.containing(.staticText, identifier: "telemetry.pending.usage").firstMatch
        XCTAssertTrue(usageRow.staticTexts["Noch keine bestätigte Sendung."].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(show.exists)
        XCTAssertFalse(receipt.exists)
    }

    func testHomeSendsQueuedUsageBeforeTheForegroundTimer() {
        tab("Einstellungen")
        let privacy = app.buttons["Datenschutz"].firstMatch
        scrollTo(privacy, maxSwipes: 16)
        privacy.tap()
        tapButton("Tagwerk verbessern")
        let usage = app.switches["telemetry.usage"].firstMatch
        scrollTo(usage)
        setSwitchByDragging(usage, to: true)
        eventually("Usage did not opt in") { usage.value as? String == "1" }
        tab("Aufgaben")
        tab("Einstellungen")
        let pending = app.staticTexts["telemetry.pending.usage"].firstMatch
        scrollTo(pending)
        eventually("Missing queued tab events") { pending.label.contains("2") }
        XCUIDevice.shared.press(.home)
        app.activate()
        eventually("Home did not flush pending events") { pending.label.contains("0") }
        XCTAssertFalse(app.buttons["Letzte Sendung anzeigen"].firstMatch.exists)
    }

    func testIndependentConsentSearchAndWithdrawal() throws {
        tab("Einstellungen")
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("Telemetrie")
        let result = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tagwerk verbessern")).firstMatch
        XCTAssertTrue(result.fastWaitForExistence(timeout: Self.timeout))
        result.tap()
        let bar = app.navigationBars["Tagwerk verbessern"]
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout))
        let usage = app.switches["telemetry.usage"].firstMatch
        let diagnostics = app.switches["telemetry.diagnostics"].firstMatch
        XCTAssertTrue(usage.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(usage.value as? String, "0")
        scrollTo(diagnostics)
        XCTAssertEqual(diagnostics.value as? String, "0")
        dragUntilClearOfBars(usage, towardsTopWhileAbsent: true, what: "Usage consent")
        tapSettingsSwitch(usage)
        eventually("Usage did not opt in") { usage.value as? String == "1" }
        scrollTo(diagnostics)
        XCTAssertEqual(diagnostics.value as? String, "0")
        tapSettingsSwitch(diagnostics)
        eventually("Diagnostics did not opt in") { diagnostics.value as? String == "1" }
        // Repeat both general destinations and visit the excluded Log tab.
        for _ in 0..<2 {
            tab("Plugins")
            tab("Erfassen")
            tab("Aufgaben")
        }
        tapButton("Neue Aufgabe")
        tapButton("Abbrechen")
        tab("Einstellungen")
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout))
        let pending = app.staticTexts["telemetry.pending.usage"].firstMatch
        scrollTo(pending)
        eventually("Expected three distinct tabs and one cancellation") { pending.label.contains("4") }
        for _ in 0..<4 where !usage.isHittable { dragPage(towardsTop: true) }
        tapSettingsSwitch(usage)
        eventually("Usage did not withdraw") { usage.value as? String == "0" }
        scrollTo(diagnostics)
        XCTAssertEqual(diagnostics.value as? String, "1")
        tapSettingsSwitch(diagnostics)
        eventually("Diagnostics did not withdraw") { diagnostics.value as? String == "0" }
        scrollTo(pending)
        eventually("Withdrawal did not empty the queue") { pending.label.contains("0") }
        bar.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Datenschutz"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testSetupOffersBothChoicesWithoutBlockingSkip() throws {
        tab("Einstellungen")
        let restart = app.buttons["Einrichtung erneut starten"].firstMatch
        scrollTo(restart, maxSwipes: 16)
        restart.tap()
        XCTAssertTrue(app.navigationBars["Willkommen"].fastWaitForExistence(timeout: Self.timeout))
        let options = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tagwerk verbessern")).firstMatch
        scrollTo(options)
        options.tap()
        let page = app.navigationBars["Tagwerk verbessern"].firstMatch
        XCTAssertTrue(page.fastWaitForExistence(timeout: Self.timeout))
        for id in ["telemetry.usage", "telemetry.diagnostics"] {
            let toggle = app.switches[id].firstMatch
            scrollTo(toggle)
            XCTAssertEqual(toggle.value as? String, "0")
        }
        try AuditAllowlist.audit(app, screen: "Einrichtung › Tagwerk verbessern", for: [.textClipped])
        page.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Willkommen"].fastWaitForExistence(timeout: Self.timeout))
        let skip = app.buttons["Weiter"].firstMatch
        for _ in 0..<5 where !skip.isHittable { dragPage(towardsTop: true) }
        skip.tap()
        XCTAssertTrue(app.staticTexts["setup.title.2"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }
}

final class TelemetryLaunchUITests: UITestCase {
    override var launchesInSetUp: Bool { false }
    private let fresh = ["-TagwerkUITestTelemetryLaunch", "-TagwerkUITestTelemetryReset"]

    func testNoticePrecedesChoicesOnNarrowScreenAndRefusalPreservesWidgetRoute() throws {
        launchApp(extraArguments: fresh + ["-TagwerkUITestNarrow", "-TagwerkUITestRoute", "plan/unplanned"])
        let privacy = app.staticTexts["telemetry.start.privacy"].firstMatch
        XCTAssertTrue(privacy.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(privacy.label.contains("Kalendertexte"))
        XCTAssertTrue(privacy.label.contains("Zugangsdaten"))
        let withdrawal = app.staticTexts["telemetry.start.withdrawal"].firstMatch
        scrollTo(withdrawal)
        XCTAssertTrue(withdrawal.label.contains("Keine Werbung oder Nutzerprofile"))
        let allow = app.buttons["Beide erlauben"].firstMatch
        scrollTo(allow)
        XCTAssertLessThanOrEqual(withdrawal.frame.maxY, allow.frame.minY)
        let decline = app.buttons["Nicht erlauben"].firstMatch
        scrollTo(decline)
        XCTAssertTrue(app.buttons["Auswahl anpassen"].firstMatch.exists)
        decline.tap()
        eventually("Widget route was lost") { app.textFields["Ungeplante suchen"].firstMatch.isHittable }
        launchApp(extraArguments: ["-TagwerkUITestTelemetryLaunch"])
        XCTAssertFalse(app.staticTexts["telemetry.start.privacy"].firstMatch.exists)
        XCTAssertTrue(app.tabBars.firstMatch.exists)
    }

    func testEnglishNoticeAndIndependentChoicesAtLargestTextSize() throws {
        launchApp(extraArguments: fresh + ["-TagwerkUITestTextSize", "accessibility5",
                                           "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"])
        for (id, phrase) in [("privacy", "credentials"), ("purposes", "diagnostics"),
                             ("recipient", "short-lived session ID"), ("aggregation", "in aggregate by feature, error group and app build"),
                             ("delivery", "collects nothing new"), ("withdrawal", "No advertising")] {
            let paragraph = app.staticTexts["telemetry.start." + id].firstMatch
            scrollTo(paragraph, maxSwipes: 20)
            XCTAssertTrue(paragraph.label.contains(phrase))
            XCTAssertLessThanOrEqual(paragraph.frame.width, app.frame.width)
        }
        let customize = app.buttons["Customize choices"].firstMatch
        scrollTo(customize, maxSwipes: 20)
        XCTAssertTrue(app.buttons["Allow both"].firstMatch.exists)
        customize.tap()
        let usage = app.switches["telemetry.start.usage"].firstMatch
        let diagnostics = app.switches["telemetry.start.diagnostics"].firstMatch
        XCTAssertTrue(usage.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(usage.value as? String, "0")
        XCTAssertEqual(diagnostics.value as? String, "0")
        waitUntilScreenIsStable()
        let thumb = diagnostics.descendants(matching: .switch).firstMatch
        dragUntilClearOfBars(thumb, towardsTopWhileAbsent: false, what: "Diagnostics switch")
        enableSwitchByDragging(diagnostics)
        eventually("Diagnostic selection did not change") { diagnostics.value as? String == "1" }
        XCTAssertEqual(usage.value as? String, "0")
        let save = app.buttons["Save choices"].firstMatch
        scrollTo(save)
        save.tap()
        waitUntilGone(save)
    }

    func testEarlierPermissionRequiresANewDecisionForExpandedUse() {
        launchApp(extraArguments: fresh + ["-TagwerkUITestTelemetryUpgrade"])
        let coverage = app.staticTexts["telemetry.start.coverage"].firstMatch
        scrollTo(coverage)
        XCTAssertTrue(coverage.label.contains("GitHub"))
        XCTAssertTrue(coverage.label.contains("Wecker"))
        let scope = app.staticTexts["telemetry.start.aggregation"].firstMatch
        scrollTo(scope)
        XCTAssertTrue(scope.label.contains("zusammengefasst nach Funktion, Fehlergruppe und App-Build"))
        XCTAssertTrue(scope.label.contains("Alte Warteschlangen werden gelöscht"))
        let delivery = app.staticTexts["telemetry.start.delivery"].firstMatch
        scrollTo(delivery)
        XCTAssertTrue(delivery.label.contains("automatisch erneut"))
        let customize = app.buttons["Auswahl anpassen"].firstMatch
        scrollTo(customize, maxSwipes: 15)
        customize.tap()
        for id in ["usage", "diagnostics"] {
            let choice = app.switches["telemetry.start." + id].firstMatch
            scrollTo(choice)
            XCTAssertEqual(choice.value as? String, "0")
        }
        let decline = app.buttons["Nicht erlauben"].firstMatch
        scrollTo(decline)
        decline.tap()
        waitUntilGone(decline)
        launchApp(extraArguments: ["-TagwerkUITestTelemetryLaunch"])
        XCTAssertFalse(app.staticTexts["telemetry.start.coverage"].firstMatch.exists)
    }

    func testAlarmCanCoverPendingChoice() throws {
        launchApp(extraArguments: fresh + ["-TagwerkUITestScreen", "layout.wakeConfirmation"])
        tapButton("Ablauf testen")
        let wake = app.buttons["Ich bin wach"].firstMatch
        XCTAssertTrue(wake.fastWaitForExistence(timeout: Self.timeout))
        wake.tap()
        XCTAssertTrue(app.textFields["Titel"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }
}

final class LabelUsageUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestScreen", "github.labelPicker", "-TagwerkUITestTelemetryOffline"]
    }

    func testLabelSelectionAndRemovalCountOnceAfterConsent() {
        tapButton("Tagwerk verbessern")
        let usage = app.switches["telemetry.usage"].firstMatch
        scrollTo(usage)
        tapSettingsSwitch(usage)
        eventually("Usage is disabled") { usage.value as? String == "1" }
        app.navigationBars["Tagwerk verbessern"].buttons.firstMatch.tap()
        tapButton("github.labels")
        // The presenting button repeats the chip name once the draft includes the label.
        let row = NSPredicate(format: "identifier != %@ AND label CONTAINS %@", "github.labels", "ExampleMarker")
        let label = app.buttons.matching(row).firstMatch
        XCTAssertTrue(label.fastWaitForExistence(timeout: Self.timeout))
        for _ in 0..<2 {
            label.tap()
            eventually("Label was not selected") { label.isSelected }
            label.tap()
            eventually("Label was not removed") { !label.isSelected }
        }
        tapButton("Fertig")
        tapButton("Tagwerk verbessern")
        let pending = app.staticTexts["telemetry.pending.usage"].firstMatch
        scrollTo(pending)
        eventually("Expected one opening, selection and removal") { pending.label.contains("3") }
    }
}
