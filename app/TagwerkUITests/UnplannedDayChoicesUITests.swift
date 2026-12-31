import XCTest

final class UnplannedDayChoicesUITests: UITestCase {
    override var extraLaunchArguments: [String] {
        ["-TagwerkUITestNow", "2026-12-30T09:30", "-TagwerkUITestRoute", "plan/unplanned"]
    }

    func testWeekMenuOffersTodayAndTomorrowWithoutYesterday() {
        searchForLiteratureTask()
        onScreen(label: "Auf einen Tag einplanen").tap()

        let today = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "30. Dez")).firstMatch
        let tomorrow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "31. Dez")).firstMatch
        let yesterday = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "29. Dez")).firstMatch
        XCTAssertTrue(today.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(tomorrow.exists)
        XCTAssertFalse(yesterday.exists)
    }

    func testPastMonthShowsWhyThereAreNoChoices() {
        tapButton("Monat")
        tapButton("Vorheriger Monat")
        let drawer = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Ungeplant"))
        eventually("The drawer handle is not visible") { drawer.allElementsBoundByIndex.contains { $0.isHittable } }
        drawer.allElementsBoundByIndex.first { $0.isHittable }?.tap()
        searchForLiteratureTask()

        waitFor("Dieser Zeitraum liegt bereits in der Vergangenheit.")
        XCTAssertFalse(app.buttons["Auf einen Tag einplanen"].exists)
    }

    private func searchForLiteratureTask() {
        let search = onScreen(.textField, label: "Ungeplante suchen")
        search.tap()
        search.typeText("Literatur")
        waitFor("Literatur sichten")
    }
}
