import XCTest

final class WakeUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        name.contains("LargeText") ? ["-TagwerkUITestTextSize", "accessibility5"] : []
    }

    private func openEditor() {
        tab("Plugins")
        let alarm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Wecker")).firstMatch
        XCTAssertTrue(alarm.fastWaitForExistence(timeout: Self.timeout))
        alarm.tap()
        let add = app.navigationBars.buttons["wake.add"].firstMatch
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(add.isHittable)
        add.tap()
        XCTAssertTrue(app.navigationBars["Neuer Wecker"].fastWaitForExistence(timeout: Self.timeout))
    }

    private func discardChanges() {
        tapButton("Abbrechen")
        XCTAssertTrue(app.alerts["Änderungen verwerfen?"].fastWaitForExistence(timeout: Self.timeout))
        tapButton("Verwerfen")
    }

    private func tapFormButton(_ title: String) {
        let button = app.buttons[title].firstMatch
        revealFormControl(button)
        button.tap()
    }

    private func revealFormControl(_ button: XCUIElement) {
        scrollTo(button)
        waitUntilScreenIsStable()
        // The form can expose just the top edge of the row. Drag below the time wheel.
        if button.frame.maxY > app.frame.maxY - 44 {
            let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
            origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: -240)),
                         withVelocity: .slow, thenHoldForDuration: 0.3)
            waitUntilScreenIsStable()
        }
        XCTAssertTrue(button.isHittable)
        XCTAssertLessThanOrEqual(button.frame.maxY, app.frame.maxY)
    }

    func testOpenAlarmAndConfigureChallengeWithoutScheduling() throws {
        openEditor()
        let weekdays = (1...7).map { app.switches["weekday.\($0)"].firstMatch }
        let monday = weekdays[1]
        let daily = app.switches["wake.daily"].firstMatch
        XCTAssertTrue(monday.fastWaitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Wecker › Bearbeiten")
        monday.tap()
        eventually("Monday was not selected") { monday.value as? String == "1" }
        daily.tap()
        eventually("Daily did not select all seven days") {
            weekdays.allSatisfy { $0.value as? String == "1" }
        }
        daily.tap()
        eventually("Daily did not reset the schedule") {
            weekdays.allSatisfy { $0.value as? String == "0" }
        }
        tapFormButton("Challenge hinzufügen")
        let menuLabels = ["Rechnen", "Fehlendes Zeichen", "Abtippen", "Merken", "Farbkacheln",
                          "Schritte", "Kniebeugen", "Schütteln", "Gegenstand finden", "Vergleichsfoto",
                          "QR- oder Strichcode", "Im Takt sprechen"]
        XCTAssertTrue(app.buttons["Rechnen"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Wecker › Challenge auswählen")
        let titles = Set(app.buttons.allElementsBoundByIndex.map(\.label))
        XCTAssertEqual(titles.intersection(menuLabels), Set(menuLabels))
        tapButton("Rechnen")
        let editor = app.navigationBars["Neuer Wecker"].firstMatch
        editor.swipeDown()
        waitUntilScreenIsStable()
        XCTAssertTrue(editor.isHittable)
        tapButton("Abbrechen")
        tapButton("Weiterbearbeiten")
        tapFormButton("wake.step.math")
        XCTAssertTrue(app.navigationBars["Rechnen"].fastWaitForExistence(timeout: Self.timeout))
        app.navigationBars["Rechnen"].buttons.firstMatch.tap()
        tapFormButton("Bearbeiten")
        XCTAssertTrue(app.navigationBars["Challenges"].fastWaitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Wecker › Challenges")
        tapButton("Keine Challenge")
        XCTAssertTrue(app.staticTexts["Keine Challenge"].fastWaitForExistence(timeout: Self.timeout))
        let check = app.switches["Wach-Prüfung"].firstMatch
        scrollTo(check)
        XCTAssertTrue(check.isHittable)
        tapButton("Abbrechen")
        XCTAssertTrue(app.buttons["Neuer Wecker"].fastWaitForExistence(timeout: Self.timeout))
    }

    private func createDisabledDailyAlarm(named name: String) -> XCUIElement {
        openEditor()
        let active = app.switches["Aktiv"].firstMatch
        tapSettingsSwitch(active)
        eventually("The test alarm is still enabled") { active.value as? String == "0" }
        let daily = app.switches["wake.daily"].firstMatch
        daily.tap()
        eventually("Daily was not selected") { daily.value as? String == "1" }
        eventually("Changing weekdays should reactivate the alarm") { active.value as? String == "1" }
        let title = app.textFields["Titel"].firstMatch
        replaceText(of: title, with: name)
        // Finish the title edit before switching off. A late edit reactivates the draft.
        app.navigationBars["Neuer Wecker"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitUntilGone(app.keyboards.firstMatch)
        XCTAssertEqual(title.value as? String, name)
        setSwitchByDragging(active, to: false)
        XCTAssertEqual(active.value as? String, "0", "Explicitly disabling the edited alarm should stick")
        tapButton("Sichern")
        waitUntilGone(active)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(row.label.contains("Aus"))
        return row
    }

    private func assertSelectedWeekdays(_ selected: Set<Int>) {
        eventually("Selected weekdays should be \(selected.sorted())") {
            (1...7).allSatisfy { day in
                let toggle = app.switches["weekday.\(day)"].firstMatch
                return toggle.exists && toggle.value as? String == (selected.contains(day) ? "1" : "0")
            }
        }
    }

    func testWeekdayPresetsReplaceDraftDaysAndOnlyPersistOnSave() {
        let row = createDisabledDailyAlarm(named: "Vorlagen" + String(UUID().uuidString.prefix(6)))
        let active = app.switches["Aktiv"].firstMatch
        let workweek = "wake.preset.workweek"
        let weekend = "wake.preset.weekend"

        row.tap()
        tapFormButton(workweek)
        assertSelectedWeekdays(Set(2...6))
        XCTAssertEqual(active.value as? String, "1")
        tapFormButton(weekend)
        assertSelectedWeekdays([7, 1])
        app.switches["weekday.2"].firstMatch.tap()
        assertSelectedWeekdays([7, 1, 2])
        tapButton("Abbrechen")
        tapButton("Weiterbearbeiten")
        assertSelectedWeekdays([7, 1, 2])
        discardChanges()
        waitUntilGone(active)

        row.tap()
        assertSelectedWeekdays(Set(1...7))
        XCTAssertEqual(active.value as? String, "0")
        tapFormButton(weekend)
        tapButton("Sichern")
        waitUntilGone(active)

        row.tap()
        assertSelectedWeekdays([7, 1])
        XCTAssertEqual(active.value as? String, "1")
    }

    func testLargeTextWeekdayPresetsRemainReachable() {
        openEditor()
        let workweek = app.buttons["wake.preset.workweek"].firstMatch
        let weekend = app.buttons["wake.preset.weekend"].firstMatch
        // At AX5 the first standard drag would turn the minute wheel. Start below it in the form gutter.
        waitUntilScreenIsStable()
        if !workweek.exists || !workweek.isHittable {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.84))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -300)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
            waitUntilScreenIsStable()
        }
        for (button, label) in [(workweek, "Montag bis Freitag"), (weekend, "Samstag und Sonntag")] {
            revealFormControl(button)
            XCTAssertEqual(button.label, label)
            XCTAssertGreaterThanOrEqual(button.frame.height, Self.minimumTapTarget)
            XCTAssertGreaterThanOrEqual(button.frame.width, Self.minimumTapTarget)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX)
            button.tap()
            eventually("\(label) should be selected") { button.isSelected }
        }
        XCTAssertLessThanOrEqual(workweek.frame.maxY, weekend.frame.minY)
        XCTAssertFalse(workweek.isSelected)
        discardChanges()
    }

    func testEditingTheTimeActivatesOnlyWhenSaved() throws {
        let row = createDisabledDailyAlarm(named: "Zeit" + String(UUID().uuidString.prefix(6)))
        let active = app.switches["Aktiv"].firstMatch
        let wheel = app.pickerWheels.firstMatch
        var initialHour: String?
        var changedHour: String?
        for save in [false, true] {
            row.tap()
            XCTAssertTrue(wheel.fastWaitForExistence(timeout: Self.timeout))
            waitUntilScreenIsStable()
            XCTAssertEqual(active.value as? String, "0")
            if initialHour == nil { initialHour = try XCTUnwrap(wheel.value as? String) }
            XCTAssertEqual(wheel.value as? String, initialHour)
            let center = wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.press(forDuration: 0.12, thenDragTo: center.withOffset(CGVector(dx: 0, dy: -45)),
                         withVelocity: .slow, thenHoldForDuration: 0.35)
            eventually("Changing the time should enable the alarm") { active.value as? String == "1" }
            waitUntilScreenIsStable()
            changedHour = try XCTUnwrap(wheel.value as? String)
            XCTAssertNotEqual(changedHour, initialHour)
            if save { tapButton("Sichern") }
            else { discardChanges() }
            waitUntilGone(active)
            XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
            XCTAssertEqual(row.label.contains("Aus"), !save)
        }
        row.tap()
        XCTAssertTrue(wheel.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(wheel.value as? String, changedHour)
        XCTAssertEqual(active.value as? String, "1")
    }

    func testChangingTheChallengeActivatesAndAllowsAnExplicitSwitchOff() throws {
        let row = createDisabledDailyAlarm(named: "Aufgabe" + String(UUID().uuidString.prefix(6)))
        let active = app.switches["Aktiv"].firstMatch
        row.tap()
        XCTAssertTrue(active.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(active.value as? String, "0")
        tapFormButton("Challenge hinzufügen")
        tapButton("Rechnen")
        XCTAssertTrue(app.buttons["wake.step.math"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Sichern")
        waitUntilGone(active)
        eventually("The saved challenge should be active") {
            row.exists && row.label.contains("Rechnen") && !row.label.contains("Aus")
        }
        try Self.exportLayout(app, screen: "Wecker › Nach Challenge aktiviert")
        row.tap()
        XCTAssertTrue(active.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(active.value as? String, "1")
        tapSettingsSwitch(active)
        eventually("The explicit switch should take precedence") { active.value as? String == "0" }
        tapButton("Sichern")
        waitUntilGone(active)
        eventually("Switching off should preserve the challenge") {
            row.exists && row.label.contains("Rechnen") && row.label.contains("Aus")
        }
    }

    func testRestoreOneSkippedAlarmOnlyAfterSaving() throws {
        openEditor()
        // Keep the first occurrence away from the test's start time, including runs around midnight.
        let weekday = (Calendar.current.component(.weekday, from: Date()) + 2) % 7 + 1
        let day = app.switches["weekday.\(weekday)"].firstMatch
        XCTAssertTrue(day.fastWaitForExistence(timeout: Self.timeout))
        day.tap()
        eventually("Missing weekly schedule") { day.value as? String == "1" }
        let name = "Serie" + String(UUID().uuidString.prefix(6))
        replaceText(of: app.textFields["Titel"].firstMatch, with: name)
        tapButton("Sichern")
        waitUntilGone(day)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        for count in 1...2 {
            waitUntilScreenIsStable()
            row.press(forDuration: 1.0)
            tapButton("Nächsten Alarm überspringen")
            eventually("The row should reflect the number of skipped alarms") {
                row.exists && row.label.contains("\(count) Weckzeit")
            }
        }
        let restore = app.buttons.matching(identifier: "wake.restoreSkipped")
        for save in [false, true] {
            row.tap()
            XCTAssertTrue(day.fastWaitForExistence(timeout: Self.timeout))
            revealFormControl(restore.firstMatch)
            eventually("Both skipped dates should be available") { restore.count == 2 }
            if save { try Self.exportLayout(app, screen: "Wecker › Übersprungene Weckzeiten") }
            restore.firstMatch.tap()
            eventually("The other date should stay skipped") { restore.count == 1 }
            if save { tapButton("Sichern") }
            else { discardChanges() }
            waitUntilGone(day)
            eventually("Only saving should change the alarm") {
                row.exists && row.label.contains(save ? "1 Weckzeit" : "2 Weckzeiten")
            }
        }
    }

    func testLongPressDuplicatesAnAlarmOnlyAfterSaving() throws {
        let originalName = "Original" + String(UUID().uuidString.prefix(6))
        let copyName = "Kopie" + String(UUID().uuidString.prefix(6))
        let original = createDisabledDailyAlarm(named: originalName)
        let active = app.switches["Aktiv"].firstMatch
        let daily = app.switches["wake.daily"].firstMatch
        let title = app.textFields["Titel"].firstMatch

        let originals = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", originalName))
        let editor = app.navigationBars["Neuer Wecker"].firstMatch
        enum CopyAction { case cancel, discard, save }
        for action in [CopyAction.cancel, .discard, .save] {
            XCTAssertTrue(original.fastWaitForExistence(timeout: Self.timeout))
            waitUntilScreenIsStable()
            XCTAssertEqual(originals.count, 1)
            original.press(forDuration: 1.0)
            tapButton("Duplizieren")
            XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
            XCTAssertEqual(title.value as? String, originalName)
            XCTAssertEqual(active.value as? String, "0")
            XCTAssertEqual(daily.value as? String, "1")
            switch action {
            case .cancel:
                tapButton("Abbrechen")
            case .discard, .save:
                if action == .save { try Self.exportLayout(app, screen: "Wecker › Duplizieren") }
                replaceText(of: title, with: copyName)
                eventually("Renaming the copy should reactivate it") { active.value as? String == "1" }
                tapSettingsSwitch(active)
                if action == .save { tapButton("Sichern") }
                else { discardChanges() }
            }
            waitUntilGone(editor)
        }
        let copy = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", copyName)).firstMatch
        XCTAssertTrue(copy.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(original.exists)
        waitUntilScreenIsStable()
        copy.press(forDuration: 1.0)
        tapButton("Löschen")
        waitUntilGone(copy)
        XCTAssertTrue(original.exists)
    }

    func testMatchingAlarmNoticeNamesTheOtherAlarmAndAllowsSaving() {
        openEditor()
        let editor = app.navigationBars["Neuer Wecker"].firstMatch
        let active = app.switches["Aktiv"].firstMatch
        let daily = app.switches["wake.daily"].firstMatch
        let title = app.textFields["Titel"].firstMatch
        let notice = app.descendants(matching: .any)["wake.collisionNotice"].firstMatch

        daily.tap()
        eventually("Daily was not selected") { daily.value as? String == "1" }
        replaceText(of: title, with: "Frühschicht")
        tapButton("Sichern")
        waitUntilGone(editor)

        let original = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Frühschicht")).firstMatch
        XCTAssertTrue(original.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        original.press(forDuration: 1.0)
        tapButton("Duplizieren")
        XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(notice.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(notice.label.contains("Frühschicht"))

        tapSettingsSwitch(active)
        eventually("The draft is still enabled") { active.value as? String == "0" }
        waitUntilGone(notice)
        tapSettingsSwitch(active)
        eventually("The draft is still disabled") { active.value as? String == "1" }
        XCTAssertTrue(notice.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(editor.buttons["Sichern"].firstMatch.isEnabled)

        replaceText(of: title, with: "Reserve")
        tapButton("Sichern")
        waitUntilGone(editor)
        let copy = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Reserve")).firstMatch
        XCTAssertTrue(copy.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(original.exists)

        copy.tap()
        XCTAssertTrue(notice.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(notice.label.contains("Frühschicht"))
        XCTAssertFalse(notice.label.contains("Reserve"))
    }

    func testDeleteAlarmsByMenuAndFullSwipe() {
        openEditor()
        for useMenu in [true, false] {
            if !useMenu { tapButton("Neuer Wecker") }
            let active = app.switches["Aktiv"].firstMatch
            tapSettingsSwitch(active)
            guard active.value as? String == "0" else { return XCTFail("Expected a disabled test alarm") }
            let title = "Test" + String(UUID().uuidString.prefix(6))
            replaceText(of: app.textFields["Titel"].firstMatch, with: title)
            eventually("Changing only the title should enable the alarm") { active.value as? String == "1" }
            tapSettingsSwitch(active)
            tapButton("Sichern")
            let alarm = NSPredicate(format: "label CONTAINS %@", title)
            let row = app.buttons.matching(alarm).firstMatch
            XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
            if useMenu {
                waitUntilScreenIsStable()
                row.press(forDuration: 1.0)
                tapButton("Löschen")
            } else {
                // The editor button now shares the cell with a switch. Swipe across the entire cell.
                let cell = app.cells.containing(alarm).firstMatch
                guard cell.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing alarm cell") }
                fullSwipeLeft(cell)
            }
            let action = useMenu ? "context menu" : "full swipe"
            eventually("The alarm should disappear after deletion via the \(action)") { !row.exists }
            tapButton("Rückgängig")
            XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "Undo should restore the disabled alarm")
            let restored = app.cells.containing(alarm).firstMatch
            waitUntilScreenIsStable()
            fullSwipeLeft(restored)
            eventually("The restored alarm should be removable again") { !row.exists }
        }
    }

    func testLongPressDeletesSecondTileAndKeepsFirst() {
        openEditor()
        tapFormButton("Challenge hinzufügen")
        tapButton("Rechnen")
        let math = app.buttons["wake.step.math"]
        let typing = app.buttons["wake.step.typing"]
        let colors = app.buttons["wake.step.colors"]
        // Exercise both the two-tile row and the grid with three tiles.
        for useGrid in [false, true] {
            tapFormButton("Challenge hinzufügen")
            tapButton("Abtippen")
            if useGrid {
                tapFormButton("Challenge hinzufügen")
                tapButton("Farbkacheln")
            }
            XCTAssertTrue(typing.fastWaitForExistence(timeout: Self.timeout))
            waitUntilScreenIsStable()
            typing.press(forDuration: 1.0)
            tapButton("Löschen")
            eventually("Only the second tile should disappear") {
                !typing.exists && math.exists && colors.exists == useGrid
            }
        }
    }

    func testLongPressDeletesOnlyOneChallengeAtATime() {
        openEditor()
        for _ in 0..<2 {
            tapFormButton("Challenge hinzufügen")
            tapButton("Rechnen")
        }
        let tiles = app.buttons.matching(identifier: "wake.step.math")
        eventually("Both math challenges should be visible") { tiles.count == 2 }
        for remaining in [1, 0] {
            waitUntilScreenIsStable()
            tiles.firstMatch.press(forDuration: 1.0)
            tapButton("Löschen")
            eventually("Only the selected challenge should be deleted") { tiles.count == remaining }
        }
        XCTAssertTrue(app.staticTexts["Keine Challenge"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testFullSwipeRemovesChallengeWithoutConfirmation() throws {
        openEditor()
        for title in ["Rechnen", "Abtippen"] {
            tapFormButton("Challenge hinzufügen")
            tapButton(title)
        }
        tapFormButton("Bearbeiten")
        let row = app.descendants(matching: .any)["wake.row.math"].firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        fullSwipeLeft(row)
        eventually("A full swipe should remove math without a second tap") { !row.exists }
        let typing = app.descendants(matching: .any)["wake.row.typing"].firstMatch
        XCTAssertTrue(typing.exists)
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(undo.isHittable)
        try Self.exportLayout(app, screen: "Wecker › Challenge rückgängig")
        undo.tap()
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertLessThan(row.frame.maxY, typing.frame.maxY)
    }

    func testOfflineTypingThenMath() throws {
        openEditor()
        for title in ["Abtippen", "Rechnen"] {
            tapFormButton("Challenge hinzufügen")
            tapButton(title)
        }
        let preview = app.buttons["Ablauf testen"]
        tapFormButton("Ablauf testen")
        let prompt = app.staticTexts["Heute starte ich wach"]
        XCTAssertTrue(prompt.fastWaitForExistence(timeout: Self.timeout))
        let sound = app.staticTexts["wake.sound.status"].firstMatch
        XCTAssertEqual(sound.label, "Test ohne Ton")
        try AuditAllowlist.audit(app, screen: "Wecker › Abtippen im Test", for: [.textClipped, .contrast])
        typeIn("Antwort", text: "Heute starte ich wach")
        let pause = app.buttons["wake.sound.pause"].firstMatch
        let answer = app.textFields["Antwort"].firstMatch
        XCTAssertTrue(pause.isHittable)
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(pause.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        }
        pause.tap()
        eventually("Missing quiet interval during typing") { pause.label == "Fortsetzen" && sound.label.hasPrefix("Pause") }
        XCTAssertEqual(answer.value as? String, "Heute starte ich wach")
        XCTAssertTrue(app.buttons["Prüfen"].firstMatch.isEnabled)
        try Self.exportLayout(app, screen: "Wecker › Ruhe während der Texteingabe")
        tapButton("Prüfen")
        let sum = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+ [+] [0-9]+")).firstMatch
        guard sum.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Math did not follow typing") }
        let operands = sum.label.components(separatedBy: " + ").compactMap { Int($0) }
        XCTAssertEqual(operands.count, 2)
        try AuditAllowlist.audit(app, screen: "Wecker › Rechnen im Test", for: [.textClipped, .contrast])
        typeIn("Antwort", text: String(operands.reduce(0, +)))
        tapButton("Prüfen")
        XCTAssertTrue(preview.fastWaitForExistence(timeout: Self.timeout))
    }

    func testTomorrowAlarmVerifiesTheTimeAndKeepsTheAddButtonVisible() throws {
        tab("Plugins")
        let alarm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Wecker")).firstMatch
        XCTAssertTrue(alarm.fastWaitForExistence(timeout: Self.timeout))
        alarm.tap()
        let add = app.navigationBars.buttons["wake.add"].firstMatch
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout))
        add.press(forDuration: 1.0)
        tapButton("Wecker für morgen")
        let editor = app.navigationBars["Nur morgen"].firstMatch
        XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["wake.preset.workweek"].exists)
        XCTAssertFalse(app.buttons["wake.preset.weekend"].exists)
        tapFormButton("Challenge hinzufügen")
        tapButton("Rechnen")
        XCTAssertTrue(app.buttons["wake.step.math"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        discardChanges()
        waitUntilGone(editor)
        add.press(forDuration: 1.0)
        tapButton("Wecker für morgen")
        XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Keine Challenge"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        editor.buttons["Sichern"].firstMatch.tap()
        waitUntilGone(editor)
        let verified = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Weckzeiten mit iOS abgeglichen")).firstMatch
        XCTAssertTrue(verified.fastWaitForExistence(timeout: Self.timeout))
        let countdown = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Noch ")).firstMatch
        XCTAssertTrue(countdown.exists)
        XCTAssertLessThanOrEqual(countdown.frame.maxY, verified.frame.minY)
        let next = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "in 1 Tag")).firstMatch
        XCTAssertTrue(next.exists)
        XCTAssertFalse(app.buttons["wake.tomorrow"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Nur morgen ändern"].firstMatch.exists)
        XCTAssertFalse(app.cells.buttons["Neuer Wecker"].firstMatch.exists)
        XCTAssertTrue(add.isHittable)
        try Self.exportLayout(app, screen: "Wecker › Geplante Wecker")
        try AuditAllowlist.audit(app, screen: "Wecker › Bei iOS angemeldet", for: [.textClipped])
        next.press(forDuration: 1.0)
        tapButton("Nur morgen ändern")
        XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
        editor.buttons["Abbrechen"].firstMatch.tap()
        waitUntilGone(editor)
        let help = app.buttons["wake.soundHelp"].firstMatch
        scrollClearOfTabBar(help).tap()
        let tip = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Bildschirmsperre")).firstMatch
        _ = scrollClearOfTabBar(tip)
        XCTAssertTrue(add.isHittable)
        try AuditAllowlist.audit(app, screen: "Wecker › Hinweise zum Weckton", for: [.textClipped])
        add.tap()
        XCTAssertTrue(app.navigationBars["Neuer Wecker"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testEscalatingSoundIsOfferedAlongsideTheSystemTone() throws {
        openEditor()
        let sound = app.descendants(matching: .any)["wake.sound"].firstMatch
        revealFormControl(sound)
        XCTAssertTrue(sound.label.contains("Ansteigend") || (sound.value as? String)?.contains("Ansteigend") == true)
        try Self.exportLayout(app, screen: "Wecker › Ton")
        sound.tap()
        let system = app.buttons["iOS-Standard"].firstMatch
        XCTAssertTrue(system.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Morgenlicht"].exists)
        try Self.exportLayout(app, screen: "Wecker › Tonauswahl")
        system.tap()
        eventually("System tone was not selected") {
            sound.label.contains("iOS-Standard") || (sound.value as? String)?.contains("iOS-Standard") == true
        }
        discardChanges()
    }

    func testStandaloneCheckDoesNotRequireFirstStep() {
        openEditor()
        let check = app.switches["Wach-Prüfung"].firstMatch
        scrollTo(check)
        // The switch can be hittable at the very bottom while the newly inserted row
        // is outside the form's visible area and has no accessibility element yet.
        if check.frame.maxY > app.frame.maxY - 180 {
            // Start below the wheel. A drag on the wheel changes the alarm time.
            let origin = app.staticTexts["Keine Challenge"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: -265)),
                         withVelocity: .slow, thenHoldForDuration: 0.3)
            waitUntilScreenIsStable()
        }
        check.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        eventually("Wake check did not switch on") { check.value as? String == "1" }
        let delay = app.descendants(matching: .any)["wake.check.delay"].firstMatch
        XCTAssertTrue(delay.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(delay.value as? String, "5 min")
        replaceStepperValue(delay, text: "17")
        eventually("The typed delay was not applied") { delay.value as? String == "17 min" }
        XCTAssertTrue(app.buttons["Sichern"].isEnabled)
        discardChanges()
    }
}
