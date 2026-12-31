import XCTest

/// The common base of the event probe tests: the scenario of `-TagwerkUITestProbe` follows from the name of the test method (see
/// `scenarios`), so every test starts with the sheet the plan names for it and a fixed clock (9:30).
class EventProbeUITestCase: UITestCase {
    /// The shortened system clock can omit the leading zero of a single-digit hour.
    func clockValue(_ button: XCUIElement) -> String? {
        guard let value = button.value as? String else { return nil }
        return value.count == 4 && value.dropFirst().first == ":" ? "0" + value : value
    }

    /// Test method → scenario of `-TagwerkUITestProbe`. A method that is not listed starts the app without a probe.
    static let scenarios: [String: String] = [
        "testDisplacedBlockIsNamed": "displaced", "testDiscardAndAcceptSitInDifferentBars": "displaced",
        "testFirstHeadingAfterTheInputIsTheSummary": "displaced", "testInputChangeRecomputes": "displaced",
        "testAcceptAsksBeforeWriting": "displaced", "testBackToTheProbeWritesNothing": "displaced",
        "testConfirmedEventAppearsOnItsDayWithUndo": "displaced", "testUndoRemovesTheEvent": "displaced",
        "testProbePreviewAudit": "displaced", "testProbeConfirmAudit": "displaced",
        "testProbePreviewAuditLargestTextAndDark": "displaced", "testProbeConfirmAuditLargestTextAndDark": "displaced",
        "testDeadlineAtRiskIsNamed": "deadline", "testProbeDeadlineAudit": "deadline",
        "testProbeDeadlineAuditLargestTextAndDark": "deadline",
        "testFitsWithoutConsequences": "free", "testAllDayHidesDurationAndTravel": "travel", "testProbeFitsAudit": "free",
        "testManualTravelAcceptsTheSharedRangeAndReturnsToAutomatic": "travel",
        "testEventDurationPresetsUpdateEndAndOverlap": "durationOverlap",
        "testEventDurationCrossesMidnightAtLargestText": "overnightDuration",
        "testProbeFitsAuditLargestTextAndDark": "free",
        "testDayOffSaysItCostsNoWorkingTime": "dayOff", "testProbeDayOffAudit": "dayOff",
        "testCappedRangeNamesTheUncheckedDeadlines": "capped", "testFarDraftNamesTheUncheckedDeadlines": "far",
        "testNoCalendarAccessOffersTheSettings": "unavailable", "testProbeUnavailableAudit": "unavailable",
        "testProbeUnavailableAuditLargestTextAndDark": "unavailable",
        "testWriteFailureKeepsTheInput": "writeFailure", "testProbeWriteFailureAudit": "writeFailure",
        "testProbeWriteFailureAuditLargestTextAndDark": "writeFailure",
        "testAlternativesAreOfferedForADisplacedBlock": "displaced",
        "testChoosingAnAlternativeMovesTheDraftAndWritesNothing": "displaced",
        "testCompareSheetShowsBothAlternatives": "displaced",
        "testAlternativesAudit": "displaced", "testAlternativesAuditInDarkMode": "displaced",
        "testCompareAudit": "displaced", "testCompareAuditInDarkMode": "displaced",
        "testProbeCompareAuditLargestTextAndDark": "displaced",
        "testNoAlternativeOffersToExtendTheSearch": "noAlternative",
        "testNoAlternativeReturnsToTheInput": "noAlternative",
        "testNoAlternativeAudit": "noAlternative", "testNoAlternativeAuditInDarkMode": "noAlternative",
        "testProbeNoAlternativeAuditLargestTextAndDark": "noAlternative",
        "testFitsWithoutConsequencesShowsNoAlternatives": "free",
    ]

    /// The name of the test method of this run ("-[Class testMethod]" → "testMethod").
    private var methodName: String {
        name.split(separator: " ").last.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "]")) } ?? ""
    }

    var sizeArguments: [String] { [] }

    override var extraLaunchArguments: [String] {
        let scenario = Self.scenarios[methodName].map { ["-TagwerkUITestProbe", $0] } ?? []
        return AuditAllowlist.fixedClockArguments + sizeArguments + scenario
    }

    // MARK: Elements

    var sheetBar: XCUIElement { app.navigationBars["Terminprobe"] }
    var summary: XCUIElement { app.descendants(matching: .any)[AccessibilityID.EventProbe.summary].firstMatch }
    var titleField: XCUIElement { app.textFields[AccessibilityID.EventProbe.title] }
    var acceptButton: XCUIElement { app.buttons[AccessibilityID.EventProbe.accept] }
    var discardButton: XCUIElement { app.buttons[AccessibilityID.EventProbe.discard] }

    func waitForWriteFailure(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts["Termin nicht gesichert"].fastWaitForExistence(timeout: Self.timeout),
                      "The failure is not announced", file: file, line: line)
        XCTAssertTrue(app.staticTexts["Der Kalender hat den Termin abgelehnt."].exists,
                      "The calendar failure reason is missing", file: file, line: line)
        XCTAssertFalse(app.buttons[AccessibilityID.EventProbe.confirmWrite].exists,
                       "The failed write can be repeated without a new confirmation", file: file, line: line)
    }

    func waitForProbe(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(sheetBar.fastWaitForExistence(timeout: Self.timeout), "The sheet Terminprobe did not open", file: file, line: line)
    }

    /// The sheet is open and has computed (the sentence that names the result is there).
    func waitForResult(file: StaticString = #filePath, line: UInt = #line) {
        waitForProbe(file: file, line: line)
        if sizeArguments.contains("accessibility5") { revealHeading(summary, file: file, line: line) }
        XCTAssertTrue(summary.fastWaitForExistence(timeout: Self.timeout * 2), "The probe showed no result", file: file, line: line)
    }

    // Form creates the rows below the fold lazily. Stay above the fixed confirmation bar.
    func revealResultRow(_ row: XCUIElement, fullyVisible: Bool = false) {
        waitUntilScreenIsStable()
        let footer = app.staticTexts[AccessibilityID.EventProbe.acceptNote].firstMatch
        for step in 0..<32 {
            // A sliver of a stepper can be hittable while the footer still covers its value.
            if row.exists && row.isHittable && (!fullyVisible || (footer.exists && row.frame.maxY < footer.frame.minY)) { return }
            // Drag in the form gutter, outside the date and time pickers and the fixed footer.
            let bottom = footer.exists ? footer.frame.minY : app.frame.height * 0.65
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(
                CGVector(dx: step.isMultiple(of: 2) ? 22 : 28, dy: bottom - 50))
            let distance = min(200, (bottom - sheetBar.frame.maxY) * 0.55)
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                        withVelocity: .slow, thenHoldForDuration: 0.25)
            waitUntilScreenIsStable()
        }
    }

    /// The form creates these rows lazily. Move the entire heading above the pinned confirmation bar before auditing.
    func revealHeading(_ heading: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        revealResultRow(heading)
        let note = app.staticTexts[AccessibilityID.EventProbe.acceptNote].firstMatch
        guard note.fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("Missing confirmation note", file: file, line: line)
        }
        _ = reveal(heading, file: file, line: line) { (sheetBar.frame.maxY, note.frame.minY) }
    }

    func element(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    func openProbeFromTheMenu(file: StaticString = #filePath, line: UInt = #line) {
        let menu = app.buttons[AccessibilityID.EventProbe.plusMenu]
        XCTAssertTrue(menu.fastWaitForExistence(timeout: Self.timeout), "The menu of the plus button is missing", file: file, line: line)
        menu.tap()
        tapButton("Termin testen", file: file, line: line)
        waitForProbe(file: file, line: line)
    }

    func openNewEventForm(file: StaticString = #filePath, line: UInt = #line) {
        openProbeFromTheMenu(file: file, line: line)
        openEventFormDetails(file: file, line: line)
    }

    func openEventFormDetails(file: StaticString = #filePath, line: UInt = #line) {
        tapButton("Details", file: file, line: line)
        XCTAssertTrue(app.textFields[AccessibilityID.EventEdit.title].fastWaitForExistence(timeout: Self.timeout), "The event form did not open", file: file, line: line)
    }

    func type(_ text: String, into field: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "\(field) is missing", file: file, line: line)
        field.tap()
        field.typeText(text)
    }

    func openConfirmation(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(acceptButton.fastWaitForExistence(timeout: Self.timeout), "The button Übernehmen is missing", file: file, line: line)
        eventually("Übernehmen … stays disabled", file: file, line: line) { acceptButton.isEnabled }
        acceptButton.tap()
        XCTAssertTrue(app.navigationBars["Termin eintragen?"].fastWaitForExistence(timeout: Self.timeout),
                      "The confirmation sheet did not open", file: file, line: line)
    }
}

/// The event probe ("Terminprobe") and the event form it hangs on (plan 2026-12-12-event-probe, strand S3).
final class EventProbeUITests: EventProbeUITestCase {
    // MARK: Entry and discarding (Task 3.3)

    func testPlusMenuOffersNewEventAndProbe() {
        let menu = app.buttons[AccessibilityID.EventProbe.plusMenu]
        XCTAssertTrue(menu.fastWaitForExistence(timeout: Self.timeout), "The menu of the plus button is missing")
        menu.tap()
        XCTAssertTrue(app.buttons["Neuer Termin"].fastWaitForExistence(timeout: Self.timeout), "The entry Neuer Termin is missing")
        XCTAssertFalse(app.buttons["Folgen prüfen"].exists)
        XCTAssertTrue(app.buttons["Termin testen"].exists, "The entry Termin testen is missing")
        tapButton("Neuer Termin")
        let cancel = waitForSystemEventEditor()
        systemEventTimeButton(in: "end-date-picker-cell")
        cancel.tap()
    }

    func testProbeFromThePlusMenuStartsEmpty() {
        openProbeFromTheMenu()
        let value = (titleField.value as? String) ?? ""
        XCTAssertTrue(value.isEmpty || value == "Titel", "The title of a new probe is not empty: \(value)")
        XCTAssertFalse(summary.exists, "A probe without a title already shows a result")
        XCTAssertFalse(acceptButton.isEnabled, "A probe without a title can be accepted")
    }

    private func enterProbeTitleAndWaitForResult() {
        type("Zahnarzt", into: titleField)
        // The form creates the summary row only when it enters the viewport.
        if app.keyboards.firstMatch.exists {
            app.typeText("\n")
            waitUntilGone(app.keyboards.firstMatch)
        }
        waitForResult()
    }

    func testDiscardClosesWithoutAskingAndLeavesNoEvent() {
        openProbeFromTheMenu()
        enterProbeTitleAndWaitForResult()
        discardButton.tap()
        waitUntilGone(sheetBar)
        XCTAssertFalse(app.alerts.firstMatch.exists, "Verwerfen asked a question")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Zahnarzt")).firstMatch
        XCTAssertFalse(entry.exists, "A discarded probe left an event in the day")
        openProbeFromTheMenu()
        let value = (titleField.value as? String) ?? ""
        XCTAssertTrue(value.isEmpty || value == "Titel", "The discarded draft was remembered: \(value)")
    }

    func testSwipeDownDiscards() {
        openProbeFromTheMenu()
        enterProbeTitleAndWaitForResult()
        let start = sheetBar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 600)))
        waitUntilGone(sheetBar)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Zahnarzt")).firstMatch.exists,
                       "A probe that was swiped away left an event in the day")
    }

    func testDisplacedBlockIsNamed() {
        waitForResult()
        let header = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Verdrängt")).firstMatch
        scrollTo(header)
        let block = app.staticTexts[AccessibilityID.EventProbe.displacedBlock].firstMatch
        scrollTo(block)
        XCTAssertEqual(block.label, "Pretest vorbereiten")
        XCTAssertGreaterThan(block.frame.minY, header.frame.minY, "The block is not listed under Verdrängt")
    }

    func testDeadlineAtRiskIsNamed() {
        waitForResult()
        let header = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Gefährdete Fristen")).firstMatch
        scrollTo(header)
        XCTAssertTrue(element(containing: "Klausur Statistik").fastWaitForExistence(timeout: Self.timeout),
                      "The deadline Klausur Statistik is not named")
    }

    func testDiscardAndAcceptSitInDifferentBars() {
        waitForResult()
        XCTAssertTrue(sheetBar.buttons["Verwerfen"].exists, "Verwerfen is not in the navigation bar")
        XCTAssertFalse(sheetBar.buttons["Übernehmen …"].exists, "Übernehmen … sits in the navigation bar")
        XCTAssertTrue(acceptButton.fastWaitForExistence(timeout: Self.timeout), "Übernehmen … is missing")
        XCTAssertGreaterThan(acceptButton.frame.minY, sheetBar.frame.maxY, "Übernehmen … does not sit below the navigation bar")
    }

    func testFirstHeadingAfterTheInputIsTheSummary() {
        waitForResult()
        let location = app.textFields[AccessibilityID.EventProbe.location]
        XCTAssertTrue(location.exists, "The field Ort is missing")
        XCTAssertGreaterThanOrEqual(summary.frame.minY, location.frame.maxY, "The summary does not follow the input")
        for title in ["Verdrängt", "Gefährdete Fristen", "Freie Zeit"] {
            let header = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            if header.exists {
                XCTAssertLessThan(summary.frame.minY, header.frame.minY, "The section \(title) comes before the summary")
            }
        }
    }

    func testInputChangeRecomputes() {
        waitForResult()
        let before = summary.label
        let toggle = app.switches[AccessibilityID.EventProbe.allDay]
        XCTAssertTrue(toggle.fastWaitForExistence(timeout: Self.timeout), "The switch Ganztägig is missing")
        enableSwitchByDragging(toggle)
        eventually("The result did not change after the input changed") { summary.exists && summary.label != before }
    }

    // MARK: Confirming, writing, undoing (Task 3.4)

    func testAcceptAsksBeforeWriting() {
        waitForResult()
        openConfirmation()
        XCTAssertTrue(app.buttons["Trotzdem eintragen"].fastWaitForExistence(timeout: Self.timeout), "Trotzdem eintragen is missing")
        XCTAssertTrue(app.buttons["Zurück zur Probe"].exists, "Zurück zur Probe is missing")
        XCTAssertFalse(app.buttons["Rückgängig"].exists, "Something was written before the confirmation")
    }

    func testBackToTheProbeWritesNothing() {
        waitForResult()
        openConfirmation()
        tapButton("Zurück zur Probe")
        waitUntilGone(app.navigationBars["Termin eintragen?"])
        XCTAssertTrue(sheetBar.exists, "The probe is gone after Zurück zur Probe")
        XCTAssertEqual(titleField.value as? String, "Zahnarzt", "The input was lost")
        XCTAssertTrue(acceptButton.fastWaitForExistence(timeout: Self.timeout), "Übernehmen … is missing after Zurück zur Probe")
        XCTAssertFalse(app.buttons["Rückgängig"].exists, "Something was written")
    }

    func testConfirmedEventAppearsOnItsDayWithUndo() {
        waitForResult()
        openConfirmation()
        tapButton("Trotzdem eintragen")
        waitUntilGone(sheetBar)
        XCTAssertTrue(app.buttons["Rückgängig"].fastWaitForExistence(timeout: Self.timeout), "The capsule with Rückgängig is missing")
        XCTAssertTrue(element(containing: "Termin eingetragen").exists, "The capsule does not say Termin eingetragen")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Zahnarzt")).firstMatch
        XCTAssertTrue(entry.fastWaitForExistence(timeout: Self.timeout), "The event is not in the day view of its day")
    }

    func testUndoRemovesTheEvent() {
        waitForResult()
        openConfirmation()
        tapButton("Trotzdem eintragen")
        waitUntilGone(sheetBar)
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Zahnarzt")).firstMatch
        XCTAssertTrue(entry.fastWaitForExistence(timeout: Self.timeout), "The event is not in the day view of its day")
        tapButton("Rückgängig")
        waitUntilGone(entry)
    }

    func testProbeFromTheEventFormKeepsCalendarAndLocation() {
        openNewEventForm()
        type("Zahnarzt", into: app.textFields[AccessibilityID.EventEdit.title])
        type("Praxis Weber", into: app.textFields[AccessibilityID.EventEdit.location])
        tapButton("Übernehmen")
        waitUntilGone(app.navigationBars["Details"])
        waitForProbe()
        XCTAssertEqual(app.textFields[AccessibilityID.EventProbe.location].value as? String, "Praxis Weber",
                       "The location of the form is not in the probe")
        // The additional travel controls push the result below the fixed confirmation bar.
        scrollTo(summary)
        waitForResult()
        openConfirmation()
        XCTAssertTrue(element(containing: "Praxis Weber").exists, "The confirmation does not name the place")
    }

    func testDiscardFromTheFormReturnsToTheForm() {
        openProbeFromTheMenu()
        type("Zahnarzt", into: titleField)
        tapButton("Details")
        let location = app.textFields[AccessibilityID.EventEdit.location]
        type("Praxis Weber", into: location)
        let details = app.navigationBars["Details"]
        details.swipeDown()
        XCTAssertTrue(details.exists)
        tapButton("Abbrechen")
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(location.value as? String, "Praxis Weber")
        tapButton("Abbrechen")
        tapButton("Verwerfen und schließen")
        waitUntilGone(details)
        waitForProbe()
        XCTAssertEqual(titleField.value as? String, "Zahnarzt")
        let probeLocation = app.textFields[AccessibilityID.EventProbe.location].firstMatch
        revealResultRow(probeLocation)
        XCTAssertTrue(probeLocation.isHittable, "The probe location must be visible after discarding details")
        XCTAssertNotEqual(probeLocation.value as? String, "Praxis Weber")
    }

    func testEventDurationPresetsUpdateEndAndOverlap() {
        waitForProbe()
        openEventFormDetails()
        let start = app.buttons[AccessibilityID.EventEdit.startTime]
        let end = app.buttons[AccessibilityID.EventEdit.endTime]
        let overlap = app.staticTexts[AccessibilityID.EventEdit.overlap]
        let expectedTimes = [(15, "09:00"), (30, "09:15"), (45, "09:30"), (60, "09:45"), (90, "10:15")]

        for (minutes, endTime) in expectedTimes {
            let preset = app.buttons[AccessibilityID.EventEdit.duration(minutes)]
            scrollTo(preset)
            preset.tap()
            eventually("The \(minutes)-minute choice did not update the end") { self.clockValue(end) == endTime }
            XCTAssertTrue(preset.isSelected)
            XCTAssertEqual(clockValue(start), "08:45")
            let message = minutes <= 45 ? "passt in die freie Zeit" : "überschneidet „Teamtreffen“"
            eventually("The overlap hint did not update for \(minutes) minutes") { overlap.exists && overlap.label == message }
        }

        app.buttons[AccessibilityID.EventEdit.duration(45)].tap()
        eventually("Shortening the event did not clear the overlap") { overlap.label == "passt in die freie Zeit" }
    }

    func testEventDurationCanBeOverriddenAndHidesForAllDay() throws {
        waitFor("Sprechstunde")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sprechstunde")).firstMatch
        guard revealInDayView(entry) else { return }
        entry.tap()
        XCTAssertTrue(app.navigationBars["Termin"].fastWaitForExistence(timeout: Self.timeout))
        let edit = app.buttons["Bearbeiten …"].firstMatch
        scrollClearOfNotice(edit, inHalfSheet: true)
        edit.tap()
        XCTAssertTrue(app.navigationBars["Termin bearbeiten"].fastWaitForExistence(timeout: Self.timeout))

        let preset = app.buttons[AccessibilityID.EventEdit.duration(45)]
        let end = app.buttons[AccessibilityID.EventEdit.endTime]
        scrollTo(preset)
        preset.tap()
        eventually("The event did not end at 15:45") { end.value as? String == "15:45" }

        end.tap()
        let minuteWheel = app.pickerWheels.element(boundBy: 1)
        scrollTo(minuteWheel)
        let center = minuteWheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.12, thenDragTo: center.withOffset(CGVector(dx: 0, dy: -45)),
                     withVelocity: .slow, thenHoldForDuration: 0.35)
        eventually("The end time could not be changed manually") {
            guard let value = end.value as? String else { return false }
            return value != "15:45"
        }
        let manualEnd = try XCTUnwrap(end.value as? String)
        dragUntilHittable(end)
        end.tap()
        scrollTo(preset)
        XCTAssertFalse(preset.isSelected)

        let allDay = app.switches[AccessibilityID.EventEdit.allDay]
        dragUntilClearOfBars(allDay, towardsTopWhileAbsent: true, what: "All-day switch")
        setSwitchByDragging(allDay, to: true)
        waitUntilGone(end)
        XCTAssertFalse(app.staticTexts["Termindauer"].exists)
        XCTAssertFalse(preset.exists)
        let lastDay = app.datePickers[AccessibilityID.EventEdit.endDate].firstMatch
        XCTAssertTrue(lastDay.fastWaitForExistence(timeout: Self.timeout))
        dragUntilClearOfBars(allDay, towardsTopWhileAbsent: true, what: "Active all-day switch")
        setSwitchByDragging(allDay, to: false)
        waitUntilGone(lastDay)
        XCTAssertTrue(end.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(end.value as? String, manualEnd)
    }

    func testUnchangedEventDetailsCloseWithoutConfirmation() {
        openNewEventForm()
        tapButton("Abbrechen")
        waitUntilGone(app.navigationBars["Details"])
        waitForProbe()
    }

    func testWriteFailureKeepsTheInput() {
        waitForResult()
        openConfirmation()
        tapButton("Trotzdem eintragen")
        waitForWriteFailure()
        tapButton("OK")
        waitUntilGone(app.navigationBars["Termin eintragen?"])
        XCTAssertTrue(sheetBar.exists, "The probe closed after the failure")
        XCTAssertEqual(titleField.value as? String, "Zahnarzt", "The input was lost after the failure")
    }

    // MARK: Special states (Task 3.5)

    func testFitsWithoutConsequences() {
        waitForResult()
        XCTAssertTrue(summary.label.contains("Passt ohne Folgen"), "The result is not Passt ohne Folgen: \(summary.label)")
        openConfirmation()
        XCTAssertTrue(app.buttons["Termin eintragen"].fastWaitForExistence(timeout: Self.timeout),
                      "Without consequences the button is Termin eintragen")
    }

    func testDayOffSaysItCostsNoWorkingTime() {
        waitForResult()
        XCTAssertTrue(summary.label.contains("Kein Arbeitstag"), "The day off is not named: \(summary.label)")
        XCTAssertTrue(element(containing: "keine Arbeitszeit").fastWaitForExistence(timeout: Self.timeout),
                      "The text does not say that the event costs no working time")
    }

    func testNoCalendarAccessOffersTheSettings() {
        waitForProbe()
        XCTAssertTrue(app.buttons[AccessibilityID.EventProbe.openSettings].fastWaitForExistence(timeout: Self.timeout),
                      "Einstellungen öffnen is missing")
        XCTAssertFalse(acceptButton.exists, "Übernehmen … is offered without calendar access")
        XCTAssertTrue(discardButton.label == "Schließen", "The sheet does not offer Schließen: \(discardButton.label)")
    }

    func testCappedRangeNamesTheUncheckedDeadlines() {
        waitForResult()
        let note = app.descendants(matching: .any)[AccessibilityID.EventProbe.coverageNote].firstMatch
        scrollTo(note)
        XCTAssertTrue(note.label.contains("Fristen nach dem"), "The note does not name the unchecked deadlines: \(note.label)")
    }

    func testFarDraftNamesTheUncheckedDeadlines() {
        waitForResult()
        let note = app.descendants(matching: .any)[AccessibilityID.EventProbe.coverageNote].firstMatch
        scrollTo(note)
        XCTAssertTrue(note.label.contains("Fristen vor dem"), "The note does not name the unchecked deadlines: \(note.label)")
    }

    func testAllDayHidesDurationAndTravel() {
        waitForProbe()
        let noTravel = app.switches[AccessibilityID.EventProbe.noTravel]
        XCTAssertTrue(noTravel.fastWaitForExistence(timeout: Self.timeout), "The timed draft must offer travel settings")
        XCTAssertTrue(app.descendants(matching: .any)[AccessibilityID.EventProbe.duration].firstMatch.exists, "The duration is missing for a timed draft")
        enableSwitchByDragging(app.switches[AccessibilityID.EventProbe.allDay])
        waitUntilGone(app.descendants(matching: .any)[AccessibilityID.EventProbe.duration].firstMatch)
        waitUntilGone(noTravel)
        XCTAssertFalse(app.descendants(matching: .any)[AccessibilityID.EventProbe.travelMinutes].firstMatch.exists)
    }

    func testManualTravelAcceptsTheSharedRangeAndReturnsToAutomatic() {
        waitForProbe()
        let stepper = app.descendants(matching: .any)[AccessibilityID.EventProbe.travelMinutes].firstMatch
        let noTravel = app.switches[AccessibilityID.EventProbe.noTravel]
        revealResultRow(stepper, fullyVisible: true)
        XCTAssertEqual(stepper.value as? String, "automatisch")

        replaceStepperValue(stepper, text: "152")
        eventually("The rounded travel time is not shown in the preview") {
            stepper.value as? String == "150 min" && self.element(containing: "150 min je Weg").exists
        }

        revealResultRow(stepper, fullyVisible: true)
        replaceStepperValue(stepper, text: "180")
        eventually("The maximum travel time is not shown in the preview") {
            stepper.value as? String == "180 min" && self.element(containing: "180 min je Weg").exists
        }

        revealResultRow(stepper, fullyVisible: true)
        replaceStepperValue(stepper, text: "0")
        eventually("Zero did not restore automatic travel") {
            stepper.value as? String == "automatisch"
                && self.element(containing: "Fahrzeit unbekannt: ohne Fahrzeit gerechnet.").exists
        }

        revealResultRow(noTravel, fullyVisible: true)
        enableSwitchByDragging(noTravel)
        eventually("The no-travel switch did not remove the manual input") {
            noTravel.value as? String == "1" && !stepper.exists
                && self.element(containing: "Ohne Fahrzeit gerechnet.").exists
        }
        tapSettingsSwitch(noTravel)
        eventually("Switching no-travel off did not restore automatic travel") {
            noTravel.value as? String == "0" && stepper.value as? String == "automatisch"
        }
    }

    // MARK: Accessibility audits (one launch each, design TP1, TP2b, TP3a, c, d, e)

    func testProbePreviewAudit() throws {
        waitForResult()
        try AuditAllowlist.audit(app, screen: "Terminprobe › Vorschau", for: .all)
    }

    func testProbeDeadlineAudit() throws {
        waitForResult()
        try AuditAllowlist.audit(app, screen: "Terminprobe › Frist gefährdet", for: .all)
    }

    func testProbeConfirmAudit() throws {
        waitForResult()
        openConfirmation()
        try AuditAllowlist.audit(app, screen: "Terminprobe › Bestätigung", for: .all)
    }

    func testProbeFitsAudit() throws {
        waitForResult()
        try AuditAllowlist.audit(app, screen: "Terminprobe › Passt ohne Folgen", for: .all)
    }

    func testProbeUnavailableAudit() throws {
        waitForProbe()
        XCTAssertTrue(app.buttons[AccessibilityID.EventProbe.openSettings].fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "Terminprobe › Kein Zugriff", for: .all)
    }

    func testProbeWriteFailureAudit() throws {
        waitForResult()
        openConfirmation()
        tapButton("Trotzdem eintragen")
        waitForWriteFailure()
        try AuditAllowlist.audit(app, screen: "Terminprobe › Schreibfehler", for: .all)
    }

    func testProbeDayOffAudit() throws {
        waitForResult()
        try AuditAllowlist.audit(app, screen: "Terminprobe › Kein Arbeitstag", for: .all)
    }

    func testEventFormWithLocationAudit() throws {
        openNewEventForm()
        type("Zahnarzt", into: app.textFields[AccessibilityID.EventEdit.title])
        type("Praxis Weber", into: app.textFields[AccessibilityID.EventEdit.location])
        if app.keyboards.firstMatch.exists {
            app.typeText("\n")
            waitUntilGone(app.keyboards.firstMatch)
        }
        waitUntilScreenIsStable()
        for (dayID, timeID) in [(AccessibilityID.EventEdit.startDate, AccessibilityID.EventEdit.startTime),
                                (AccessibilityID.EventEdit.endDate, AccessibilityID.EventEdit.endTime)] {
            let day = app.buttons[dayID].firstMatch
            let time = app.buttons[timeID].firstMatch
            guard day.exists, time.exists else { return XCTFail("Missing schedule control") }
            XCTAssertEqual(day.frame.midY, time.frame.midY, accuracy: 3)
            XCTAssertLessThanOrEqual(day.frame.maxX, time.frame.minX)
            XCTAssertFalse((day.value as? String ?? "").isEmpty)
            XCTAssertFalse((time.value as? String ?? "").isEmpty)
            XCTAssertNotEqual(day.label, time.label)
        }
        // A reminder row can have only its top two points visible at the bottom of the sheet.
        let reminder = app.buttons["15 Minuten vorher"].firstMatch
        if reminder.exists, reminder.frame.minY < app.frame.maxY, reminder.frame.maxY > app.frame.maxY {
            dragPageSlowly(by: app.frame.maxY - reminder.frame.maxY - 44)
            waitUntilScreenIsStable()
        }
        try AuditAllowlist.audit(app, screen: "Neuer Termin › mit Ort", for: .all)
    }

    // MARK: Field "Ort" (TP-E12a)

    func testNewEventKeepsItsLocation() {
        let title = "Ortprobe"
        let location = "Praxis Weber"
        openNewEventForm()
        type(title, into: app.textFields[AccessibilityID.EventEdit.title])
        type(location, into: app.textFields[AccessibilityID.EventEdit.location])
        tapButton("Übernehmen")
        waitUntilGone(app.navigationBars["Details"])
        openConfirmation()
        tapButton(AccessibilityID.EventProbe.confirmWrite)
        waitUntilGone(sheetBar)
        // The event is in the day; its detail sheet leads to the form.
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        guard revealInDayView(entry) else { return }
        entry.tap()
        XCTAssertTrue(app.navigationBars["Termin"].fastWaitForExistence(timeout: Self.timeout), "The saved event did not open")
        let edit = app.buttons["Bearbeiten …"].firstMatch
        scrollClearOfNotice(edit, inHalfSheet: true)
        edit.tap()
        let field = app.textFields[AccessibilityID.EventEdit.location]
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "The field Ort is missing in the form of the saved event")
        XCTAssertEqual(field.value as? String, location, "The location was not kept")
    }
}

/// The event probe in the largest text size (AX5) and dark mode: clipped text and contrast. Nightly only, like the other AX5 variants.
final class EventProbeLargeTextUITests: EventProbeUITestCase {
    override var sizeArguments: [String] { ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] }

    func testEventDurationCrossesMidnightAtLargestText() throws {
        waitForProbe()
        openEventFormDetails()
        let bar = app.navigationBars["Details"]
        let endDay = app.buttons[AccessibilityID.EventEdit.endDate]
        let endTime = app.buttons[AccessibilityID.EventEdit.endTime]
        scrollTo(endDay)
        let sameDay = try XCTUnwrap(endDay.value as? String)
        let first = app.buttons[AccessibilityID.EventEdit.duration(15)]
        let last = app.buttons[AccessibilityID.EventEdit.duration(90)]
        scrollTo(last)
        guard reveal(last, bounds: { (bar.frame.maxY, app.frame.maxY) }) else { return }
        XCTAssertTrue(first.exists)
        XCTAssertGreaterThan(last.frame.minY, first.frame.minY)
        XCTAssertGreaterThanOrEqual(last.frame.height, Self.minimumTapTarget)
        XCTAssertEqual(last.label, "90 Minuten")
        last.tap()
        XCTAssertTrue(last.isSelected)

        dragUntilClearOfBars(endDay, towardsTopWhileAbsent: true, what: "End date after choosing a duration")
        let nextDay = try XCTUnwrap(endDay.value as? String)
        XCTAssertNotEqual(nextDay, sameDay)
        XCTAssertEqual(clockValue(endTime), "00:50")
        tapButton("Übernehmen")
        waitUntilGone(bar)
        waitForProbe()
        openEventFormDetails()
        scrollTo(endTime)
        XCTAssertEqual(endDay.value as? String, nextDay)
        XCTAssertEqual(clockValue(endTime), "00:50")
    }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: "AX5/dark " + screen, for: [.textClipped, .contrast])
    }

    func testProbePreviewAuditLargestTextAndDark() throws {
        waitForResult()
        try audit("Terminprobe › Vorschau")
    }

    func testProbeDeadlineAuditLargestTextAndDark() throws {
        waitForResult()
        try audit("Terminprobe › Frist gefährdet")
    }

    func testProbeConfirmAuditLargestTextAndDark() throws {
        waitForResult()
        openConfirmation()
        try audit("Terminprobe › Bestätigung")
    }

    func testProbeFitsAuditLargestTextAndDark() throws {
        waitForResult()
        try audit("Terminprobe › Passt ohne Folgen")
    }

    func testProbeUnavailableAuditLargestTextAndDark() throws {
        waitForProbe()
        revealResultRow(app.buttons[AccessibilityID.EventProbe.openSettings])
        XCTAssertTrue(app.buttons[AccessibilityID.EventProbe.openSettings].fastWaitForExistence(timeout: Self.timeout))
        try audit("Terminprobe › Kein Zugriff")
    }

    func testProbeCompareAuditLargestTextAndDark() throws {
        openProbeAlternativesComparison()
        try audit("Terminprobe › Alternativen vergleichen")
        let choices = app.buttons.matching(identifier: AccessibilityID.EventProbe.Alternatives.comparisonChoice)
        guard choices.count == 2 else { return XCTFail("Both time alternatives must be reachable") }
        let first = choices.element(boundBy: 0)
        let second = choices.element(boundBy: 1)
        scrollTo(first)
        XCTAssertGreaterThan(first.frame.width, app.frame.width / 2)
        XCTAssertGreaterThan(second.frame.minY, first.frame.maxY)
        try Self.exportLayout(app, screen: "AX5/dark Terminprobe › Erste Alternative")
        scrollTo(second)
        XCTAssertTrue(second.isHittable)
        try Self.exportLayout(app, screen: "AX5/dark Terminprobe › Zweite Alternative")
    }

    func testProbeNoAlternativeAuditLargestTextAndDark() throws {
        waitForResult()
        let title = app.staticTexts["Keine Alternative gefunden"].firstMatch
        revealHeading(title)
        XCTAssertTrue(title.isHittable, "The empty search result is outside the visible form")
        try audit("Terminprobe › Keine Alternative gefunden")
    }

    func testProbeWriteFailureAuditLargestTextAndDark() throws {
        waitForResult()
        openConfirmation()
        let write = app.buttons[AccessibilityID.EventProbe.confirmWrite]
        revealResultRow(write)
        XCTAssertEqual(write.label, "Trotzdem eintragen")
        write.tap()
        waitForWriteFailure()
        try audit("Terminprobe › Schreibfehler")
    }
}
