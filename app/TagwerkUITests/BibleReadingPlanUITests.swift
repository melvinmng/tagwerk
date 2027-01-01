import XCTest

/// Shared steps of the reading plan UI tests (#239). The tests are split over three classes (`BibleReadingPlanUITests`: creating a plan;
/// `BibleReadingPlanProgressUITests`: start sheet and overview with the demo plan; `BibleReadingPlanLargeTextUITests`: the audits at the
/// largest text size) so the shards of the UI test job can balance them (`ui-test-durations.txt`). The audits are one test each, with a
/// fresh start: a combined run would hit the time limit of the audit.
@MainActor
class BibleReadingPlanUITestCase: BibleStudyUITestCase {
    /// The audits run with the fixed clock, like the other audit classes (the weekday and the time of day change the screens).
    var auditLaunchArguments: [String] { name.contains("Audit") ? AuditAllowlist.fixedClockArguments : [] }

    var summary: XCUIElement { app.staticTexts["readingPlan.setup.summary"].firstMatch }
    var planRow: XCUIElement { app.buttons["readingPlan.row"].firstMatch }
    var progress: XCUIElement { app.descendants(matching: .any)["readingPlan.progress"].firstMatch }

    /// The value of the row "Leseplan" in the Bible Study folder (its second line).
    var planRowValue: String { planRow.value as? String ?? "" }

    /// Aufgaben › Notizen › Bible Study › "Leseplan anlegen".
    func openCreateSheet(file: StaticString = #filePath, line: UInt = #line) {
        openBibleStudyFolder(file: file, line: line)
        XCTAssertTrue(planRow.fastWaitForExistence(timeout: Self.timeout), "The row \"Leseplan anlegen\" is missing", file: file, line: line)
        XCTAssertEqual(planRow.label, "Leseplan anlegen", file: file, line: line)
        planRow.tap()
        XCTAssertTrue(app.buttons["readingPlan.setup.save"].fastWaitForExistence(timeout: Self.timeout), "The sheet \"Leseplan\" did not open",
                      file: file, line: line)
    }

    /// Aufgaben › Notizen › Bible Study › "Leseplan": the overview of the demo plan.
    func openOverview(file: StaticString = #filePath, line: UInt = #line) {
        openBibleStudyFolder(file: file, line: line)
        XCTAssertTrue(planRow.fastWaitForExistence(timeout: Self.timeout), "The row \"Leseplan\" is missing", file: file, line: line)
        XCTAssertEqual(planRow.label, "Leseplan", file: file, line: line)
        planRow.tap()
        // The button below the progress can lie below the fold (a lazy list creates no row there at the largest text size), so the title
        // of the page tells that it is open.
        XCTAssertTrue(app.navigationBars["Leseplan"].fastWaitForExistence(timeout: Self.timeout), "The overview of the plan did not open",
                      file: file, line: line)
    }

    /// Pulls the start sheet up to its large detent. At the medium detent the page behind the sheet and the cut-off form stay in the
    /// tree, and the audit reports them (clipped text, contrast against the dimmed page); the large detent is the screen a reader sees
    /// while choosing a section at the largest text size as well.
    func expandStartSheet() {
        let title = app.navigationBars["Bible Study starten"].firstMatch
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)))
        let tabBar = app.tabBars.firstMatch
        eventually("The start sheet did not grow to its large detent") { !tabBar.exists || !tabBar.isHittable || title.frame.minY < 120 }
    }

    /// The value of the progress bar of the overview; the page is scrolled to its top first, because the list starts at the next section.
    func progressValue(file: StaticString = #filePath, line: UInt = #line) -> String {
        var drags = 0
        while !progress.exists, drags < 8 {
            dragPage(towardsTop: true)
            drags += 1
        }
        XCTAssertTrue(progress.exists, "The progress bar of the plan is missing", file: file, line: line)
        return progress.value as? String ?? ""
    }

    /// Taps the row of a section; the dialog with the one action opens.
    func tapSection(_ number: Int, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.buttons["readingPlan.section.\(number)"].firstMatch
        dragUntilExistsAndHittable(row, what: "The row of section \(number)", file: file, line: line)
        row.tap()
    }

    func openStartSheetFromFolder(file: StaticString = #filePath, line: UInt = #line) {
        openStartSheet(file: file, line: line)
        XCTAssertTrue(app.buttons["bibleStudy.start"].fastWaitForExistence(timeout: Self.timeout), "The start button is missing", file: file, line: line)
    }
}

/// Creating a plan. The demo data holds no plan here; the defaults give Romans (the demo session), one chapter a day.
final class BibleReadingPlanUITests: BibleReadingPlanUITestCase {
    override var extraLaunchArguments: [String] { auditLaunchArguments }

    /// 16 sections that end on a day the clock decides, so only the start of the line is checked; after "Anlegen" the overview is open.
    func testCreatePlanShowsSummaryAndAddsPlanRow() {
        openCreateSheet()
        XCTAssertTrue(summary.fastWaitForExistence(timeout: Self.timeout), "The result line is missing")
        XCTAssertTrue(summary.label.hasPrefix("16 Abschnitte · bis"), "The result line does not name 16 sections and an end: \(summary.label)")
        tapButton("readingPlan.setup.save")
        waitUntilGone(app.buttons["readingPlan.setup.save"])
        XCTAssertTrue(app.navigationBars["Leseplan"].fastWaitForExistence(timeout: Self.timeout), "The overview did not open after creating the plan")
        XCTAssertTrue(app.buttons["readingPlan.startSession"].fastWaitForExistence(timeout: Self.timeout), "The overview has no button to start the section")
        leaveNote()
        XCTAssertTrue(planRow.fastWaitForExistence(timeout: Self.timeout), "The row of the plan is missing in the folder")
        XCTAssertTrue(planRowValue.hasPrefix("Römer · Abschnitt 1 von 16"), "The row does not name the first section: \(planRowValue)")
    }

    func testCreatePlanByVersesChangesSectionCount() {
        openCreateSheet()
        let verses = app.segmentedControls["readingPlan.setup.unit"].buttons["Verse"]
        XCTAssertTrue(verses.fastWaitForExistence(timeout: Self.timeout))
        verses.tap()
        eventually("Verse should be selected") { verses.isSelected }
        eventually("The result line does not name 29 sections: \(summary.label)") { summary.label.hasPrefix("29 Abschnitte") }
    }

    func testWeekdayPresetsRefreshSummaryAndAllowIndividualDays() {
        openCreateSheet()
        let daily = app.buttons["readingPlan.setup.preset.daily"].firstMatch
        let workweek = app.buttons["readingPlan.setup.preset.workweek"].firstMatch
        let weekend = app.buttons["readingPlan.setup.preset.weekend"].firstMatch
        let friday = app.switches["readingPlan.setup.weekday.6"].firstMatch
        scrollTo(summary)
        XCTAssertTrue(daily.isSelected)
        XCTAssertEqual(workweek.label, "Montag bis Freitag")
        let dailySummary = summary.label
        workweek.tap()
        eventually("The workweek should move the end date") {
            workweek.isSelected && friday.value as? String == "1" && summary.label != dailySummary
        }
        let workweekSummary = summary.label
        weekend.tap()
        eventually("Weekend reading should exclude Friday and change the end date") {
            weekend.isSelected && friday.value as? String == "0" && summary.label != workweekSummary
        }
        let weekendSummary = summary.label
        friday.tap()
        eventually("Adding Friday should clear the preset and change the end date") {
            friday.value as? String == "1" && !weekend.isSelected && summary.label != weekendSummary
        }
        daily.tap()
        eventually("Daily reading should restore the original end date") {
            daily.isSelected && summary.label == dailySummary
        }
    }

    func testCreatePlanWithoutReadingDayCannotBeSaved() {
        openCreateSheet()
        for weekday in 1...7 {
            let button = app.switches["readingPlan.setup.weekday.\(weekday)"].firstMatch
            scrollTo(button)
            button.tap()
        }
        XCTAssertTrue(app.staticTexts["readingPlan.setup.noWeekday"].fastWaitForExistence(timeout: Self.timeout), "The hint about the reading days is missing")
        XCTAssertFalse(app.buttons["readingPlan.setup.save"].isEnabled, "A plan without a reading day can be saved")
        XCTAssertFalse(summary.label.contains(" bis "), "The result line still names an end day: \(summary.label)")
    }

    func testCreatePlanAudit() throws {
        openCreateSheet()
        XCTAssertTrue(summary.fastWaitForExistence(timeout: Self.timeout), "The result line is missing")
        // The compact control exposes a separate title, a DatePicker container and
        // a native date button. Verify the actual controls together in the same row.
        let row = app.cells.containing(.datePicker, identifier: "readingPlan.setup.start").firstMatch
        let date = row.datePickers["readingPlan.setup.start"].firstMatch
        let caption = row.staticTexts["Beginn"].firstMatch
        let button = date.buttons.firstMatch
        XCTAssertTrue(date.isHittable && caption.isHittable && button.isHittable)
        XCTAssertEqual(caption.label, "Beginn")
        XCTAssertFalse(button.label.isEmpty)
        XCTAssertFalse((button.value as? String ?? "").isEmpty)
        XCTAssertFalse(caption.frame.intersects(button.frame))
        for (index, label) in ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"].enumerated() {
            let day = app.switches["readingPlan.setup.weekday.\(index + 1)"].firstMatch
            XCTAssertTrue(day.isHittable)
            XCTAssertEqual(day.label, label)
            XCTAssertGreaterThanOrEqual(day.frame.height, Self.minimumTapTarget)
        }
        try AuditAllowlist.audit(app, screen: "Bible Study › Leseplan anlegen", for: .all)
    }
}

/// The start sheet and the overview with the demo plan: Romans, 3 of 16 sections read, one reading day behind, next section 4,1–25.
final class BibleReadingPlanProgressUITests: BibleReadingPlanUITestCase {
    override var extraLaunchArguments: [String] { UITestCase.readingPlanArguments + auditLaunchArguments }

    private var card: XCUIElement { app.buttons["readingPlan.start.card"].firstMatch }

    // MARK: Start sheet

    func testStartSheetOffersPlanSection() {
        openStartSheetFromFolder()
        XCTAssertTrue(card.fastWaitForExistence(timeout: Self.timeout), "The card of the plan is missing")
        XCTAssertTrue(card.isSelected, "The section of the plan is not chosen at the start")
        XCTAssertEqual(app.buttons["bibleStudy.start"].label, "Sitzung starten · Römer 4,1–25")
    }

    /// Another book leaves the plan one tap away: the card offers the section again and one tap on it restores the passage.
    func testOtherBookKeepsPlanOneTapAway() {
        openStartSheetFromFolder()
        tapButton("Eigene Stelle")
        tapButton("Anderes …")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout), "The search field is missing")
        search.tap()
        search.typeText("Offb")
        let book = app.buttons["Offenbarung"].firstMatch
        XCTAssertTrue(book.fastWaitForExistence(timeout: Self.timeout), "The search did not find Offenbarung")
        book.tap()
        let start = app.buttons["bibleStudy.start"]
        eventually("The start button does not name the other book: \(start.label)") { start.label == "Sitzung starten · Offenbarung 1,1" }
        tapButton("Leseplan")
        eventually("One tap on the card did not restore the section: \(start.label)") { start.label == "Sitzung starten · Römer 4,1–25" }
        XCTAssertTrue(card.isSelected, "The card is not chosen again")
        tapButton("Eigene Stelle")
        eventually("The manual passage was lost") { start.label == "Sitzung starten · Offenbarung 1,1" }
    }

    /// Completing a session over the section moves the plan on: the row shows section 5 afterwards.
    func testCompletingSessionAdvancesPlan() {
        startSuggestedSession()
        tapButton("bibleSession.complete")
        let confirm = app.buttons["bibleSession.confirm"]
        XCTAssertTrue(confirm.fastWaitForExistence(timeout: Self.timeout), "The question \"Bis wohin gelesen?\" did not open")
        XCTAssertEqual(confirm.label, "Abschließen · 4,1–25")
        confirm.tap()
        waitUntilGone(app.buttons["bibleSession.complete"])
        leaveNote()
        XCTAssertTrue(planRow.fastWaitForExistence(timeout: Self.timeout), "The row of the plan is missing")
        eventually("The row does not name section 5: \(planRowValue)") { planRowValue.hasPrefix("Römer · Abschnitt 5 von 16") }
    }

    func testStartSheetWithPlanAudit() throws {
        openStartSheetFromFolder()
        XCTAssertTrue(card.fastWaitForExistence(timeout: Self.timeout), "The card of the plan is missing")
        expandStartSheet()
        try AuditAllowlist.audit(app, screen: "Bible Study starten (Leseplan)", for: .all)
    }

    // MARK: Overview

    func testOverviewShowsProgressAndBacklog() {
        openOverview()
        XCTAssertEqual(progressValue(), "3 von 16 Abschnitten gelesen")
        let backlog = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "1 Lesetag im Rückstand")).firstMatch
        XCTAssertTrue(backlog.fastWaitForExistence(timeout: Self.timeout), "The note about the backlog is missing")
        let next = app.buttons["readingPlan.section.4"].firstMatch
        dragUntilExistsAndHittable(next, what: "The row of section 4")
        XCTAssertTrue(next.isSelected, "The next section is not marked")
    }

    func testOverviewMarksSectionReadAndReopensIt() {
        openOverview()
        tapSection(5)
        tapButton("Bis hier als gelesen markieren")
        eventually("The progress does not show 5 sections: \(progressValue())") { progressValue() == "5 von 16 Abschnitten gelesen" }
        tapSection(5)
        tapButton("Ab hier wieder öffnen")
        eventually("The progress does not show 4 sections: \(progressValue())") { progressValue() == "4 von 16 Abschnitten gelesen" }
    }

    func testRedistributeClearsBacklog() {
        openOverview()
        let before = progressValue()
        let backlog = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "1 Lesetag im Rückstand")).firstMatch
        let redistribute = app.buttons["readingPlan.redistribute"].firstMatch
        XCTAssertTrue(redistribute.fastWaitForExistence(timeout: Self.timeout), "\"Ab heute neu verteilen\" is missing")
        redistribute.tap()
        waitUntilGone(backlog)
        waitUntilGone(redistribute)
        tapButton("Rückgängig")
        XCTAssertTrue(backlog.fastWaitForExistence(timeout: Self.timeout), "Undo did not restore the backlog")
        XCTAssertTrue(redistribute.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(progressValue(), before)
    }

    /// A pace of two chapters a day cuts the unread rest into fewer sections; what was read stays read (at least the sections before).
    func testChangePaceKeepsReadSections() {
        openOverview()
        XCTAssertEqual(progressValue(), "3 von 16 Abschnitten gelesen")
        tapButton("readingPlan.menu")
        tapButton("Pensum ändern")
        let stepper = app.descendants(matching: .any)["readingPlan.setup.amount"].firstMatch
        XCTAssertTrue(stepper.fastWaitForExistence(timeout: Self.timeout), "The stepper of the pace is missing")
        stepper.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -22, dy: 0)).tap()
        tapButton("readingPlan.setup.save")
        waitUntilGone(app.buttons["readingPlan.setup.save"])
        eventually("The unread rest was not cut into fewer sections: \(progressValue())") {
            let value = progressValue()
            return value.hasSuffix("Abschnitten gelesen") && !value.hasSuffix("von 16 Abschnitten gelesen") && !value.hasPrefix("0 von")
        }
    }

    private func endPlan() {
        tapButton("readingPlan.menu")
        tapButton("Plan beenden")
        let confirmEnd = app.buttons["Plan beenden"].firstMatch
        XCTAssertTrue(confirmEnd.fastWaitForExistence(timeout: Self.timeout), "The confirmation to end the plan is missing")
        confirmEnd.tap()
    }

    func testResumePlanKeepsProgressAndOffersNextSection() {
        openOverview()
        endPlan()
        tapButton("readingPlan.resume")

        let next = app.buttons["readingPlan.startSession"].firstMatch
        XCTAssertTrue(next.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(next.label, "Sitzung starten · Römer 4,1–25")
        XCTAssertEqual(progressValue(), "3 von 16 Abschnitten gelesen")
        XCTAssertFalse(app.buttons["readingPlan.redistribute"].exists)
    }

    func testEndAndDeletePlan() throws {
        openOverview()
        endPlan()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Beendet am")).firstMatch.fastWaitForExistence(timeout: Self.timeout),
                      "The overview does not say the plan has ended")
        XCTAssertTrue(app.buttons["Neuen Leseplan anlegen"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "\"Neuen Leseplan anlegen\" is missing")
        tapButton("readingPlan.menu")
        tapButton("Plan löschen")
        let confirmDelete = app.buttons["Plan löschen"].firstMatch
        XCTAssertTrue(confirmDelete.fastWaitForExistence(timeout: Self.timeout), "The confirmation to delete the plan is missing")
        confirmDelete.tap()
        XCTAssertTrue(planRow.fastWaitForExistence(timeout: Self.timeout), "The folder did not come back after deleting the plan")
        eventually("The row does not offer to create a plan again: \(planRow.label)") { planRow.label == "Leseplan anlegen" }
        let undo = app.buttons["Rückgängig"].firstMatch
        eventually("Undo is missing from the Bible Study folder") { undo.isHittable }
        try Self.exportLayout(app, screen: "Bible Study › Leseplan gelöscht")
        undo.tap()
        eventually("The closed plan was not restored") { planRow.label == "Leseplan" }
        XCTAssertTrue(undo.fastWaitForNonExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        XCTAssertTrue(planRow.isHittable)
        planRow.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Leseplan"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["Neuen Leseplan anlegen"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testOverviewAudit() throws {
        openOverview()
        _ = progressValue()
        scrollPageClearOfBarEdges()
        // A planned-date line crossed the tab-bar edge in run 49396508410. Finish putting it above the bar before measuring.
        let plannedDates = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "geplant für"))
        let barTop = app.tabBars.firstMatch.frame.minY
        for _ in 0..<4 {
            guard let date = plannedDates.allElementsBoundByIndex.first(where: { $0.frame.minY < barTop && $0.frame.maxY > barTop }) else { break }
            dragPageSlowly(by: -(date.frame.maxY - barTop + 12))
            waitUntilScreenIsStable()
        }
        try AuditAllowlist.audit(app, screen: "Bible Study › Leseplan", for: .all)
    }
}

/// The three new screens in the largest text size (AX5) and dark mode: clipped text and contrast (the Dynamic Type check is left to the
/// default-size audit). Nightly only, like the other AX5 variants of settings pages.
final class BibleReadingPlanLargeTextUITests: BibleReadingPlanUITestCase {
    /// The sheet "Leseplan anlegen" needs a folder without a plan; the other two screens need the demo plan.
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] + AuditAllowlist.fixedClockArguments
            + (name.contains("CreatePlan") ? [] : UITestCase.readingPlanArguments)
    }

    private func audit(_ screen: String) throws {
        try AuditAllowlist.audit(app, screen: "AX5/dark " + screen, for: [.textClipped, .contrast])
    }

    func testCreatePlanAuditLargestTextAndDark() throws {
        openCreateSheet()
        let range = app.buttons["Kapitel von–bis"].firstMatch
        guard range.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing chapter range") }
        let whole = app.buttons["Ganzes Buch"].firstMatch
        XCTAssertTrue(whole.isSelected)
        XCTAssertGreaterThanOrEqual(range.frame.height, Self.minimumTapTarget)
        XCTAssertFalse(range.frame.intersects(whole.frame))
        selectSegment("Kapitel von–bis")
        XCTAssertTrue(app.buttons["readingPlan.setup.fromChapter"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "AX5/dark Bible Study › Kapitelbereich")
        selectSegment("Ganzes Buch")
        waitUntilGone(app.buttons["readingPlan.setup.fromChapter"].firstMatch)
        waitUntilScreenIsStable()
        try audit("Bible Study › Leseplan anlegen")
        scrollTo(summary)
        XCTAssertTrue(summary.isHittable, "The result line must be visible")
        try audit("Bible Study › Leseplan anlegen › Ergebnis")
    }

    func testStartSheetWithPlanAuditLargestTextAndDark() throws {
        openStartSheetFromFolder()
        XCTAssertTrue(app.buttons["readingPlan.start.card"].firstMatch.fastWaitForExistence(timeout: Self.timeout), "The card of the plan is missing")
        expandStartSheet()
        let plan = app.buttons["Leseplan"].firstMatch
        let custom = app.buttons["Eigene Stelle"].firstMatch
        XCTAssertTrue(plan.isSelected && custom.isHittable)
        XCTAssertFalse(plan.frame.intersects(custom.frame))
        XCTAssertGreaterThanOrEqual(custom.frame.height, Self.minimumTapTarget)
        let start = app.buttons["bibleStudy.start"].firstMatch
        XCTAssertTrue(start.isHittable)
        XCTAssertEqual(start.label, "Sitzung starten · Römer 4,1–25")
        XCTAssertFalse(start.frame.intersects(app.buttons["bibleStudy.skipToday"].firstMatch.frame))
        try audit("Bible Study starten (Leseplan)")
    }

    func testOverviewAuditLargestTextAndDark() throws {
        openOverview()
        _ = progressValue()
        let redistribute = app.buttons["readingPlan.redistribute"].firstMatch
        let start = app.buttons["readingPlan.startSession"].firstMatch
        XCTAssertTrue(start.fastWaitForExistence(timeout: Self.timeout))
        _ = reveal(redistribute) { (app.navigationBars["Leseplan"].frame.maxY, start.frame.minY) }
        XCTAssertFalse(redistribute.frame.intersects(start.frame))
        try audit("Bible Study › Leseplan")
    }
}
