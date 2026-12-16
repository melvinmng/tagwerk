import XCTest

private typealias AlternativeID = AccessibilityID.EventProbe.Alternatives

extension EventProbeUITestCase {
    func openProbeAlternativesComparison(file: StaticString = #filePath, line: UInt = #line) {
        waitForResult(file: file, line: line)
        let compareButton = app.buttons[AlternativeID.compare]
        scrollTo(compareButton, file: file, line: line)
        compareButton.tap()
        let comparisonBar = app.navigationBars["Alternativen"]
        XCTAssertTrue(comparisonBar.waitForExistence(timeout: Self.timeout),
                      "The comparison did not open", file: file, line: line)
    }

    func showNoProbeAlternative(file: StaticString = #filePath, line: UInt = #line) {
        waitForResult(file: file, line: line)
        scrollTo(app.staticTexts["Keine Alternative gefunden"], file: file, line: line)
    }
}

final class EventProbeAlternativesUITests: EventProbeUITestCase {
    override var sizeArguments: [String] {
        name.contains("InDarkMode") ? ["-TagwerkUITestDark"] : []
    }

    func testAlternativesAreOfferedForADisplacedBlock() {
        waitForResult()
        let displaced = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Verdrängt")).firstMatch
        scrollTo(displaced)
        let first = app.buttons.matching(identifier: AlternativeID.choose).firstMatch
        scrollTo(first)
        XCTAssertTrue(first.isHittable)
    }

    func testChoosingAnAlternativeMovesTheDraftAndWritesNothing() {
        waitForResult()
        let before = summary.label
        let sameDayRow = app.descendants(matching: .any).matching(identifier: AlternativeID.row)
            .matching(NSPredicate(format: "label CONTAINS %@", "am selben Tag")).firstMatch
        let choose = sameDayRow.buttons[AlternativeID.choose]
        scrollTo(choose)
        choose.tap()
        eventually("The draft still shows the original consequences") { summary.exists && summary.label != before }
        XCTAssertFalse(app.buttons["Rückgängig"].exists, "Choosing a suggestion wrote an event")
        discardButton.tap()
        waitUntilGone(sheetBar)
        tapButton("Nächster Tag")
        waitForDayCaption("Morgen")
        let event = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Zahnarzt")).firstMatch
        XCTAssertFalse(event.exists, "The discarded alternative was written to the calendar")
    }

    func testCompareSheetShowsBothAlternatives() {
        openProbeAlternativesComparison()
        XCTAssertTrue(app.staticTexts["Dein Entwurf"].exists)
        XCTAssertTrue(app.staticTexts["Zwei Zeitpunkte mit weniger Folgen"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: AlternativeID.choose).count, 2)
    }

    func testNoAlternativeOffersToExtendTheSearch() {
        showNoProbeAlternative()
        let extend = app.buttons[AlternativeID.extend]
        scrollTo(extend)
        extend.tap()
        waitUntilGone(extend)
        XCTAssertTrue(app.staticTexts["Keine Alternative gefunden"].waitForExistence(timeout: Self.timeout))
    }

    func testNoAlternativeReturnsToTheInput() {
        showNoProbeAlternative()
        let changeInput = app.buttons[AlternativeID.changeInput]
        scrollTo(changeInput)
        changeInput.tap()
        eventually("The draft input did not scroll into view") { titleField.isHittable }
    }

    func testFitsWithoutConsequencesShowsNoAlternatives() {
        waitForResult()
        scrollTo(app.staticTexts["Freie Zeit"].firstMatch)
        XCTAssertFalse(app.buttons.matching(identifier: AlternativeID.choose).firstMatch.exists)
        XCTAssertFalse(app.buttons[AlternativeID.compare].exists)
        XCTAssertFalse(app.staticTexts["Keine Alternative gefunden"].exists)
    }

    private func auditAlternatives() throws {
        waitForResult()
        scrollTo(app.buttons.matching(identifier: AlternativeID.choose).firstMatch)
        try AuditAllowlist.audit(app, screen: "Terminprobe › Alternativen", for: .all)
    }

    private func auditComparison() throws {
        openProbeAlternativesComparison()
        try AuditAllowlist.audit(app, screen: "Terminprobe › Alternativen vergleichen", for: .all)
    }

    private func auditEmptySearch() throws {
        showNoProbeAlternative()
        // The title alone can be visible while the actions still sit under the fixed footer.
        scrollTo(app.buttons[AlternativeID.changeInput])
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "Terminprobe › Keine Alternative gefunden", for: .all)
    }

    func testAlternativesAudit() throws { try auditAlternatives() }
    func testAlternativesAuditInDarkMode() throws { try auditAlternatives() }
    func testCompareAudit() throws { try auditComparison() }
    func testCompareAuditInDarkMode() throws { try auditComparison() }
    func testNoAlternativeAudit() throws { try auditEmptySearch() }
    func testNoAlternativeAuditInDarkMode() throws { try auditEmptySearch() }
}
