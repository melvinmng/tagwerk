import XCTest

final class StudyScheduleUITests: DayPlannerUITestCase {
    override var extraLaunchArguments: [String] {
        var arguments = Self.plannerDayArguments + ["-TagwerkUITestModules", "studyGoals", "-TagwerkUITestStudySchedule"]
        if name.contains("EmptyStudy") { arguments.removeAll { $0 == "-TagwerkUITestStudySchedule" } }
        if name.contains("English") { arguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"] }
        if name.contains("AX5") { arguments += ["-TagwerkUITestTextSize", "accessibility5"] }
        if name.contains("InvalidDate") { arguments.append("-TagwerkUITestInvalidStudyDate") }
        return arguments
    }

    private func openGoals() {
        tab("Plugins")
        let tile = app.buttons["plugins.studyGoals"].firstMatch
        scrollTo(tile)
        tile.tap()
        let title = name.contains("English") ? "Study goals" : "Lernziele"
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: Self.timeout))
        let result = name.contains("InvalidDate") ? "study.incomplete" : "study.summary"
        XCTAssertTrue(element(result).waitForExistence(timeout: Self.timeout))
    }

    func testEmptyStudyExample() throws {
        tab("Plugins")
        let tile = app.buttons["plugins.studyGoals"].firstMatch
        scrollTo(tile)
        tile.tap()
        XCTAssertTrue(app.staticTexts["Was schaffe ich bis zur Prüfung?"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapButton("Beispiel · Statistik am 18. Juni")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Konfidenzintervalle")).firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["study.addUnit"].firstMatch.exists)
        try Self.exportLayout(app, screen: "Lernziele · Beispiel")
    }

    func testInvalidDateAX5() throws {
        try checkInvalidDate(summary: "Die Summen sind unvollständig", action: "Prüfe das Prüfungsdatum")
    }

    func testInvalidDateEnglishAX5() throws {
        try checkInvalidDate(summary: "The totals are incomplete", action: "Check the exam date")
    }

    private func checkInvalidDate(summary: String, action: String) throws {
        openGoals()
        XCTAssertTrue(element("study.incomplete").label.contains(summary))
        let select = app.buttons["study.select"].firstMatch
        scrollTo(select)
        XCTAssertEqual(select.value as? String, "Atlas, Island")
        let navigation = app.navigationBars.firstMatch
        let tabs = app.tabBars.firstMatch
        // At AX5 the goal and its explanation together exceed the visible list height.
        // Put their shared row boundary at opposite ends of two audited viewports.
        let edit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Archive")).firstMatch
        scrollTo(edit)
        waitUntilScreenIsStable()
        dragPage(toPlace: edit, atTopBelowNavigationBar: tabs.frame.minY - navigation.frame.maxY - edit.frame.height - 12)
        XCTAssertTrue(isClearOfBars(edit), "The complete goal editor must be visible")
        try AuditAllowlist.audit(app, screen: "Study goal editor AX5", for: [.textClipped, .contrast])

        let warning = element("study.excluded")
        scrollTo(warning)
        waitUntilScreenIsStable()
        dragPage(toPlace: warning, atTopBelowNavigationBar: 12)
        XCTAssertTrue(isClearOfBars(warning), "The complete deadline warning must be visible")
        XCTAssertTrue(warning.label.contains(action))
        XCTAssertEqual(warning.value as? String, "Archive")
        waitUntilScreenIsStable()
        XCTAssertGreaterThanOrEqual(warning.frame.minY, navigation.frame.maxY)
        XCTAssertLessThanOrEqual(warning.frame.maxY, tabs.frame.minY)
        try AuditAllowlist.audit(app, screen: "Study deadline AX5", for: [.textClipped, .contrast])
    }

    func testTodayIsOnlyProposedAfterSelectionAndPlanning() throws {
        openGoals()
        let select = app.buttons["study.select"].firstMatch
        scrollTo(select)
        XCTAssertEqual(select.value as? String, "Atlas, Island")
        select.tap()
        let withdraw = app.buttons["study.withdraw"].firstMatch
        XCTAssertTrue(withdraw.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Ausgewählt · noch nicht gebucht"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        withdraw.tap()
        XCTAssertTrue(select.waitForExistence(timeout: Self.timeout))
        select.tap()
        XCTAssertTrue(withdraw.waitForExistence(timeout: Self.timeout))
        openPlannerDay()
        XCTAssertFalse(placement("Lernzeit").exists)
        planTheDay()
        let proposal = placement("Lernzeit")
        guard revealInDayView(proposal) else { return }
        XCTAssertFalse(proposal.label.contains("Island"))
        XCTAssertFalse(proposal.label.contains("Private question"))
        applyThePlan()
        try openConfirmedFocus(english: false)
        tapButton(AccessibilityID.Focus.stop)
        waitUntilGone(app.buttons[AccessibilityID.Focus.stop].firstMatch)
        XCTAssertFalse(app.buttons["study.closeReview"].firstMatch.exists)
    }

    private func openConfirmedFocus(english: Bool) throws {
        let prefix = english ? "Study time," : "Lernzeit,"
        let booked = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        guard revealInDayView(booked, english: english) else { return }
        XCTAssertFalse(booked.label.contains("Atlas") || booked.label.contains("Island"))
        booked.tap()
        let start = app.buttons["study.block.startFocus"].firstMatch
        XCTAssertTrue(app.staticTexts["entry.title"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        dragUntilClearOfBars(start, towardsTopWhileAbsent: false, what: "Start from calendar")
        XCTAssertTrue(start.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(start.label, english ? "Start study focus" : "Lernfokus starten")
        XCTAssertGreaterThanOrEqual(start.frame.height, Self.minimumTapTarget)
        for text in ["Island", "Atlas", "Private question"] {
            XCTAssertFalse(app.staticTexts[text].firstMatch.exists)
        }
        if english {
            waitUntilScreenIsStable()
            try AuditAllowlist.audit(app, screen: "Study block AX5", for: [.textClipped, .sufficientElementDescription])
        }
        start.tap()
        XCTAssertTrue(app.buttons["focus.profile.choose"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        tapButton(AccessibilityID.Focus.startSheetStart)
        XCTAssertTrue(app.buttons[AccessibilityID.Focus.stop].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testEnglishConfirmedBlockOpensItsReviewAX5() throws {
        openGoals()
        let select = app.buttons["study.select"].firstMatch
        dragUntilClearOfBars(select, towardsTopWhileAbsent: false, what: "Select study unit")
        select.tap()
        XCTAssertTrue(app.buttons["study.withdraw"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        openPlannerDay(english: true)
        planTheDay(english: true)
        applyThePlan(english: true)
        try openConfirmedFocus(english: true)
        let finish = app.buttons["study.finish"].firstMatch
        dragUntilClearOfBars(finish, towardsTopWhileAbsent: false, what: "Finish study focus")
        finish.tap()
        XCTAssertTrue(app.staticTexts["Island"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Private question"].firstMatch.exists)
        let rating = app.buttons["study.rate.hard"].firstMatch
        dragUntilClearOfBars(rating, towardsTopWhileAbsent: false, what: "Rate recall")
        XCTAssertEqual(rating.label, "Shaky")
        XCTAssertEqual(rating.value as? String, "Recalled with difficulty")
        XCTAssertFalse(app.staticTexts["study.nextReview"].firstMatch.exists)
        rating.tap()
        XCTAssertTrue(app.staticTexts["study.nextReview"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
    }

    func testEnglishDayAndWeekLoadAX5() throws {
        openGoals()
        let summary = element("study.summary")
        XCTAssertTrue(summary.label.contains("30"))
        XCTAssertTrue(summary.label.contains("Study time shortfall"))
        let loads = element("study.loads")
        scrollTo(loads)
        loads.tap()
        let week = element("study.week")
        XCTAssertTrue(week.waitForExistence(timeout: Self.timeout))
        XCTAssertTrue(week.label.contains("Week of"))
        let day = element("study.day")
        scrollTo(day)
        XCTAssertTrue(day.label.contains("Island"))
        XCTAssertTrue(day.label.contains("30"))
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Study plan AX5", for: [.textClipped, .contrast])
    }
}
