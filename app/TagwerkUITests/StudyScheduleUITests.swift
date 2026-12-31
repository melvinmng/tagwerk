import XCTest

final class StudyScheduleUITests: DayPlannerUITestCase {
    override var extraLaunchArguments: [String] {
        var arguments = Self.plannerDayArguments + ["-TagwerkUITestModules", "studyGoals", "-TagwerkUITestStudySchedule"]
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
        let warning = element("study.excluded")
        scrollTo(warning)
        XCTAssertTrue(warning.label.contains(action))
        XCTAssertEqual(warning.value as? String, "Archive")
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Study deadline AX5", for: [.textClipped, .contrast])
    }

    func testTodayIsOnlyProposedAfterSelectionAndPlanning() {
        openGoals()
        let select = app.buttons["study.select"].firstMatch
        scrollTo(select)
        XCTAssertEqual(select.value as? String, "Atlas, Island")
        select.tap()
        let withdraw = app.buttons["study.withdraw"].firstMatch
        XCTAssertTrue(withdraw.waitForExistence(timeout: Self.timeout))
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
