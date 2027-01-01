import XCTest

final class RoutineUITests: UITestCase {
    /// Pinned to the morning (09:30), so the morning card, the hour grid and the wrap-up give the same result at every hour of the day,
    /// also shortly before midnight.
    override var extraLaunchArguments: [String] {
        if name.contains("LocalBrainDump") {
            return Self.morningClockArguments + ["-TagwerkLocalPreview", "-TagwerkUITestTextSize", "accessibility5"]
        }
        if name.contains("RecordingBar") { return Self.morningClockArguments + ["-TagwerkDemoVoice"] }
        // The planner and demo entries use the calendar date. A weekday override only affects which cards are offered.
        if name.contains("WeeklyPlanningOnSunday") { return ["-TagwerkUITestNow", "2026-12-27T09:30"] }
        if name.contains("WeeklyPlanning") {
            var clock = ["-TagwerkUITestNow", "2026-12-24T09:30"]
            if name.contains("AssignsOnce") || name.contains("EnglishLargestText") {
                clock.append("-TagwerkUITestWeeklySeries")
            }
            if name.contains("EnglishLargestText") {
                return clock + ["-TagwerkUITestTextSize", "accessibility5", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
            }
            return clock
        }
        if name.contains("LongEveningChecklist") { return Self.morningClockArguments + ["-TagwerkUITestSparseLog"] }
        return Self.morningClockArguments
    }

    func testLocalBrainDumpPreviewAtAX5() throws {
        tab("Erfassen")
        captureButton("Tagesstart").tap()
        XCTAssertTrue(app.navigationBars["Tagesstart"].fastWaitForExistence(timeout: Self.timeout))
        let field = app.textFields["Brain Dump"]
        scrollTo(field, maxSwipes: 20)
        field.tap()
        field.typeText("Raum buchen")
        tapButton(AccessibilityID.Common.hideKeyboard)
        waitUntilGone(app.keyboards.firstMatch)
        let outline = app.buttons["local.outline_brain_dump"].firstMatch
        dragUntilClearOfBars(outline, towardsTopWhileAbsent: false, what: "Local brain dump preview")
        outline.tap()
        waitFor("Teamtreffen am Freitag")
        let save = app.buttons["Als neue Notiz sichern"]
        XCTAssertTrue(save.fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "AX5 Lokale Vorschau", for: [.textClipped, .contrast])
        let task = app.buttons["Lokale Aufgabe anlegen: Raum buchen"]
        scrollTo(task)
        XCTAssertTrue(task.isHittable)
        tapButton("Schließen")
        waitUntilGone(app.navigationBars["Lokale Vorschau"])
        dragUntilClearOfBars(field, towardsTopWhileAbsent: true, what: "Original brain dump")
        XCTAssertEqual(field.value as? String, "Raum buchen")
    }

    // The deep links `tagwerk://routine/start` and `tagwerk://routine/evening` are covered by the AppRoute unit tests;
    // the system confirmation of a custom URL scheme makes them unreliable in a UI test, so the sheets open from the
    // routine cards of "Erfassen".
    func testMorningAndEveningSheets() {
        tab("Erfassen")
        captureButton("Tagesstart").tap()
        XCTAssertTrue(app.navigationBars["Tagesstart"].fastWaitForExistence(timeout: Self.timeout), "The morning sheet did not open")
        let brainDump = app.textFields["Brain Dump"]
        XCTAssertTrue(brainDump.fastWaitForExistence(timeout: Self.timeout))
        scrollTo(brainDump)
        brainDump.tap()
        brainDump.typeText("UI-Test")
        tapButton("Abschließen")
        waitUntilGone(app.navigationBars["Tagesstart"])

        captureButton("Tagesabschluss").tap()
        XCTAssertTrue(app.navigationBars["Tagesabschluss"].fastWaitForExistence(timeout: Self.timeout), "The evening sheet did not open")
        waitFor("Bible Study starten")
    }

    func testLongEveningChecklistCanAddAndCheckLaterItems() {
        tab("Einstellungen")
        openSettingsRow("Routinen", fromTop: false)
        // The sparse fixture starts with five checklist items, four with reminders.
        let add = app.buttons["Punkt hinzufügen"].firstMatch
        let editor = app.navigationBars["Neuer Punkt"]
        for number in 6...10 {
            scrollTo(add)
            XCTAssertTrue(add.isEnabled, "Item \(number) should be addable")
            add.tap()
            XCTAssertTrue(editor.fastWaitForExistence(timeout: Self.timeout))
            typeIn("Name", text: "Check \(number)")
            // The keyboard also exposes a Done button that only dismisses the keyboard.
            let save = editor.buttons["Fertig"]
            eventually("The new item should be ready to save") { save.isEnabled && save.isHittable }
            save.tap()
            waitUntilGone(editor)
        }

        tab("Erfassen")
        captureButton("Tagesabschluss").tap()
        XCTAssertTrue(app.navigationBars["Tagesabschluss"].fastWaitForExistence(timeout: Self.timeout))
        let tenth = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Check 10")).firstMatch
        scrollTo(tenth)
        XCTAssertEqual(tenth.value as? String, "offen")
        tenth.tap()
        eventually("Item 10 should be checked") { tenth.value as? String == "erledigt" }
    }

    /// RO3: journal and Bible Study sit in one section "Zeit mit Gott" in the evening wrap-up.
    func testEveningShowsTimeWithGodWithState() throws {
        tab("Erfassen")
        captureButton("Tagesabschluss").tap()
        XCTAssertTrue(app.navigationBars["Tagesabschluss"].fastWaitForExistence(timeout: Self.timeout), "The evening sheet did not open")
        let heading = app.staticTexts["Zeit mit Gott"].firstMatch
        scrollTo(heading)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tagebuch schreiben")).firstMatch.exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Bible Study starten")).firstMatch.exists)
        let alarm = app.buttons["wake.tomorrow"].firstMatch
        scrollTo(alarm)
        let tomorrow = app.staticTexts["routine.tomorrow"].firstMatch
        scrollTo(tomorrow)
        XCTAssertLessThanOrEqual(alarm.frame.maxY, tomorrow.frame.minY)
        try Self.exportLayout(app, screen: "Tagesabschluss › Morgen")
    }

    /// RO3: with the place set to "In beiden", the morning start offers Bible Study, and no journal row.
    func testMorningShowsBibleStudyWhenOfferedThere() {
        tab("Einstellungen")
        openSettingsRow("Routinen", fromTop: false)
        // BS6: the place of Bible Study is chosen on its own page.
        let page = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Bible Study")).firstMatch
        scrollTo(page)
        page.tap()
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Bible Study anbieten")).firstMatch
        scrollTo(picker)
        picker.tap()
        tapButton("In beiden")
        tab("Erfassen")
        captureButton("Tagesstart").tap()
        XCTAssertTrue(app.navigationBars["Tagesstart"].fastWaitForExistence(timeout: Self.timeout), "The morning sheet did not open")
        let bible = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Bible Study starten")).firstMatch
        scrollTo(bible)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tagebuch")).firstMatch.exists,
                       "The morning start has no journal row")
    }

    /// RO1b: dream log first, then gratitude, then the brain dump, the focus shortcut above them.
    func testMorningSheetOrder() {
        tab("Erfassen")
        captureButton("Tagesstart").tap()
        XCTAssertTrue(app.navigationBars["Tagesstart"].fastWaitForExistence(timeout: Self.timeout), "The morning sheet did not open")
        let dream = app.staticTexts["Dream Log"].firstMatch
        let gratitude = app.staticTexts["Dankbar für"].firstMatch
        let brainDump = app.staticTexts["Brain Dump"].firstMatch
        XCTAssertTrue(dream.fastWaitForExistence(timeout: Self.timeout), "Dream Log heading missing")
        XCTAssertTrue(gratitude.exists && brainDump.exists, "Headings of the morning sheet missing")
        XCTAssertLessThan(dream.frame.minY, gratitude.frame.minY, "The dream log comes first")
        XCTAssertLessThan(gratitude.frame.minY, brainDump.frame.minY, "The gratitude comes before the brain dump")
    }

    /// RO3b: the focus shortcut closes the sheet and shows "Planen" without marking the start as done.
    func testFocusHintOpensPlanWithoutCompleting() {
        tab("Erfassen")
        captureButton("Tagesstart").tap()
        XCTAssertTrue(app.navigationBars["Tagesstart"].fastWaitForExistence(timeout: Self.timeout), "The morning sheet did not open")
        let row = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Fokus für heute.*")).firstMatch
        scrollTo(row)
        row.tap()
        waitUntilGone(app.navigationBars["Tagesstart"])
        XCTAssertTrue(app.tabBars.buttons["Planen"].isSelected, "\"Planen\" should be shown")
        tab("Erfassen")
        _ = captureButton("Tagesstart")
        _ = onScreen(label: "Tagesstart.*Starten", matching: true)
    }

    /// RO5b: the card "Willst du etwas ändern?" appears below the brain dump once it holds text, and not before.
    func testChangeCardAppearsWithText() {
        tab("Erfassen")
        captureButton("Tagesstart").tap()
        XCTAssertTrue(app.navigationBars["Tagesstart"].fastWaitForExistence(timeout: Self.timeout), "The morning sheet did not open")
        let brainDump = app.textFields["Brain Dump"]
        scrollTo(brainDump)
        XCTAssertFalse(app.staticTexts["Willst du etwas ändern?"].exists, "The card shows before there is any text")
        brainDump.tap()
        brainDump.typeText("Kopf voll wegen Umzug")
        waitFor("Willst du etwas ändern?")
        waitFor("Als Aufgabe anlegen")
        // The sheet hangs on the stack of the morning sheet, not on the brain dump row: "Als Aufgabe anlegen" opens it.
        // `tap` scrolls the button into view itself. `scrollTo` only drags towards the end of the form, so it carries a button that is
        // not hittable yet (the keyboard is still up) out of the screen and never finds it again.
        tapButton("Als Aufgabe anlegen")
        XCTAssertTrue(app.navigationBars["Neue Aufgabe"].fastWaitForExistence(timeout: Self.timeout), "The new task sheet did not open")
        tapButton("Abbrechen")
        waitUntilGone(app.navigationBars["Neue Aufgabe"])
    }

    /// RO8b: the questions of the weekly reflection stay above their fields, also after something was typed.
    func testReflectionQuestionsStayVisibleWithAnswer() {
        tab("Erfassen")
        onScreen(label: "Wochenrückblick", matching: true).tap()
        XCTAssertTrue(app.navigationBars["Wochenrückblick"].fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        let question = app.staticTexts["Was lief gut?"].firstMatch
        let shortcut = app.buttons["Woche reflektieren"].firstMatch
        scrollTo(shortcut, maxSwipes: 18)
        shortcut.tap()
        eventually("The reflection shortcut did not reach the questions") { question.exists && question.isHittable }
        waitUntilScreenIsStable()
        // A multi-line field shows up as a text view or as a text field, depending on the system version.
        let asField = app.textFields["Was lief gut?"].firstMatch
        let field = asField.fastWaitForExistence(timeout: 2) ? asField : app.textViews["Was lief gut?"].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "The field of the first question is missing")
        field.tap()
        field.typeText("Kapitel 2 fertig")
        XCTAssertTrue(app.staticTexts["Was lief gut?"].firstMatch.exists, "The question disappeared with the answer")
        XCTAssertTrue(app.staticTexts["Belastet mich etwas?"].firstMatch.exists)
    }

    private func openWeeklyPlanning(reviewing week: String, english: Bool = false) {
        tab(english ? "Log" : "Erfassen")
        let title = english ? "Weekly review" : "Wochenrückblick"
        let review = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        scrollTo(review)
        review.tap()
        XCTAssertTrue(app.navigationBars[title].fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        let shortcut = app.buttons[english ? "Reflect on this week" : "Woche reflektieren"].firstMatch
        scrollTo(shortcut, maxSwipes: 18)
        shortcut.tap()
        let question = app.staticTexts[english ? "What went well?" : "Was lief gut?"].firstMatch
        eventually("The reflection shortcut did not reach the questions") { question.exists && question.isHittable }
        waitUntilScreenIsStable()
        let start = app.buttons[english ? "Start the weekly planning" : "Wochenplanung starten"].firstMatch
        dragUntilClearOfBars(start, towardsTopWhileAbsent: false, what: "Weekly planning action")
        start.tap()
        XCTAssertTrue(app.navigationBars[english ? "Weekly planning" : "Wochenplanung"].fastWaitForExistence(timeout: Self.timeout), "The weekly planning did not open")
        let heading = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", week, english ? "Step 1 of 5" : "Schritt 1 von 5")
        ).firstMatch
        XCTAssertTrue(heading.fastWaitForExistence(timeout: Self.timeout), "The planner should review \(week)")
    }

    private func planningLabel(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    func testRecordingBarHidesSendForBrainDump() {
        tab("Erfassen")
        captureButton("Tagesstart").tap()
        let field = app.textFields["Brain Dump"]
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        scrollTo(field)
        let microphones = app.buttons.matching(NSPredicate(format: "label == %@", "Sprechen")).allElementsBoundByIndex.filter { $0.isHittable }
        guard let microphone = microphones.min(by: { abs($0.frame.midY - field.frame.midY) < abs($1.frame.midY - field.frame.midY) }) else {
            return XCTFail("The brain dump microphone is missing")
        }
        microphone.tap()
        let next = app.buttons["Weiter"].firstMatch
        if next.fastWaitForExistence(timeout: 2) { next.tap() }
        let done = app.buttons["Aufnahme beenden"].firstMatch
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Aufnahme verwerfen"].exists)
        XCTAssertFalse(app.buttons["Senden"].exists)
        done.tap()
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
    }

    func testWeeklyPlanningOnSundayReviewsTheRunningWeek() {
        openWeeklyPlanning(reviewing: "KW 52")
        XCTAssertTrue(planningLabel("1 Training").fastWaitForExistence(timeout: Self.timeout), "The current week should include the demo run")
        XCTAssertFalse(planningLabel("Keine Mahlzeiten, Getränke oder Trainings erfasst.").exists)
    }

    private func openCapacityStep(english: Bool = false) {
        openWeeklyPlanning(reviewing: english ? "Week 51" : "KW 51", english: english)
        for number in 2...4 {
            tapButton(english ? "Continue" : "Weiter")
            let step = english ? "Step \(number) of 5" : "Schritt \(number) von 5"
            XCTAssertTrue(planningLabel(step).fastWaitForExistence(timeout: Self.timeout))
            if number == 3 {
                let due = planningLabel("Literatur sichten")
                scrollTo(due, maxSwipes: 18)
            }
        }
    }

    private func weeklyDay(_ number: Int) -> XCUIElement {
        app.descendants(matching: .any)[AccessibilityID.WeekPlanning.day("2026-12-\(number)")].firstMatch
    }

    private var literatureMenu: XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                         AccessibilityID.WeekPlanning.assign, "Literatur sichten")).firstMatch
    }

    private var plannedLiterature: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@ AND label CONTAINS %@",
            AccessibilityID.WeekPlanning.task, "Literatur sichten", "Geplant am Fr. 25.12."
        )).firstMatch
    }

    // At AX5 the bottom actions occupy the lower third of the sheet.
    // A recurring task can be taller than the entire remaining list.
    private func revealPlanningRow(_ row: XCUIElement, maxSwipes: Int) {
        for _ in 0..<maxSwipes {
            if row.exists && row.isHittable { return }
            // Avoid momentum skipping a whole day between snapshots.
            dragPageSlowly(by: -app.frame.height * 0.26)
        }
        XCTAssertTrue(row.exists && row.isHittable, "The planning row is not reachable")
    }

    private func checkTrainingDetails(english: Bool) {
        let training = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", AccessibilityID.WeekPlanning.task, "Training"
        )).firstMatch
        revealPlanningRow(training, maxSwipes: 24)
        if english {
            // The first hittable point may leave the title behind the fixed action bar.
            dragPage(toPlace: training, atTopBelowNavigationBar: 40)
        }
        let label = training.label
        XCTAssertTrue(label.contains(english ? "Recurring · 45 min remaining" : "Wiederholung · 45 min offen"), label)
        XCTAssertTrue(label.contains(english ? "Planned for Fri 25/12" : "Geplant am Fr. 25.12."), label)
        XCTAssertTrue(label.contains(english ? "Time blocks · Fri 25/12" : "Zeitblöcke · Fr. 25.12."), label)
        XCTAssertTrue(label.contains(english ? "Due on Fri 25/12 16:45" : "Fällig am Fr. 25.12. 16:45"), label)
    }

    func testWeeklyPlanningAssignsOnceAndReturnsFromTheRealCalendarToFinish() {
        openCapacityStep()
        for day in 21...24 {
            let header = weeklyDay(day)
            scrollTo(header, maxSwipes: 12)
            XCTAssertTrue(header.label.contains("\(day).12."))
            if day == 24 { XCTAssertTrue(header.label.contains("frei")) }
        }
        let menu = literatureMenu
        scrollTo(menu)
        menu.tap()
        let friday = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR (label BEGINSWITH %@ AND label CONTAINS %@)",
            AccessibilityID.WeekPlanning.choice("2026-12-25"), "Fr. 25.12.", "nach Fälligkeit"
        )).firstMatch
        XCTAssertTrue(friday.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(friday.label.contains("nach Fälligkeit"))
        friday.tap()
        waitUntilGone(menu)
        for day in 25...27 {
            scrollTo(weeklyDay(day), maxSwipes: 12)
            if day == 25 {
                scrollTo(plannedLiterature)
                XCTAssertTrue(plannedLiterature.label.contains("Fällig am Do. 24.12."))
                XCTAssertFalse(literatureMenu.exists)
                checkTrainingDetails(english: false)
            }
        }
        let open = app.buttons[AccessibilityID.WeekPlanning.openCalendar].firstMatch
        let target = scrollClearOfTabBar(open, above: app.buttons["Zurück"].firstMatch, maxSwipes: 20)
        XCTAssertTrue(open.isEnabled)
        target.tap()
        waitUntilGone(app.navigationBars["Wochenplanung"])
        eventually("The planner should open the actual week tab") {
            self.app.tabBars.buttons["Planen"].isSelected && self.app.buttons["Woche"].firstMatch.isSelected
        }
        let resume = app.buttons[AccessibilityID.WeekPlanning.resume].firstMatch
        XCTAssertTrue(resume.fastWaitForExistence(timeout: Self.timeout))
        resume.tap()
        XCTAssertTrue(planningLabel("Schritt 4 von 5").fastWaitForExistence(timeout: Self.timeout))
        scrollTo(plannedLiterature, maxSwipes: 20)
        tapButton("Weiter")
        XCTAssertTrue(planningLabel("Schritt 5 von 5").fastWaitForExistence(timeout: Self.timeout))
        tapButton("Fertig")
        waitUntilGone(app.navigationBars["Wochenplanung"])
        XCTAssertFalse(resume.exists)
    }

    func testWeeklyPlanningEnglishLargestTextExposesCapacityAndAssignmentForVoiceOver() throws {
        openCapacityStep(english: true)
        let header = weeklyDay(24)
        revealPlanningRow(header, maxSwipes: 32)
        XCTAssertTrue(header.label.contains("Thu 24/12"))
        XCTAssertTrue(header.label.contains("free"))
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Weekly planning capacity at AX5", for: [.textClipped, .contrast])
        let menu = literatureMenu
        revealPlanningRow(menu, maxSwipes: 24)
        XCTAssertGreaterThanOrEqual(menu.frame.height, Self.minimumTapTarget)
        XCTAssertTrue(menu.label.contains("Assign “Literatur sichten” to a day"))
        XCTAssertTrue((menu.value as? String)?.contains("Due on Thu 24/12") == true)
        checkTrainingDetails(english: true)
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Weekly recurring task at AX5", for: [.textClipped, .contrast])
        XCTAssertTrue(app.buttons["Continue"].firstMatch.isHittable)
        tapButton("Continue")
        XCTAssertTrue(planningLabel("Step 5 of 5").fastWaitForExistence(timeout: Self.timeout))
        tapButton("Done")
        waitUntilGone(app.navigationBars["Weekly planning"])
    }

    func testWeeklyPlanningHasOneForwardAction() throws {
        openWeeklyPlanning(reviewing: "KW 51")
        XCTAssertTrue(planningLabel("Keine Mahlzeiten, Getränke oder Trainings erfasst.").fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(planningLabel("Kein Training").exists)
        XCTAssertFalse(planningLabel("Kein Wasser erfasst").exists)
        try Self.exportLayout(app, screen: "Wochenplanung › Schritt 1")
        XCTAssertFalse(app.buttons["Überspringen"].exists)
        tapButton("Weiter")
        XCTAssertTrue(planningLabel("Schritt 2 von 5 · danach: Fälligkeiten der neuen Woche").fastWaitForExistence(timeout: Self.timeout))
        try Self.exportLayout(app, screen: "Wochenplanung › Schritt 2")
        for number in 3...5 {
            tapButton("Weiter")
            XCTAssertTrue(planningLabel("Schritt \(number) von 5").fastWaitForExistence(timeout: Self.timeout))
            try Self.exportLayout(app, screen: "Wochenplanung › Schritt \(number)")
        }
        XCTAssertFalse(app.buttons["Weiter"].exists)
        XCTAssertTrue(app.buttons["Fertig"].isHittable)
        tapButton("Zurück")
        XCTAssertTrue(planningLabel("Schritt 4 von 5").fastWaitForExistence(timeout: Self.timeout))
    }
}
