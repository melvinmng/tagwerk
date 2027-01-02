import XCTest

final class PlanUITests: UITestCase {
    // A new time block starts at the next full hour of "now", and the hour grid scrolls to "now". A fixed morning time keeps the
    // test independent of the hour of the run; the late-evening rounding is covered by `BlockStartTests`.
    override var extraLaunchArguments: [String] {
        if name.contains("MonthLegend") {
            return ["-TagwerkUITestNow", "2026-12-14T09:30", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB",
                    "-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"]
        }
        if name.contains("DeadlineForecast") {
            let clock = ["-TagwerkUITestNow", "2026-12-14T09:30"]
            if name.contains("OptIn") { return clock }
            let language = name.contains("English") ? ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB",
                                                        "-TagwerkUITestTextSize", "accessibility5"] : []
            return clock + ["-TagwerkUITestForecast"] + language
        }
        // The month test selects the 15th. The travel test expects a day without a clock change or UTC offset label.
        let fixedDate = name.contains("MonthPagesBySwiping") || name.contains("TravelMenu")
        let clock = fixedDate ? ["-TagwerkUITestNow", "2026-12-14T09:30"] : Self.morningClockArguments
        if name.contains("LinkEventByGitHub") { return clock + ["-TagwerkUITestGitHubTasks"] }
        if name.contains("LinkEventByJira") { return clock + ["-TagwerkUITestJiraTasks"] }
        return clock + (name.contains("TravelMenu") ? ["-TagwerkDemoTravel"] : [])
            // The route `plan/unplanned` of the widget "Ungeplant", handled once at launch (see `UITestMode.route`).
            + (name.contains("UnplannedRequest") ? ["-TagwerkUITestRoute", "plan/unplanned"] : [])
    }

    private var forecastEntry: XCUIElement { app.buttons[AccessibilityID.Forecast.entry].firstMatch }

    func testDeadlineForecastOptInShowsTheWeekAndMonthEntry() {
        waitFor("Sprechstunde")
        tapButton("Woche")
        eventually("Week should be selected") { self.app.buttons["Woche"].firstMatch.isSelected }
        XCTAssertFalse(forecastEntry.exists)
        tab("Einstellungen")
        tapButton("Planung und Zeiten")
        let toggle = app.switches[AccessibilityID.Forecast.setting].firstMatch
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "0")
        tapSettingsSwitch(toggle)
        eventually("Forecast should be enabled") { toggle.value as? String == "1" }
        tab("Planen")
        XCTAssertTrue(forecastEntry.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Monat")
        eventually("Forecast should follow the month") {
            self.app.buttons["Monat"].firstMatch.isSelected && self.forecastEntry.isHittable
        }
        tapButton("Tag")
        waitUntilGone(forecastEntry)
    }

    func testDeadlineForecastAdvancesTaskAndOpensRealWorkdayAndEventProbe() {
        waitFor("Sprechstunde")
        tapButton("Woche")
        scrollTo(forecastEntry)
        eventually("The estimate and the historical correction should be visible") {
            self.forecastEntry.label.contains("30 h") && self.forecastEntry.label.contains("45 h")
        }
        forecastEntry.tap()
        let title = app.navigationBars["Fristenprognose"]
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        let advance = app.buttons[AccessibilityID.Forecast.advance].firstMatch
        scrollTo(advance)
        advance.tap()
        let target = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                      AccessibilityID.Forecast.task, "Release checklist")).firstMatch
        scrollTo(target)
        target.tap()
        let earlier = app.buttons[AccessibilityID.Forecast.earlierDay].firstMatch
        XCTAssertTrue(earlier.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(earlier.label.contains("14.12.2026"))
        earlier.tap()
        waitUntilGone(earlier)
        waitUntilGone(target)
        app.navigationBars["Aufgaben vorziehen"].buttons.element(boundBy: 0).tap()
        tapButton(AccessibilityID.Forecast.days)
        let hours = app.buttons[AccessibilityID.Forecast.hours].firstMatch
        scrollTo(hours)
        hours.tap()
        XCTAssertTrue(app.navigationBars["Arbeitszeit an diesem Tag"].fastWaitForExistence(timeout: Self.timeout))
        tapButton("Abbrechen")
        waitUntilGone(app.navigationBars["Arbeitszeit an diesem Tag"])
        tapButton(AccessibilityID.Forecast.probe)
        XCTAssertTrue(app.navigationBars["Terminprobe"].fastWaitForExistence(timeout: Self.timeout))
        tapButton(AccessibilityID.EventProbe.discard)
        waitUntilGone(app.navigationBars["Terminprobe"])
        XCTAssertTrue(app.navigationBars["Tageskapazität"].exists)
    }

    func testDeadlineForecastEnglishMonthLargestTextExposesEstimatesForVoiceOver() throws {
        tapButton("Month")
        scrollTo(forecastEntry, maxSwipes: 18)
        eventually("The forecast should announce missing estimates") {
            self.forecastEntry.label.contains("Missing estimates") && self.forecastEntry.label.contains("Deadline forecast")
        }
        XCTAssertGreaterThanOrEqual(forecastEntry.frame.height, Self.minimumTapTarget)
        forecastEntry.tap()
        XCTAssertTrue(app.navigationBars["Deadline forecast"].fastWaitForExistence(timeout: Self.timeout))
        let summary = app.descendants(matching: .any)[AccessibilityID.Forecast.summary].firstMatch
        XCTAssertTrue(summary.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(summary.label.contains("30 h") && summary.label.contains("45 h"), summary.label)
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Deadline forecast at AX5", for: [.textClipped, .contrast])
        let history = app.switches[AccessibilityID.Forecast.history].firstMatch
        dragUntilClearOfBars(history, towardsTopWhileAbsent: false, what: "Effort history switch")
        setSwitchByDragging(history, to: false)
        eventually("Effort history should turn off") { history.value as? String == "0" }
        tapButton("Close")
        waitUntilGone(app.navigationBars["Deadline forecast"])
        eventually("Only the nominal estimate should remain") {
            self.forecastEntry.label.contains("30 h") && !self.forecastEntry.label.contains("45 h")
        }
    }

    /// The day title element carries the relative day ("Heute", "Morgen") as its value and the date as its label.
    private func dayTitle(startingWith caption: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH[c] %@", caption)).firstMatch
    }

    /// Aufgaben › "Literatur sichten" › editor › "Zeitblock hinzufügen". The row lies at the edge of
    /// the tab bar with the row "Projektfortschritt" at the head of the list, so the page is moved up first and the tap is retried
    /// when the editor did not open (a tap on a row that was still scrolling or not hittable does nothing).
    private func draftLiteratureBlock(file: StaticString = #filePath, line: UInt = #line) {
        tab("Aufgaben", file: file, line: line)
        let task = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Literatur sichten")]
        XCTAssertTrue(task.fastWaitForExistence(timeout: Self.timeout), "The task row is missing", file: file, line: line)
        dragPage(towardsTop: false)
        let save = app.buttons["Sichern"].firstMatch
        var attempts = 0
        while !save.exists && attempts < 3 {
            if !task.isHittable { dragPage(towardsTop: false) }
            if task.isHittable { task.tap() }
            _ = save.fastWaitForExistence(timeout: Self.timeout / 2)
            attempts += 1
        }
        XCTAssertTrue(save.exists, "The task editor did not open", file: file, line: line)
        // The editor is a long form; "Geplant" is further down.
        let addBlock = app.buttons["Zeitblock hinzufügen"].firstMatch
        scrollTo(addBlock, file: file, line: line)
        addBlock.tap()
    }

    private func addTimeBlockToTheLiteratureTask(file: StaticString = #filePath, line: UInt = #line) {
        draftLiteratureBlock(file: file, line: line)
        tapButton("Sichern", file: file, line: line)
        tab("Planen", file: file, line: line)
    }

    func testWorkdayBlockChoicesAnnounceSelectionAndCancelDeletion() {
        draftLiteratureBlock()
        let task = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Literatur sichten")].firstMatch
        let save = app.buttons["Sichern"].firstMatch
        let workday = app.switches["Arbeitstag"].firstMatch
        func saveAndReopen() {
            save.tap()
            waitUntilGone(save)
            scrollClearOfTabBar(task).tap()
            XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout))
            dragUntilClearOfBars(workday, towardsTopWhileAbsent: false, what: "Workday")
        }

        // Clear only the assignment. Setting a day again exercises the choice without driving the system date picker.
        saveAndReopen()
        XCTAssertEqual(workday.value as? String, "1")
        tapSettingsSwitch(workday)
        eventually("The workday was not cleared") { workday.value as? String == "0" }
        saveAndReopen()
        XCTAssertEqual(workday.value as? String, "0")
        tapSettingsSwitch(workday)

        let move = app.buttons["Künftige Zeitblöcke mitverschieben"].firstMatch
        let delete = app.buttons["Künftige Zeitblöcke löschen"].firstMatch
        dragUntilClearOfBars(delete, towardsTopWhileAbsent: false, what: "Delete future time blocks")
        XCTAssertTrue(move.isSelected)
        XCTAssertFalse(delete.isSelected)
        delete.tap()
        eventually("The workday choice did not change") { delete.isSelected && !move.isSelected }
        let warning = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Beim Sichern werden die künftigen Zeitblöcke")).firstMatch
        scrollTo(warning)
        XCTAssertTrue(warning.label.contains("aus dem Kalender gelöscht"))
        let cancel = app.buttons["Tageswechsel abbrechen"].firstMatch
        dragUntilClearOfBars(cancel, towardsTopWhileAbsent: false, what: "Cancel workday change")
        cancel.tap()
        waitUntilGone(delete)
        dragUntilClearOfBars(workday, towardsTopWhileAbsent: true, what: "Restored workday")
        XCTAssertEqual(workday.value as? String, "0")
        scrollTo(app.buttons["Zeitblock löschen"].firstMatch)
        tapButton("Abbrechen")
    }

    func testRemovingDraftBlockOffersUndoBeforeSaving() throws {
        draftLiteratureBlock()
        let remove = app.buttons["Entfernen"].firstMatch
        scrollTo(remove)
        try Self.exportLayout(app, screen: "Aufgabe › Neuer Zeitblock")
        remove.tap()
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(remove.exists)
        undo.tap()
        XCTAssertTrue(remove.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Sichern")
        tab("Planen")
        let block = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Literatur sichten, ")).firstMatch
        XCTAssertTrue(block.fastWaitForExistence(timeout: Self.timeout), "Saving omitted the restored time block")
    }

    func testDayViewBlockAndPaging() {
        // The day view shows the demo appointment.
        waitFor("Sprechstunde")

        // A time block through the task editor, "Geplant" › "Zeitblock hinzufügen".
        addTimeBlockToTheLiteratureTask()
        let block = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Literatur sichten, ")).firstMatch
        XCTAssertTrue(block.fastWaitForExistence(timeout: Self.timeout), "The time block is not in the day")

        // Paging: the arrow goes to tomorrow, a swipe to the right returns to today.
        let today = dayTitle(startingWith: "Heute")
        XCTAssertTrue(today.fastWaitForExistence(timeout: Self.timeout))
        let todayTitle = today.label
        // The arrows exist once (the neighbouring pages have no control row), so no on-screen check is needed. Such a check
        // asks whether the arrow is hittable, and the control row is no bar in the accessibility tree: the content that the
        // day scrolls under it wins the hit test there (run 48448329695: the button "Auswählen" of the list header lay
        // exactly under "Nächster Tag", both checks of the arrow failed while it was on screen). A tap is a real touch and
        // reaches the row above the content.
        tapButton("Nächster Tag")
        // The neighbouring days stay in the tree as page previews: only a title that is on screen counts.
        let tomorrow = dayTitle(startingWith: "Morgen")
        eventually("The title did not change to tomorrow") { tomorrow.exists && tomorrow.isHittable }
        XCTAssertNotEqual(tomorrow.label, todayTitle)
        app.windows.firstMatch.swipeRight()
        let backToToday = dayTitle(startingWith: "Heute")
        eventually("The swipe did not return to today") { backToToday.exists && backToToday.isHittable }
    }

    func testDuplicatingTimeBlockClosesSheetAndUndoLeavesOriginal() {
        waitFor("Sprechstunde")
        addTimeBlockToTheLiteratureTask()
        let blocks = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Literatur sichten, "))
        let original = blocks.firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: Self.timeout))
        let originalLabel = original.label
        original.tap()
        let entry = app.navigationBars["Zeitblock"]
        XCTAssertTrue(entry.waitForExistence(timeout: Self.timeout))
        let duplicate = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Duplizieren")).firstMatch
        scrollTo(duplicate)
        duplicate.tap()
        waitUntilGone(entry)
        let undo = app.buttons["Rückgängig"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: Self.timeout))
        eventually("Expected one original and one copy") { blocks.count == 2 }
        undo.tap()
        eventually("Undo did not leave just the original block") {
            blocks.count == 1 && blocks.firstMatch.label == originalLabel
        }
    }

    func testMovingOneBlockToTomorrowClosesBothSheetsAfterSaving() {
        waitFor("Sprechstunde")
        addTimeBlockToTheLiteratureTask()
        let block = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Literatur sichten, ")).firstMatch
        XCTAssertTrue(block.fastWaitForExistence(timeout: Self.timeout))
        block.tap()
        let entry = app.navigationBars["Zeitblock"]
        XCTAssertTrue(entry.fastWaitForExistence(timeout: Self.timeout))
        let moveDay = app.buttons["Auf anderen Tag …"].firstMatch
        scrollTo(moveDay)
        moveDay.tap()
        let sheet = app.navigationBars["Auf anderen Tag"]
        XCTAssertTrue(sheet.fastWaitForExistence(timeout: Self.timeout))
        onScreen(label: "Morgen").tap()
        onScreen(label: "Verschieben").tap()
        waitUntilGone(sheet)
        waitUntilGone(entry)

        tapButton("Nächster Tag")
        let tomorrow = dayTitle(startingWith: "Morgen")
        eventually("The calendar did not show tomorrow") { tomorrow.exists && tomorrow.isHittable }
        // Tomorrow may open with 10:00 above the viewport. Reveal the block on the new day before checking its time.
        guard revealInDayView(block) else { return }
        XCTAssertTrue(block.label.contains("10:00–10:30"), "The move changed the block's time range")
    }

    func testLinkEventSearchesTaskTitleAndList() {
        linkEvent(searching: "sichten Demo Aufgaben", label: "Literatur sichten")
    }

    func testLinkEventByGitHubNumberShowsRepository() {
        linkEvent(searching: "#301", label: "#301 Sprachmodell wechseln", path: "melvinmng/tagwerk-beispiel")
    }

    func testLinkEventByJiraKeyShowsProject() {
        linkEvent(searching: "app-42", label: "APP-42 Beispielvorgang", path: "Jira · Entwicklung")
    }

    private func linkEvent(searching query: String, label: String, path: String? = nil) {
        waitFor("Sprechstunde")
        tapButton("Woche")
        eventually("The week is not selected") { app.buttons["Woche"].firstMatch.isSelected }
        waitUntilScreenIsStable()
        let event = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sprechstunde")).firstMatch
        scrollTo(event)
        event.tap()

        let linkTask = app.buttons["Mit Aufgabe verknüpfen …"].firstMatch
        scrollTo(linkTask)
        linkTask.tap()
        let picker = app.navigationBars["Aufgabe wählen"].firstMatch
        XCTAssertTrue(picker.fastWaitForExistence(timeout: Self.timeout))
        let search = adaptiveListSearchField
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText(query)

        let choice = onScreen(label: label)
        if let path {
            XCTAssertTrue((choice.value as? String)?.contains(path) == true)
            XCTAssertFalse(app.buttons["Literatur sichten"].firstMatch.exists)
        }
        choice.tap()
        waitUntilGone(picker)
        waitUntilGone(app.navigationBars["Termin"].firstMatch)
        scrollTo(event)
        event.tap()
        let unlink = app.buttons["Verknüpfung lösen"].firstMatch
        scrollTo(unlink)
        XCTAssertTrue(unlink.isHittable)
    }

    /// The week lists the events of its days (#259) in the rows of the day list; a tap opens the sheet of the event as in the
    /// day view.
    func testWeekListsEventsAndOpensThem() throws {
        waitFor("Sprechstunde")
        let row = revealWeeklyAppointment()
        XCTAssertTrue(row.label.contains("15:00"))
        XCTAssertEqual(row.label.components(separatedBy: "16:00").count, 2)
        try Self.exportLayout(app, screen: "Planen › Wochenzeiten")
        row.tap()
        XCTAssertTrue(app.buttons["Fertig"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The sheet of the event did not open")
        let address = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "Ort", "Hauptstraße 5"
        )).firstMatch
        XCTAssertTrue(address.fastWaitForExistence(timeout: Self.timeout), "The address must remain associated with its label")
        try Self.exportLayout(app, screen: "Planen › Termin")
        tapButton("Fertig")
        waitUntilGone(app.buttons["Fertig"].firstMatch)
    }

    func testEventLocationActionsAreAvailableWithTravelTimeDisabled() {
        tab("Einstellungen")
        openSettingsRow("Planung und Zeiten", fromTop: false)
        openSettingsRow("Fahrzeit", fromTop: false)
        let travel = app.switches["Fahrzeit berücksichtigen"].firstMatch
        XCTAssertTrue(travel.fastWaitForExistence(timeout: Self.timeout))
        if travel.value as? String == "1" { tapSettingsSwitch(travel) }
        eventually("Travel time should be disabled") { travel.value as? String == "0" }

        tab("Planen")
        waitFor("Sprechstunde")
        let event = revealWeeklyAppointment()
        event.tap()
        XCTAssertTrue(app.navigationBars["Termin"].fastWaitForExistence(timeout: Self.timeout))
        for action in ["Ort kopieren", "In Apple Karten suchen"] {
            let button = app.buttons[action].firstMatch
            XCTAssertTrue(button.fastWaitForExistence(timeout: Self.timeout), "Missing location action: \(action)")
            XCTAssertTrue(button.isEnabled)
        }
    }

    /// The route `plan/unplanned` (widget "Ungeplant", #363) opens the week of today with the drawer "Ungeplant" at medium height:
    /// in the collapsed drawer the search field lies below the screen, so it is only reachable when the drawer is open.
    func testUnplannedRequestOpensDrawerInWeek() throws {
        let search = app.textFields["Ungeplante suchen"].firstMatch
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout), "The drawer 'Ungeplant' did not appear")
        eventually("The drawer stayed collapsed") { search.isHittable }
        eventually("The week is not selected") { app.buttons["Woche"].firstMatch.isSelected }
        try Self.exportLayout(app, screen: "Planen › Ungeplant")
    }

    func testMonthLegendExplainsSelectedTodayAtLargestTextSize() throws {
        tapButton("Month")
        let today = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "14 December 2026")).firstMatch
        XCTAssertTrue(today.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(today.isSelected)
        let spokenDate = today.label
        let legend = app.buttons["Calendar symbols"].firstMatch
        scrollTo(legend)
        XCTAssertFalse(app.staticTexts["Today · outline"].exists)
        legend.tap()
        for caption in ["Today · outline", "Selected day · shaded background", "Deadline", "Suggested change to working hours",
                        "Suggested move", "Planning suggestion", "Time used by scheduled blocks", "Overbooked · red bar"] {
            let item = app.staticTexts[caption].firstMatch
            scrollTo(item)
            XCTAssertGreaterThanOrEqual(item.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(item.frame.maxX, app.frame.maxX)
        }
        try Self.exportLayout(app, screen: "Plan › Month legend AX5")
        dragUntilClearOfBars(legend, towardsTopWhileAbsent: true, what: "Calendar symbols")
        legend.tap()
        waitUntilGone(app.staticTexts["Today · outline"].firstMatch)
        XCTAssertTrue(today.isSelected)
        XCTAssertEqual(today.label, spokenDate)
    }

    /// The month pages by dragging sideways over the grid (PL7b): the title moves on to the next month.
    func testMonthPagesBySwiping() {
        waitFor("Sprechstunde")
        tapButton("Monat")
        let current = dayTitle(startingWith: "Dieser Monat")
        XCTAssertTrue(current.fastWaitForExistence(timeout: Self.timeout), "The month view does not show the current month")
        let month = current.label
        app.swipeLeft()
        // A month that is not the current one carries only the year as its caption.
        let other = app.staticTexts.matching(NSPredicate(format: "value MATCHES %@", "\\d{4}")).firstMatch
        XCTAssertTrue(other.fastWaitForExistence(timeout: Self.timeout), "The swipe did not page to the next month")
        XCTAssertNotEqual(other.label, month)
        // Swiping back returns to the current month.
        app.swipeRight()
        XCTAssertTrue(dayTitle(startingWith: "Dieser Monat").fastWaitForExistence(timeout: Self.timeout), "The swipe did not return")
        // A tap on a day still works inside the container, and scrolling up and down starts no page change.
        let cell = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "15. Dezember 2026")).firstMatch
        XCTAssertTrue(cell.fastWaitForExistence(timeout: Self.timeout), "The 15th is not in the month grid")
        cell.tap()
        let detail = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "15. Dezember")).firstMatch
        XCTAssertTrue(detail.fastWaitForExistence(timeout: Self.timeout), "Tapping the 15th did not select the day in the month")
        app.swipeUp()
        app.swipeDown()
        waitUntilScreenIsStable()
        XCTAssertTrue(current.exists, "A vertical drag changed the month")
    }

    /// The travel block opens a menu with three actions (PL11b); "Fahrzeit ändern …" opens the page of the event as a sheet.
    func testTravelMenuOffersThreeActions() throws {
        let travel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Fahrzeit ")).firstMatch
        XCTAssertTrue(travel.fastWaitForExistence(timeout: Self.timeout), "No travel block on screen")
        travel.tap()
        for action in ["Route in Karten", "Fahrzeit ändern …", "Keine Fahrzeit für diesen Termin"] {
            XCTAssertTrue(app.buttons[action].firstMatch.fastWaitForExistence(timeout: Self.timeout), "\(action) is not in the menu")
        }
        app.buttons["Fahrzeit ändern …"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Fahrzeit"].fastWaitForExistence(timeout: Self.timeout), "The page \"Fahrzeit\" does not open")
        let automatic = app.buttons["Automatisch"].firstMatch
        let fixed = app.buttons["Feste Dauer"].firstMatch
        let departure = app.descendants(matching: .any)[AccessibilityID.Travel.departurePreview].firstMatch
        XCTAssertTrue(automatic.isSelected)
        XCTAssertFalse(departure.exists)
        XCTAssertGreaterThanOrEqual(fixed.frame.height, Self.minimumTapTarget)
        try Self.exportLayout(app, screen: "Planen › Fahrzeit")
        fixed.tap()
        eventually("A fixed duration should replace automatic travel") { fixed.isSelected && !automatic.isSelected }
        XCTAssertTrue(departure.fastWaitForExistence(timeout: Self.timeout), "The fixed duration has no departure preview")
        XCTAssertEqual(departure.label, "Abfahrtszeit")
        let departureTime = try XCTUnwrap(departure.value as? String)
        XCTAssertNotNil(departureTime.range(of: #"^\d{2}:\d{2}$"#, options: .regularExpression))
        try Self.exportLayout(app, screen: "Planen › Feste Fahrzeit")
        let none = app.buttons["Keine"].firstMatch
        scrollTo(none)
        none.tap()
        eventually("No travel time should hide the departure preview") { none.isSelected && !departure.exists }
        app.buttons["Abbrechen"].firstMatch.tap()
        waitUntilGone(app.navigationBars["Fahrzeit"])
    }

    /// The next time block of today (the clock stands at 09:30, the new block starts at 10:00) carries "▶ Fokus"; a tap starts
    /// the timer at once and does not open the block's sheet (FO4b).
    func testFocusButtonOnTheRunningBlockStartsFocus() {
        waitFor("Sprechstunde")
        addTimeBlockToTheLiteratureTask()
        let block = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Literatur sichten, ")).firstMatch
        XCTAssertTrue(block.fastWaitForExistence(timeout: Self.timeout), "The time block is not in the day")
        let button = app.buttons[AccessibilityID.Focus.planButton].firstMatch
        XCTAssertTrue(button.fastWaitForExistence(timeout: Self.timeout), "The block carries no focus button")
        // Frames come back as layout values with rounding noise (27.999999999999943 on CI), so the minimums allow half a point.
        XCTAssertGreaterThanOrEqual(button.frame.width, 44 - 0.5, "The focus button is narrower than 44 pt")
        XCTAssertGreaterThanOrEqual(button.frame.height, 28 - 0.5, "The focus button is lower than 28 pt")
        button.tap()
        // The timer runs at once, with the sheet of the timer and not the sheet of the block.
        XCTAssertTrue(app.buttons[AccessibilityID.Focus.pause].fastWaitForExistence(timeout: Self.timeout), "The timer did not start")
        XCTAssertFalse(app.buttons["Zeitblock löschen"].exists, "The sheet of the block opened as well")
    }

    private func revealWeeklyAppointment() -> XCUIElement {
        tapButton("Woche")
        // Today can lie further down in the list; the rows exist only while they are on screen.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sprechstunde")).firstMatch
        eventually("The week is not selected") { app.buttons["Woche"].firstMatch.isSelected }
        // The day and week both expose this appointment during the transition.
        // Query a single snapshot per step so a recycled cell cannot disappear
        // between a separate existence check and a frame read.
        waitUntilScreenIsStable()
        for _ in 0..<8 {
            if let snapshot = try? row.snapshot(), !snapshot.frame.isEmpty,
               snapshot.frame.minY >= app.frame.height * 0.22,
               snapshot.frame.maxY < app.tabBars.firstMatch.frame.minY { break }
            dragPageSlowly(by: -app.frame.height * 0.30)
            waitUntilScreenIsStable()
        }
        XCTAssertTrue(isClearOfBars(row), "The weekly appointment must be reachable")
        return row
    }
}
