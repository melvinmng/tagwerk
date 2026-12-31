import XCTest

/// Check the destination title and audit the settled page, without triggering a save, permission request or network call.
class SecondaryLayoutTestCase: UITestCase {
    override var launchesInSetUp: Bool { false }

    func inspect(_ page: String, title: String, largeText: Bool = false, auditInitialScreen: Bool = true) throws {
        let appearance = largeText ? ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] : []
        let demo = ["planResult", "planDiscussion"].contains(page) ? ["-TagwerkDemoAI"] : []
        let contacts = page == "gitHubContacts" ? ["-TagwerkUITestGitHubTasks", "-TagwerkUITestGitHubWaiting", "-TagwerkUITestFriends"] : []
        let launch = Self.morningClockArguments + demo + contacts
        launchApp(extraArguments: launch + ["-TagwerkUITestFinance", "-TagwerkUITestScreen", "layout.\(page)"] + appearance)
        let marker: XCUIElement
        switch page {
        case "monthTasks": marker = app.searchFields.firstMatch
        case "morningRecord":
            marker = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Kein Brain Dump an diesem Tag.")).firstMatch
        case "morningGratitude": marker = app.buttons["notes.gratitudeCard"].firstMatch
        default: marker = app.navigationBars[title].firstMatch
        }
        guard marker.fastWaitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing destination \(title) for \(page)")
            return
        }
        if page == "planResult" {
            // The same suggestion is also on the calendar underneath the sheet.
            let rows = app.descendants(matching: .any).matching(identifier: "suggestion.row")
            eventually("The planning result did not show the open suggestion") {
                rows.allElementsBoundByIndex.contains { $0.isHittable && $0.label.contains("quarterly progress report") }
            }
        } else if page == "planDiscussion" {
            XCTAssertTrue(app.staticTexts["Complete the quarterly progress report for the entire project"].firstMatch.exists)
        }
        if page.hasSuffix("Consent") || page == "assistantNotes" {
            let close = app.buttons["consent.close"].firstMatch
            XCTAssertTrue(close.isHittable, "The disclosure cannot be dismissed at the top")
            XCTAssertEqual(close.label, "Schließen")
        }
        if auditInitialScreen {
            let screen = page.hasPrefix("proposal") ? "Vorschlag › \(page)" : "Details › \(title)"
            try AuditAllowlist.audit(app, screen: screen, for: [.textClipped])
        }
    }
}

final class AgendaToolsLayoutUITests: SecondaryLayoutTestCase {
    func testTaskConflictShowsBothResolutionsAtLargeText() throws {
        try inspect("taskConflict", title: "Aufgabe", largeText: true)
        let keep = app.buttons["Meine Werte übernehmen"].firstMatch
        let reload = app.buttons["Neu laden"].firstMatch
        scrollTo(keep, maxSwipes: 16)
        scrollTo(reload)
        XCTAssertLessThanOrEqual(keep.frame.maxY, reload.frame.minY)
        try Self.exportLayout(app, screen: "Aufgabe › Konflikt › Aktionen")
    }

    func testMissingDeadlineKeepsItsTitleWhenPickingAReplacement() throws {
        try inspect("orphanedMark", title: "Deadlines", largeText: true)
        let choose = app.buttons["deadline.reassign"].firstMatch
        let remove = app.buttons["deadline.removeMark"].firstMatch
        scrollTo(choose)
        XCTAssertGreaterThanOrEqual(choose.frame.height, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(remove.frame.height, Self.minimumTapTarget)
        XCTAssertFalse(choose.frame.intersects(remove.frame))
        choose.tap()
        XCTAssertTrue(app.navigationBars["Termin wählen"].fastWaitForExistence(timeout: Self.timeout))
        let original = app.staticTexts["deadline.original"].firstMatch
        XCTAssertTrue(original.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(original.label, "Complete the quarterly progress report for the entire project")
        let search = adaptiveListSearchField
        guard search.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing appointment search") }
        waitUntilScreenIsStable()
        XCTAssertGreaterThan(search.frame.width, app.frame.width * 0.5)
        XCTAssertLessThanOrEqual(search.frame.maxY, original.frame.minY)
        try AuditAllowlist.audit(app, screen: "Details › Deadline neu zuordnen", for: [.textClipped])
    }

    func testMissingDeadlineFindsReplacementByCalendarName() {
        launchApp(extraArguments: Self.morningClockArguments + [
            "-TagwerkUITestScreen", "layout.orphanedMark", "-TagwerkUITestTextSize", "accessibility3"
        ])
        tapButton("deadline.reassign")
        let search = adaptiveListSearchField
        guard search.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing replacement search") }
        let original = app.staticTexts["deadline.original"].firstMatch
        let result = eventChoice(containing: "Abgabe Kurzbericht")
        search.tap()
        search.typeText("demo uni\n")
        XCTAssertTrue(result.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(original.exists)

        tapButton("Suche leeren")
        search.tap()
        search.typeText("sprechstunde\n")
        XCTAssertTrue(eventChoice(containing: "Sprechstunde").fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(result.fastWaitForNonExistence(timeout: Self.timeout))
    }

    func testPlanningHistory() throws {
        try inspect("planningHistory", title: "Diagnose")
        verifyPlanningTimestamp()
        XCTAssertTrue(app.staticTexts["Sample · Extended planning"].firstMatch.exists)
        tapButton("Nächste KI-Planung lokal prüfen")
        let cancel = app.buttons["Lokale Prüfung abbrechen"].firstMatch
        XCTAssertTrue(cancel.fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "Details › Lokale Prüfung", for: [.textClipped])
        cancel.tap()
        XCTAssertTrue(app.buttons["Nächste KI-Planung lokal prüfen"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testPlanningHistoryAtLargeText() throws {
        try inspect("planningHistory", title: "Diagnose", largeText: true)
        verifyPlanningTimestamp()
        try AuditAllowlist.audit(app, screen: "Details › Diagnose › Zeitpunkt", for: [.textClipped])
    }

    private func verifyPlanningTimestamp() {
        let timestamp = app.staticTexts["diagnostics.timestamp"].firstMatch
        scrollTo(timestamp)
        XCTAssertTrue(timestamp.label.contains("9:30"), "The log must include the complete time")
        XCTAssertGreaterThanOrEqual(timestamp.frame.minX, app.frame.minX)
        XCTAssertLessThanOrEqual(timestamp.frame.maxX, app.frame.maxX)
    }

    func testLeftovers() throws {
        try inspect("leftovers", title: "Unerledigtes verschieben", largeText: true)
        let action = app.buttons["Alles auf morgen"].firstMatch
        XCTAssertTrue(action.fastWaitForExistence(timeout: Self.timeout))
        scrollTo(action)
        eventually("The move action must expose both the deadline warning and the capacity to VoiceOver") {
            guard let preview = action.value as? String else { return false }
            return preview.contains("1 Aufgabe würde nach ihrem Fälligkeitstag eingeplant.") && preview.contains("frei")
        }
    }
    func testMonthTasks() throws { try inspect("monthTasks", title: "Aufgabe im Monat einplanen") }
    func testMorningRecord() throws { try inspect("morningRecord", title: "Tagesstart im Archiv") }
    func testMorningGratitudeAtLargeText() throws {
        try inspect("morningGratitude", title: "Dankbarkeit im Archiv", largeText: true)
        let card = app.buttons["notes.gratitudeCard"].firstMatch
        XCTAssertTrue(card.label.contains("An early walk before the rest of the city woke up"))
        XCTAssertTrue(card.label.contains("A quiet evening"))
        XCTAssertGreaterThanOrEqual(card.frame.minX, app.frame.minX)
        XCTAssertLessThanOrEqual(card.frame.maxX, app.frame.maxX)
    }
    func testDueDate() throws { try inspect("dueDate", title: "Fälligkeit ändern") }
    func testPlanDate() throws { try inspect("planDate", title: "Einplanen", largeText: true) }
    func testBulkDate() throws {
        try inspect("bulkDate", title: "Datum wählen")
        let date = app.datePickers.firstMatch.buttons.firstMatch
        XCTAssertTrue(date.isHittable, "The selected date must open the calendar")
    }
    func testPlanResult() throws {
        try inspect("planResult", title: "Ergebnis der Planung")
        let title = onScreenElement("suggestion.row")
        let slot = onScreenElement("suggestion.placement")
        XCTAssertTrue(slot.label.hasSuffix(" · 13:00–14:00"))
        XCTAssertLessThanOrEqual(title.frame.maxY, slot.frame.minY + 1)
        let accept = onScreen(label: "Übernehmen")
        let dismiss = onScreen(label: "Verwerfen")
        XCTAssertGreaterThan(title.frame.width, app.frame.width * 0.6)
        XCTAssertLessThan(slot.frame.maxY, min(accept.frame.minY, dismiss.frame.minY))
        XCTAssertFalse(accept.frame.intersects(dismiss.frame))
        XCTAssertGreaterThanOrEqual(accept.frame.height, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(dismiss.frame.height, Self.minimumTapTarget)
    }

    func testCompleteProposalCanBeReviewedBeforeAcceptance() throws {
        // The initial planDiscussion screen is already audited for text clipping in testPlanDiscussion.
        try inspect("planDiscussion", title: "Alle Vorschläge besprechen", auditInitialScreen: false)
        let discussion = app.navigationBars["Alle Vorschläge besprechen"].firstMatch
        discussion.buttons["Fertig"].firstMatch.tap()
        XCTAssertTrue(discussion.fastWaitForNonExistence(timeout: Self.timeout))

        // There is no "Nicht eingeplant" link for a plan that fits. The summary still opens all proposals.
        let results = onScreenElement("planning.results", revealingByScrollingUp: true)
        XCTAssertTrue(results.label.contains("1 Vorschlag"))
        XCTAssertGreaterThanOrEqual(results.frame.height, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "Planen › Vollständig eingeplant")
        results.tap()
        XCTAssertTrue(app.navigationBars["Ergebnis der Planung"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts["Nicht eingeplant"].exists)
        onScreenElement("suggestion.row").tap()
        XCTAssertTrue(app.navigationBars["Vorschlag"].fastWaitForExistence(timeout: Self.timeout))
        let accept = app.buttons[AccessibilityID.DayPlanner.detailAccept].firstMatch
        let discard = app.buttons[AccessibilityID.DayPlanner.detailReject].firstMatch
        XCTAssertTrue(accept.isHittable && discard.isHittable)
        XCTAssertGreaterThanOrEqual(accept.frame.height, Self.minimumTapTarget)
        XCTAssertGreaterThanOrEqual(discard.frame.height, Self.minimumTapTarget)
        XCTAssertLessThan(accept.frame.maxX, discard.frame.minX)
        try AuditAllowlist.audit(app, screen: "Planen › Einzelner Vorschlag", for: [.textClipped])
        let field = app.textFields["followUp.message"].firstMatch
        scrollTo(field)
        field.tap()
        field.typeText("Lieber später am Nachmittag")
        let send = app.buttons["followUp.send"].firstMatch
        eventually("The decision buttons must give the keyboard and send action enough room") {
            let keyboard = self.app.keyboards.firstMatch
            return !accept.exists && !discard.exists && keyboard.exists && send.isHittable && send.isEnabled
                && send.frame.maxY + 6 <= keyboard.frame.minY && field.frame.maxY + 6 <= keyboard.frame.minY
        }
        try Self.exportLayout(app, screen: "Planen › Einzelner Vorschlag mit Tastatur")
    }

    func testPlanResultLargeText() throws {
        try inspect("planResult", title: "Ergebnis der Planung", largeText: true)
        let accept = app.buttons["Übernehmen"].firstMatch
        let dismiss = app.buttons["Verwerfen"].firstMatch
        scrollTo(accept)
        scrollTo(dismiss)
        waitUntilScreenIsStable()
        XCTAssertTrue(accept.isHittable && dismiss.isHittable)
        XCTAssertLessThan(accept.frame.maxY, dismiss.frame.minY)
        XCTAssertGreaterThan(dismiss.frame.width, app.frame.width * 0.6)
        try Self.exportLayout(app, screen: "AX3/dark Ergebnis der Planung › Entscheidungen")
    }

    func testPlanDiscussion() throws {
        try inspect("planDiscussion", title: "Alle Vorschläge besprechen")
        for text in ["Alles früher am Tag", "Weniger am Abend", "Gleichmäßiger verteilen"] {
            let option = app.buttons[text].firstMatch
            XCTAssertTrue(option.isHittable)
            XCTAssertGreaterThanOrEqual(option.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(option.frame.maxX, app.frame.maxX)
        }
        let message = app.textFields["followUp.message"].firstMatch
        let send = app.buttons["followUp.send"].firstMatch
        XCTAssertFalse(send.isEnabled)
        message.tap()
        message.typeText("Bitte erst ab 10 Uhr")
        eventually("Keep the send action above the keyboard") {
            let keyboard = self.app.keyboards.firstMatch
            return keyboard.exists && send.isHittable && send.isEnabled && send.frame.maxY <= keyboard.frame.minY
        }
        try Self.exportLayout(app, screen: "Details › Planung besprechen mit Tastatur")
    }
    func testWorkingHours() throws {
        try inspect("workingHours", title: "Arbeitszeit an diesem Tag")
        let reset = app.buttons["Auf Wochenplan zurücksetzen"].firstMatch
        XCTAssertTrue(reset.isHittable)
        XCTAssertLessThanOrEqual(reset.frame.maxY, app.frame.height)
    }

    func testWorkingHoursLargeText() throws {
        try inspect("workingHours", title: "Arbeitszeit an diesem Tag", largeText: true)
        let reset = app.buttons["Auf Wochenplan zurücksetzen"].firstMatch
        scrollTo(reset)
        XCTAssertTrue(reset.isHittable)
        try Self.exportLayout(app, screen: "AX3/dark Arbeitszeit › Zurücksetzen")
    }
    func testMoveBlock() throws { try inspect("moveBlock", title: "Auf anderen Tag") }

    func testMoveBlockUpdatesWarningWhenSwitchingDays() {
        launchApp(extraArguments: ["-TagwerkUITestNow", "2026-11-16T09:30", "-TagwerkUITestScreen", "layout.moveBlock"])
        let warning = app.staticTexts["moveBlock.warning"].firstMatch
        onScreen(label: "Morgen").tap()
        eventually("Tomorrow's overlapping event must be named") { warning.exists && warning.label.contains("Teamtreffen") }
        XCTAssertTrue(onScreen(label: "Verschieben").isEnabled)
        onScreen(label: "Nächster Montag").tap()
        eventually("The warning must disappear on a free day") { !warning.exists }
    }

    func testMoveBlockKeepsTheSelectedDayWhenTheEventIsMissing() {
        // The layout fixture presents a block with no corresponding event in the calendar.
        launchApp(extraArguments: ["-TagwerkUITestNow", "2026-11-16T09:30", "-TagwerkUITestScreen", "layout.moveBlock"])
        let preview = app.staticTexts["moveBlock.preview"].firstMatch
        let error = app.staticTexts["Diesen Termin gibt es nicht mehr."].firstMatch
        XCTAssertTrue(preview.fastWaitForExistence(timeout: Self.timeout))
        onScreen(label: "Nächster Montag").tap()
        eventually("On Monday the shortcut must advance a full week") { preview.label.contains("23.") }
        onScreen(label: "Morgen").tap()
        eventually("Tomorrow must be relative to today, even after selecting Monday") { preview.label.contains("17.") }
        let selected = preview.label
        XCTAssertFalse(error.exists)

        let move = onScreen(label: "Verschieben")
        move.tap()
        XCTAssertTrue(error.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(preview.label, selected)
        XCTAssertTrue(move.isEnabled && move.isHittable)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testPrepare() throws {
        try inspect("prepare", title: "Vorbereitung", largeText: true)
        let deadline = app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@", "Complete the quarterly progress report for the entire project"
        )).firstMatch
        XCTAssertTrue(deadline.exists && deadline.isHittable)
        XCTAssertGreaterThan(deadline.frame.height, 60)
        let action = app.buttons["Termin zuordnen"].firstMatch
        XCTAssertTrue(action.isHittable)
        XCTAssertGreaterThanOrEqual(action.frame.height, Self.minimumTapTarget)
        action.tap()
        XCTAssertTrue(app.navigationBars["Termin wählen"].fastWaitForExistence(timeout: Self.timeout))
    }
    func testLinkEvent() throws { try inspect("linkEvent", title: "Termin wählen") }

    func testPreparationFindsEventsByCalendarNameAndStillOffersSeriesChoices() {
        launchApp(extraArguments: Self.morningClockArguments + [
            "-TagwerkUITestScreen", "layout.linkEvent", "-TagwerkUITestTextSize", "accessibility3"
        ])
        let search = adaptiveListSearchField
        guard search.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing preparation search") }
        search.tap()
        search.typeText("demo uni\n")
        let result = eventChoice(containing: "Abgabe Kurzbericht")
        XCTAssertTrue(result.fastWaitForExistence(timeout: Self.timeout))

        tapButton("Suche leeren")
        search.tap()
        search.typeText("sport\n")
        let recurring = eventChoice(containing: "Sport")
        XCTAssertTrue(recurring.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(result.fastWaitForNonExistence(timeout: Self.timeout))
        recurring.tap()
        XCTAssertTrue(app.buttons["Nur diesen Termin"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Alle bis zur Deadline"].exists)
    }

    private func eventChoice(containing title: String) -> XCUIElement {
        app.buttons.matching(identifier: "eventPicker.result")
            .matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    func testLinkDeadline() throws {
        try inspect("linkDeadline", title: "Deadline wählen")
        let picker = app.navigationBars["Deadline wählen"].firstMatch
        let cancel = picker.buttons["Abbrechen"].firstMatch
        XCTAssertTrue(cancel.isHittable, "The deadline picker must have a way back without linking an event")
        cancel.tap()
        XCTAssertTrue(picker.fastWaitForNonExistence(timeout: Self.timeout))
    }

    func testLinkDeadlineSearchesTitlesAndCalendarsAndRestoresTargetsWhenCleared() {
        launchApp(extraArguments: Self.morningClockArguments + ["-TagwerkUITestScreen", "layout.linkDeadline"])
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        // Planning may still expose a button for the same task behind the picker.
        let results = app.buttons.matching(identifier: "deadlinePicker.result")
        let exam = results.matching(NSPredicate(format: "label BEGINSWITH %@", "Klausur Statistik")).firstMatch
        let task = results.matching(NSPredicate(format: "label BEGINSWITH %@", "Pretest vorbereiten")).firstMatch
        XCTAssertTrue(task.fastWaitForExistence(timeout: Self.timeout))

        field.tap()
        field.typeText("statistik")
        XCTAssertTrue(exam.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(task.fastWaitForNonExistence(timeout: Self.timeout))

        replaceText(of: field, with: "zzznichtgefunden")
        let noResults = app.staticTexts["Keine Treffer für „zzznichtgefunden“."].firstMatch
        XCTAssertTrue(noResults.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(exam.fastWaitForNonExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts["Keine Deadline nach diesem Termin"].exists)

        replaceText(of: field, with: "demo uni")
        XCTAssertTrue(exam.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(task.fastWaitForNonExistence(timeout: Self.timeout))

        let clear = field.buttons.matching(NSPredicate(format: "label IN %@", ["Text löschen", "Clear text"])).firstMatch
        XCTAssertTrue(clear.isHittable)
        clear.tap()
        XCTAssertTrue(task.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(noResults.fastWaitForNonExistence(timeout: Self.timeout))
    }

    func testLinkDeadlineShowsMissingTargetsEvenWithAQuery() {
        launchApp(extraArguments: Self.morningClockArguments + ["-TagwerkUITestScreen", "layout.linkDeadlineWithoutTargets"])
        let noTargets = app.staticTexts["Keine Deadline nach diesem Termin"].firstMatch
        XCTAssertTrue(noTargets.fastWaitForExistence(timeout: Self.timeout))
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("statistik")
        XCTAssertTrue(noTargets.exists)
        XCTAssertFalse(app.staticTexts["Keine Treffer für „statistik“."].exists)
    }

    func testLinkTask() throws { try inspect("linkTask", title: "Aufgabe wählen") }
    func testRecurringEffort() throws { try inspect("recurringEffort", title: "Aufwand", largeText: true) }
    func testRecurrence() throws {
        try inspect("recurrence", title: "Wiederholung")
        let weekly = app.buttons["Wöchentlich"].firstMatch
        let never = app.buttons["Nie"].firstMatch
        XCTAssertTrue(never.isSelected)
        let top = weekly.frame.minY
        weekly.tap()
        eventually("Missing weekly preset") { weekly.isSelected && !never.isSelected }
        waitUntilScreenIsStable()
        XCTAssertEqual(weekly.frame.minY, top, accuracy: 2)
        try Self.exportLayout(app, screen: "Details › Wöchentliche Wiederholung")
        never.tap()
        eventually("Missing disabled recurrence") { never.isSelected && !weekly.isSelected }
    }
}

final class CaptureToolsLayoutUITests: SecondaryLayoutTestCase {
    func testDailyLogAtLargeText() throws {
        launchApp(extraArguments: Self.morningClockArguments + ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"])
        tab("Erfassen")
        let jump = app.buttons["Tagesprotokoll"].firstMatch
        _ = scrollClearOfTabBar(jump, maxSwipes: 16)
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "AX3-dark-Erfassen-Einträge")
        jump.tap()
        let meal = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "2 Brötchen mit Käse")).firstMatch
        eventually("The daily log did not scroll to the first meal") { meal.exists && meal.isHittable }
        XCTAssertTrue(meal.label.contains("kcal"), "The estimate must remain associated with the meal")
        try AuditAllowlist.audit(app, screen: "AX3/dark Erfassen › Tagesprotokoll", for: [.textClipped])
    }

    func testMealItem() throws { try inspect("mealItem", title: "Muesli", largeText: true) }
    func testFoodPortion() throws { try inspect("foodPortion", title: "Menge", largeText: true) }
    func testWaterEdit() throws {
        try inspect("waterEdit", title: "Wasser", largeText: true)
        let pickerID = AccessibilityID.Capture.drinkDate
        for id in ["\(pickerID).date", "\(pickerID).time"] {
            let control = app.datePickers[id].firstMatch.buttons.firstMatch
            scrollTo(control)
            XCTAssertTrue(control.isEnabled, "\(id) must be editable")
        }
    }
    func testWorkout() throws { try inspect("workout", title: "Training") }

    func testWorkoutEnergyErrorDisablesSavingUntilCorrected() {
        launchApp(extraArguments: Self.morningClockArguments + ["-TagwerkUITestFinance", "-TagwerkUITestScreen", "layout.workout"])
        let calories = app.textFields["Kalorien (optional)"].firstMatch
        let save = app.navigationBars["Training"].buttons["Sichern"].firstMatch
        XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout))
        eventually("An empty calorie field should allow saving") { save.isEnabled }
        scrollTo(calories)
        calories.tap()
        calories.typeText("0")
        let warning = app.staticTexts["Gib eine Zahl größer als 0 ein oder lass das Feld leer."].firstMatch
        eventually("Zero calories should show an error and disable saving") {
            warning.exists && save.exists && !save.isEnabled
        }
        calories.typeText(XCUIKeyboardKey.delete.rawValue)
        calories.typeText("250")
        eventually("A positive value should clear the error and enable saving") {
            !warning.exists && save.isEnabled
        }
    }

    func testWorkoutAtLargeText() throws {
        try inspect("workout", title: "Training", largeText: true)
        let activity = app.buttons["Art"].firstMatch
        XCTAssertEqual(activity.value as? String, "Krafttraining")
        activity.tap()
        tapButton("Wandern")
        eventually("The workout type did not update") { activity.value as? String == "Wandern" }
        // At accessibility sizes the compact buttons expose the date and time separately.
        let times = [(AccessibilityID.Capture.workoutStart, "8:45"), (AccessibilityID.Capture.workoutEnd, "9:30")]
        for (id, expectedTime) in times {
            let date = app.datePickers["\(id).date"].firstMatch.buttons.firstMatch
            scrollTo(date)
            XCTAssertTrue(date.isEnabled, "\(id) date must be editable")
            let time = app.datePickers["\(id).time"].firstMatch.buttons.firstMatch
            scrollTo(time)
            XCTAssertTrue(time.isEnabled, "\(id) time must be editable")
            let displayed = [time.label, time.value as? String ?? ""].joined(separator: " ")
            XCTAssertTrue(displayed.contains(expectedTime), "Wrong time for \(id): \(displayed)")
        }
        let calories = app.textFields["Kalorien (optional)"].firstMatch
        scrollTo(calories)
        XCTAssertGreaterThanOrEqual(calories.frame.height, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "Training › Kalorien bei großer Schrift")
    }

    func testExternalIntake() throws { try inspect("externalIntake", title: "Aus Health · andere Apps", largeText: true) }
    func testAdditionalGoals() throws { try inspect("additionalGoals", title: "Weitere Ziele") }
    func testMealConsent() throws { try inspect("mealConsent", title: "Mit ChatGPT schätzen") }
    func testLabelConsent() throws { try inspect("labelConsent", title: "Etikett mit ChatGPT lesen") }
    func testLookupConsent() throws { try inspect("lookupConsent", title: "Open Food Facts", largeText: true) }
    func testGoalConsent() throws { try inspect("goalConsent", title: "Ziele mit ChatGPT planen") }
}

final class ModuleToolsLayoutUITests: SecondaryLayoutTestCase {
    func testShoppingChanges() throws { try inspect("shoppingChanges", title: "Vorschlag von ChatGPT") }
    func testTableKeepsNextCellVisible() throws {
        try inspect("table", title: "Tabelle", largeText: true)
        let next = app.buttons[AccessibilityID.NoteEditor.tableNext]
        XCTAssertTrue(next.isHittable)
        let tools = ["table.rowOptions", "table.columnOptions", "Zeile hinzufügen", "Spalte hinzufügen"].map {
            app.buttons[$0].firstMatch
        } + [next]
        for (index, tool) in tools.enumerated() {
            XCTAssertTrue(tool.isHittable)
            XCTAssertGreaterThanOrEqual(tool.frame.width, Self.minimumTapTarget)
            XCTAssertGreaterThanOrEqual(tool.frame.height, Self.minimumTapTarget)
            if index > 0 { XCTAssertLessThanOrEqual(tools[index - 1].frame.maxX, tool.frame.minX + 0.5) }
        }
        let header = app.descendants(matching: .any)[AccessibilityID.NoteEditor.tableCell(row: 0, column: 0)].firstMatch
        XCTAssertEqual(header.value as? String, "Long column title for a narrow screen")
        XCTAssertGreaterThan(header.frame.height, 60, "The header has no room to wrap")
        next.tap()
        let price = app.descendants(matching: .any)[AccessibilityID.NoteEditor.tableCell(row: 0, column: 1)].firstMatch
        eventually("The active column was not revealed above the keyboard") {
            price.isHittable && price.frame.maxX <= self.app.frame.maxX && price.frame.maxY <= next.frame.minY
        }
        app.typeText("\n")
        let date = app.descendants(matching: .any)[AccessibilityID.NoteEditor.tableCell(row: 0, column: 2)].firstMatch
        eventually("Return did not reveal the next column") {
            date.isHittable && date.frame.maxX <= self.app.frame.maxX && date.frame.maxY <= next.frame.minY
        }
        XCTAssertEqual(price.value as? String, "Price")
        try Self.exportLayout(app, screen: "Details › Tabelle nach Spaltenwechsel")
        tapButton("Spalte hinzufügen")
        let added = app.descendants(matching: .any)[AccessibilityID.NoteEditor.tableCell(row: 0, column: 3)].firstMatch
        eventually("Adding a column did not reveal the new header") { added.exists && added.isHittable }
        XCTAssertTrue(next.isHittable)
    }

    func testCollection() throws { try inspect("collection", title: "Sammlung") }

    func testFocusHistorySearchFiltersWeeksAndResetsAfterClearing() throws {
        try inspect("focusSearchWeeks", title: "Sammlung")
        let search = adaptiveListSearchField
        guard search.waitForExistence(timeout: Self.timeout) else { return XCTFail("Missing focus history search") }
        let period = "focus.collection.search.period"
        let total = app.staticTexts["focus.collection.search.total"].firstMatch
        let first = app.descendants(matching: .any)["focus.collection.search.session.0"].firstMatch
        let second = app.descendants(matching: .any)["focus.collection.search.session.1"].firstMatch
        func checkResults(_ title: String, minutes: Int, multiple: Bool) {
            eventually("Expected \(title) and \(minutes) minutes of focus") {
                total.exists && total.label == "Insgesamt \(minutes) min Fokus"
                    && first.exists && first.label.contains(title) && second.exists == multiple
            }
        }

        search.tap()
        search.typeText("notes")
        checkResults("Notes January", minutes: 27, multiple: true)
        tapButton(period)
        tapButton("Diese Woche")
        checkResults("Notes January", minutes: 15, multiple: false)
        tapButton(period)
        tapButton("Letzte Woche")
        checkResults("Notes December", minutes: 8, multiple: false)
        tapButton(period)
        tapButton("Alle Wochen")
        checkResults("Notes January", minutes: 27, multiple: true)

        tapButton(period)
        tapButton("Letzte Woche")
        checkResults("Notes December", minutes: 8, multiple: false)
        search.tap()
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "notes".count))
        XCTAssertTrue(app.buttons["focus.collection.day.0"].firstMatch.waitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons[period].firstMatch.exists)
        search.typeText("notes")
        checkResults("Notes January", minutes: 27, multiple: true)
    }

    func testFocusHistorySearchShowsFreeFocusAndRestoresWeeksAfterNoMatches() throws {
        try inspect("focusWeek", title: "Sammlung")
        let day = app.buttons["focus.collection.day.0"].firstMatch
        let search = adaptiveListSearchField
        guard search.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing focus history search") }
        search.tap()
        search.typeText("frei")
        let session = app.descendants(matching: .any)["focus.collection.search.session.0"].firstMatch
        let total = app.staticTexts["focus.collection.search.total"].firstMatch
        eventually("Free focus was not included in the search total") {
            session.exists && session.label.contains("Freier Fokus") && total.exists && total.label.contains("10 min")
        }
        XCTAssertTrue(session.label.contains("10 Minuten Fokus"))
        XCTAssertTrue(session.label.contains("Vorzeitig beendet"))
        XCTAssertNotNil(session.label.range(of: "[0-9]{4}", options: .regularExpression))
        XCTAssertFalse(day.exists)

        search.typeText("xyz")
        let empty = app.staticTexts["focus.collection.search.empty"].firstMatch
        XCTAssertTrue(empty.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(total.label, "Insgesamt 0 min Fokus")
        XCTAssertFalse(session.exists)

        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "freixyz".count))
        XCTAssertTrue(day.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(total.exists)
        XCTAssertFalse(empty.exists)
    }

    func testFocusWeekKeepsDailyTargetsAndIdentifiesEarlySessions() throws {
        try inspect("focusWeek", title: "Sammlung", largeText: true)
        let days = (0..<7).map { app.buttons["focus.collection.day.\($0)"].firstMatch }
        for (index, day) in days.enumerated() {
            guard day.exists else { return XCTFail("Missing day \(index)") }
            XCTAssertGreaterThanOrEqual(day.frame.width, 43.5)
            XCTAssertGreaterThanOrEqual(day.frame.height, Self.minimumTapTarget)
            XCTAssertLessThanOrEqual(day.frame.height, 120, "Sparse weeks must not leave the chart mostly empty")
            if index > 0 { XCTAssertLessThanOrEqual(days[index - 1].frame.maxX, day.frame.minX + 0.5) }
        }
        let first = days[0]
        XCTAssertTrue(first.label.contains("2 Bausteine"))
        XCTAssertTrue(first.label.contains("1 vorzeitig beendet"))
        first.tap()
        let summary = app.staticTexts["focus.collection.summary"].firstMatch
        scrollTo(summary)
        XCTAssertEqual(summary.label, first.label)
        XCTAssertTrue(summary.label.contains("35 Minuten Fokus"))
        try Self.exportLayout(app, screen: "AX3/dark Fokus › Tagesdetails")
        let early = app.descendants(matching: .any)["focus.collection.session.1"].firstMatch
        scrollTo(early)
        XCTAssertTrue(early.label.contains("Freier Fokus"))
        XCTAssertTrue(early.label.contains("10 Minuten Fokus"))
        XCTAssertTrue(early.label.contains("Vorzeitig beendet"))
    }

    func testFocusWeekShowsASingleSessionAtLargeText() throws {
        // The initial AX3/dark Sammlung screen is already audited for text clipping in testFocusWeekKeepsDailyTargetsAndIdentifiesEarlySessions.
        try inspect("focusWeek", title: "Sammlung", largeText: true, auditInitialScreen: false)
        app.buttons["focus.collection.day.1"].firstMatch.tap()
        let session = app.descendants(matching: .any)["focus.collection.session.0"].firstMatch
        scrollTo(session)
        XCTAssertTrue(session.label.contains("Complete the quarterly progress report for the entire project"))
        XCTAssertTrue(session.label.contains("9:00–10:00"))
        XCTAssertTrue(session.label.contains("50 Minuten Fokus"))
        XCTAssertFalse(session.label.contains("Vorzeitig beendet"))
        try AuditAllowlist.audit(app, screen: "AX3/dark Fokus › Einzelne Sitzung", for: [.textClipped])
    }
    func testFilters() throws { try inspect("filters", title: "Fokus-Filter", largeText: true) }
    func testIssueTarget() throws { try inspect("issueTarget", title: "Ziel wählen") }
    func testLargeTextRepositoryShortcutsRemainSelectable() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "github.repositoryPicker", "-TagwerkUITestTextSize", "accessibility3",
                                   "-TagwerkUITestDark"])
        let current = app.buttons["beispiel/app"].firstMatch
        let recent = app.buttons["beispiel/studium"].firstMatch
        guard recent.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing recent repository") }
        waitUntilScreenIsStable()
        XCTAssertTrue(current.isSelected)
        XCTAssertFalse(recent.isSelected)
        XCTAssertLessThanOrEqual(current.frame.maxY, recent.frame.minY)
        XCTAssertTrue(isClearOfBars(recent))
        try AuditAllowlist.audit(app, screen: "AX3/dark GitHub › Zuletzt verwendet", for: [.textClipped])
        recent.tap()
        XCTAssertTrue(app.navigationBars["Repository wählen"].fastWaitForNonExistence(timeout: Self.timeout))
    }

    func testLargeTextProjectSelectionKeepsTheRowHeight() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "github.projectPicker", "-TagwerkUITestTextSize", "accessibility3",
                                   "-TagwerkUITestDark"])
        let project = app.buttons["Studium und Klausuren"].firstMatch
        XCTAssertTrue(app.navigationBars["Projekte (1)"].fastWaitForExistence(timeout: Self.timeout))
        dragUntilClearOfBars(project, towardsTopWhileAbsent: false, what: "Project")
        waitUntilScreenIsStable()
        let height = project.frame.height
        XCTAssertGreaterThanOrEqual(height, Self.minimumTapTarget)
        project.tap()
        eventually("The project row must announce its selection") { project.isSelected }
        waitUntilScreenIsStable()
        XCTAssertEqual(project.frame.height, height, accuracy: 1)
        try AuditAllowlist.audit(app, screen: "AX3/dark GitHub › Projekte", for: [.textClipped])
    }

    func testGitHubContactsFilterAndClear() {
        launchApp(extraArguments: Self.morningClockArguments + [
            "-TagwerkUITestGitHubTasks", "-TagwerkUITestGitHubWaiting", "-TagwerkUITestScreen", "layout.gitHubContacts"
        ])
        let field = adaptiveListSearchField
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "@alex")).firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("987654")
        XCTAssertTrue(row.fastWaitForNonExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Keine Treffer für „987654“."].fastWaitForExistence(timeout: Self.timeout))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6))
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout))
    }

    func testGitHubContacts() throws {
        try inspect("gitHubContacts", title: "GitHub-Kontakte", largeText: true)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "@alex")).firstMatch
        guard row.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing contact mapping") }
        XCTAssertTrue(row.label.contains("Alex Weber"))
        scrollTo(row)
        row.tap()
        XCTAssertTrue(app.navigationBars["@alex"].fastWaitForExistence(timeout: Self.timeout))
        let choose = app.buttons["Aus Kontakten auswählen …"].firstMatch
        XCTAssertTrue(choose.fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "GitHub › Kontakt zuordnen", for: [.textClipped])
        choose.tap()
        XCTAssertTrue(app.navigationBars["Kontakte"].fastWaitForExistence(timeout: Self.timeout))
        let mia = app.buttons["Mia Sommer"].firstMatch
        XCTAssertTrue(mia.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts["contacts.selectionCount"].exists)
        XCTAssertFalse(app.switches["contacts.selectedOnly"].exists)
        XCTAssertFalse(app.buttons["contacts.confirm"].exists)
        try AuditAllowlist.audit(app, screen: "GitHub › Kontakt wählen", for: [.textClipped])
        mia.tap()
        XCTAssertTrue(app.navigationBars["Kontakte"].fastWaitForNonExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Mia Sommer"].fastWaitForExistence(timeout: Self.timeout))
    }
    func testLoanSchedule() throws { try inspect("loanSchedule", title: "Tilgungsplan", largeText: true) }
    func testCalculator() throws { try inspect("calculator", title: "Rechner") }
    func testRecurring() throws { try inspect("recurring", title: "Wiederkehrend") }
    func testSuggestions() throws { try inspect("suggestions", title: "Gewohnheiten auswählen", largeText: true) }
    func testCategories() throws { try inspect("categories", title: "Kategorien") }
    func testRecipeNotes() throws { try inspect("recipeNotes", title: "Andere Notiz wählen", largeText: true) }
    func testBibleTime() throws { try inspect("bibleTime", title: "Zeit", largeText: true) }
    func testIngredient() throws { try inspect("ingredient", title: "Zutat", largeText: true) }
    func testBibleBook() throws {
        try inspect("bibleBook", title: "Buch")
        let search = app.searchFields.firstMatch
        guard search.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing book search") }
        search.tap()
        search.typeText("Offb")
        XCTAssertTrue(app.buttons["Offenbarung"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["1. Mose"].firstMatch.exists)
        try Self.exportLayout(app, screen: "Bible Study › Buchsuche")
    }
    func testVoiceDiagnostics() throws {
        try inspect("voiceDiagnostics", title: "Sprachdienste")
        let online = app.buttons["voiceDiagnostics.testOnline"].firstMatch
        scrollTo(online)
        waitUntilScreenIsStable()
        _ = reveal(online) { (app.navigationBars["Sprachdienste"].frame.maxY, app.frame.maxY - 34) }
        XCTAssertTrue(online.isHittable)
        XCTAssertEqual(online.label, "Sprachdienste prüfen")
        let microphone = app.descendants(matching: .any)["voiceDiagnostics.mic"].firstMatch
        let permission = app.descendants(matching: .any)["voiceDiagnostics.speechAuth"].firstMatch
        let explanation = app.descendants(matching: .any)["voiceDiagnostics.disclosure"].firstMatch
        for row in [microphone, permission] {
            XCTAssertTrue(row.exists)
            XCTAssertFalse(row.label.isEmpty)
            XCTAssertFalse((row.value as? String ?? "").isEmpty)
        }
        XCTAssertTrue(explanation.exists)
        XCTAssertLessThanOrEqual(microphone.frame.maxY, permission.frame.minY)
        XCTAssertLessThanOrEqual(permission.frame.maxY, explanation.frame.minY)
        XCTAssertLessThanOrEqual(explanation.frame.maxY, online.frame.minY)
        try AuditAllowlist.audit(app, screen: "Details › Online-Sprachdienste", for: [.textClipped])
    }
}

final class PrivacyLayoutUITests: SecondaryLayoutTestCase {
    private func openChat(signedIn: Bool) {
        let demo = signedIn ? ["-TagwerkDemoAI"] : []
        launchApp(extraArguments: ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] + demo)
        tab("Aufgaben")
        onScreen(label: "Assistent").tap()
        XCTAssertTrue(app.textFields["Nachricht …"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testNotesChatLeavesRoomForTheKeyboard() throws {
        launchApp(extraArguments: ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark", "-TagwerkDemoAI"])
        openNotes()
        onScreen(label: "Assistent").tap()
        let accept = app.buttons["Einverstanden"].firstMatch
        XCTAssertTrue(accept.fastWaitForExistence(timeout: Self.timeout))
        scrollTo(accept, maxSwipes: 28)
        accept.tap()
        let context = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Notizen · ohne")).firstMatch
        XCTAssertTrue(context.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(context.label.contains("Tagebuch mit Gott"))
        let welcome = waitFor("chat.introduction")
        XCTAssertTrue(welcome.label.contains("Notizen"))
        try Self.exportLayout(app, screen: "AX3-dark-Notizen-Chat-Einstieg")
        let input = app.textFields["chat.composer"].firstMatch
        eventually("The message field is not reachable") { input.exists && input.isHittable }
        input.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.fastWaitForExistence(timeout: Self.timeout))
        input.typeText("Test")
        let send = app.buttons["Senden"].firstMatch
        eventually("The keyboard covers the note composer") {
            input.value as? String == "Test" && input.isHittable && send.isHittable
                && max(input.frame.maxY, send.frame.maxY) <= keyboard.frame.minY + 1
        }
        XCTAssertTrue(context.label.contains("Tagebuch mit Gott"))
        XCTAssertTrue(context.label.contains("Bible Study"))
        XCTAssertTrue(context.label.contains("Dream Log"))
        try Self.exportLayout(app, screen: "AX3-dark-Notizen-Chat-Tastatur")
    }

    func testChatBeforeSigningIn() throws {
        openChat(signedIn: false)
        assertChatGPTPlanNotice()
        let login = app.buttons["Mit ChatGPT anmelden"].firstMatch
        let privacy = app.buttons["Datenschutzhinweis"].firstMatch
        guard login.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing sign-in action") }
        XCTAssertGreaterThan(login.frame.width, app.frame.width * 0.75)
        XCTAssertLessThanOrEqual(login.frame.maxY, privacy.frame.minY)
        XCTAssertTrue(privacy.isHittable)
        try AuditAllowlist.audit(app, screen: "AX3/dark Chat › Vor der Anmeldung", for: [.textClipped])
    }

    func testVoiceIntroductionKeepsTheChatFieldReachable() throws {
        openChat(signedIn: true)
        let welcome = waitFor("chat.introduction")
        XCTAssertEqual(welcome.label, "Was möchtest du planen?")
        try Self.exportLayout(app, screen: "AX3-dark-Aufgaben-Chat-Einstieg")
        let microphone = app.buttons["Sprechen"].firstMatch
        let input = app.textFields["Nachricht …"].firstMatch
        XCTAssertTrue(microphone.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertGreaterThanOrEqual(microphone.frame.height, Self.minimumTapTarget)
        XCTAssertEqual(microphone.frame.midY, input.frame.midY, accuracy: 3)
        onScreen(label: "Sprechmodus starten").tap()
        let cancel = app.buttons["Abbrechen"].firstMatch
        XCTAssertTrue(cancel.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "AX3-dark-Chat-Sprechmodus")
        scrollTo(cancel)
        XCTAssertTrue(app.textFields["Nachricht …"].firstMatch.isHittable)
        XCTAssertGreaterThanOrEqual(cancel.frame.height, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "AX3-dark-Chat-Sprechmodus-Aktionen")
        cancel.tap()
        waitUntilGone(cancel)
        XCTAssertTrue(app.buttons["Sprechmodus starten"].firstMatch.isHittable)
    }

    func testNoteChange() throws { try inspect("noteChange", title: "Reading list", largeText: true) }
    func testMoveNotes() throws { try inspect("moveNotes", title: "Bewegen nach") }
    func testRecipeLanguage() throws { try inspect("recipeLanguage", title: "Rezept übersetzen") }
    func testChecklist() throws { try inspect("checklist", title: "Neuer Punkt", largeText: true) }
    func testGitHubSignIn() throws { try inspect("gitHubLogin", title: "GitHub", largeText: true) }

    func testRestoreComparison() throws {
        try inspect("restoreComparison", title: "Wiederherstellen")
        let countWarning = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", "Weniger Einträge in der Sicherung. Auf dem iPhone 8, in der Sicherung 0"
        )).firstMatch
        scrollTo(countWarning)
        let warning = app.descendants(matching: .any)["restore.financeWarning"].firstMatch
        scrollTo(warning)
        let protect = app.buttons["restore.protect"].firstMatch
        scrollTo(protect)
        XCTAssertLessThanOrEqual(warning.frame.maxY, protect.frame.minY)
        let replace = app.buttons["restore.replace"].firstMatch
        scrollTo(replace)
        XCTAssertLessThanOrEqual(protect.frame.maxY, replace.frame.minY)
        XCTAssertGreaterThanOrEqual(protect.frame.height, Self.minimumTapTarget)
        try AuditAllowlist.audit(app, screen: "Details › Wiederherstellung vor dem Ersetzen", for: [.textClipped])
    }

    func testBackupPassword() throws {
        try inspect("backupPassword", title: "Passwort festlegen")
        let password = app.secureTextFields["Passwort"].firstMatch
        let repeatField = app.secureTextFields["Passwort wiederholen"].firstMatch
        let action = app.buttons["Verschlüsselung einschalten"].firstMatch
        XCTAssertTrue(password.isHittable && repeatField.isHittable)
        XCTAssertLessThanOrEqual(password.frame.maxY, repeatField.frame.minY)
        scrollTo(action)
        XCTAssertFalse(action.isEnabled)
        XCTAssertGreaterThanOrEqual(action.frame.height, Self.minimumTapTarget)
    }
    func testChangePassword() throws { try inspect("changePassword", title: "Neues Passwort", largeText: true) }
    func testFinanceIntro() throws { try inspect("financeIntro", title: "Finanzen") }
    func testFinanceIntroAtLargeText() throws {
        try inspect("financeIntro", title: "Finanzen", largeText: true)
        let detail = app.staticTexts["Der iCloud-Abgleich umfasst auch deine Finanzen. Sicherungsdateien enthalten sie nur verschlüsselt."].firstMatch
        let next = app.staticTexts["Für die KI unsichtbar"].firstMatch
        guard detail.exists, next.exists else { return XCTFail("Missing finance disclosure or following heading") }
        XCTAssertLessThanOrEqual(detail.frame.maxY, next.frame.minY)
    }

    func testNoteLock() throws { try inspect("noteLock", title: "Notiz sperren", largeText: true) }
    func testNoteConsent() throws { try inspect("noteConsent", title: "Notiz mit ChatGPT auswerten") }
    func testAssistantNotes() throws { try inspect("assistantNotes", title: "Notizen mit ChatGPT", largeText: true) }
    func testSortConsent() throws { try inspect("sortConsent", title: "Mit ChatGPT sortieren") }
    func testTranslateConsent() throws { try inspect("translateConsent", title: "Mit ChatGPT übersetzen") }
    func testMailConsent() throws { try inspect("mailConsent", title: "Mail zusammenfassen") }
    func testParked() throws { try inspect("parked", title: "Geteilt") }

    func testParkedRetentionAtLargeText() throws {
        try inspect("parkedRetention", title: "Geteilt", largeText: true)
        let accept = app.buttons["parkedShare.accept"].firstMatch
        let discard = app.buttons["parkedShare.discard"].firstMatch
        scrollTo(accept)
        XCTAssertTrue(accept.label.contains("Aufbewahrungsfrist endet bald:"))
        scrollTo(discard)
        XCTAssertGreaterThanOrEqual(discard.frame.height, Self.minimumTapTarget)
        XCTAssertLessThanOrEqual(accept.frame.maxY, discard.frame.minY)
    }
}

/// Each draft opens the actual adjustment form. No call is pending and no action is confirmed.
final class ProposalLayoutUITests: SecondaryLayoutTestCase {
    private func checkField(_ id: String, contains text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.descendants(matching: .any)[id].firstMatch
        guard field.fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("Missing field \(id)", file: file, line: line)
        }
        XCTAssertTrue((field.value as? String ?? "").contains(text), file: file, line: line)
        XCTAssertGreaterThan(field.frame.height, 45, file: file, line: line)
    }

    private func checkMomentPosition(file: StaticString = #filePath, line: UInt = #line) {
        let date = app.descendants(matching: .any)["moment.date"].firstMatch
        let time = app.descendants(matching: .any)["moment.time"].firstMatch
        guard date.fastWaitForExistence(timeout: Self.timeout), time.fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("Missing date or time control", file: file, line: line)
        }
        let dayFrame = date.frame
        let timeFrame = time.frame
        XCTAssertFalse(dayFrame.intersects(timeFrame), file: file, line: line)
        XCTAssertLessThanOrEqual(max(dayFrame.maxX, timeFrame.maxX), app.frame.maxX, file: file, line: line)
        if timeFrame.minY >= dayFrame.maxY {
            XCTAssertEqual(dayFrame.minX, timeFrame.minX, accuracy: 2, file: file, line: line)
        }
    }

    func testTask() throws {
        try inspect("proposalTask", title: "Vorschlag anpassen", largeText: true)
        checkField("proposal.title", contains: "project group")
        checkMomentPosition()
        let priority = app.buttons["Priorität"].firstMatch
        scrollTo(priority)
        XCTAssertEqual(priority.value as? String, "P2")
        try Self.exportLayout(app, screen: "Vorschlag › Fälligkeit und Priorität")
    }

    func testEvent() throws {
        try inspect("proposalEvent", title: "Vorschlag anpassen", largeText: true)
        checkField("proposal.title", contains: "workshop")
        checkMomentPosition()
        let calendar = app.buttons["Kalender"].firstMatch
        scrollTo(calendar)
        XCTAssertEqual(calendar.value as? String, "Standard")
        try Self.exportLayout(app, screen: "Vorschlag › Zeitraum und Kalender")
    }

    func testWorkHours() throws {
        try inspect("proposalHours", title: "Vorschlag anpassen", largeText: true)
        XCTAssertTrue(app.switches["Frei"].firstMatch.exists)
    }

    func testLunchBreak() throws {
        try inspect("proposalLunch", title: "Vorschlag anpassen", largeText: true)
        XCTAssertTrue(app.switches["Mittagspause"].firstMatch.exists)
    }

    func testShopping() throws {
        try inspect("proposalShopping", title: "Vorschlag anpassen", largeText: true)
        checkField("proposal.item", contains: "sunflower seeds")
        let item = app.descendants(matching: .any)["proposal.item"].firstMatch
        fullSwipeLeft(item)
        XCTAssertTrue(item.fastWaitForNonExistence(timeout: Self.timeout))
        tapButton("Rückgängig")
        checkField("proposal.item", contains: "sunflower seeds")
    }

    func testGoals() throws {
        try inspect("proposalGoals", title: "Vorschlag anpassen", largeText: true)
        let amount = app.descendants(matching: .any).matching(NSPredicate(format: "value ENDSWITH %@", " kcal")).firstMatch
        XCTAssertTrue(amount.exists, "The adjusted amount must include its unit")
    }

    func testComment() throws {
        try inspect("proposalComment", title: "Vorschlag anpassen", largeText: true)
        checkField("proposal.comment", contains: "planning meeting")
    }

    func testAssignment() throws {
        try inspect("proposalAssignment", title: "Vorschlag anpassen", largeText: true)
        let assignees = app.buttons["Zugewiesen"].firstMatch
        XCTAssertEqual(assignees.value as? String, "project-review-coordinator")
        XCTAssertGreaterThan(assignees.frame.height, 80)
    }
}
