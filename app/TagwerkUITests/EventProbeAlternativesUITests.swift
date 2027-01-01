import XCTest

private typealias AlternativeID = AccessibilityID.EventProbe.Alternatives

extension EventProbeUITestCase {
    /// A partially exposed action can report as hittable while its centre is under the confirmation bar.
    @discardableResult
    func revealProbeAction(_ action: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let footer = app.staticTexts[AccessibilityID.EventProbe.acceptNote].firstMatch
        guard footer.fastWaitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing confirmation bar", file: file, line: line)
            return false
        }
        for step in 0...24 {
            let top = sheetBar.frame.maxY
            let bottom = footer.frame.minY - 10
            if action.exists {
                let frame = action.frame
                if frame.minY >= top, frame.maxY <= bottom, action.isHittable { return true }
            }
            guard step < 24 else { break }
            let towardsTop = action.exists && action.frame.midY < (top + bottom) / 2
            dragPage(towardsTop: towardsTop, inUpperHalf: true)
            waitUntilScreenIsStable(file: file, line: line)
        }
        XCTFail("Probe action is not fully visible between the bars: \(action)", file: file, line: line)
        return false
    }

    func openProbeAlternativesComparison(file: StaticString = #filePath, line: UInt = #line) {
        waitForResult(file: file, line: line)
        let compareButton = app.buttons[AlternativeID.compare]
        guard revealProbeAction(compareButton, file: file, line: line) else { return }
        compareButton.tap()
        let comparisonBar = app.navigationBars["Alternativen"]
        XCTAssertTrue(comparisonBar.fastWaitForExistence(timeout: Self.timeout),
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
        guard revealProbeAction(choose) else { return }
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
        XCTAssertEqual(app.buttons.matching(identifier: AlternativeID.comparisonChoice).count, 2)
    }

    func testNoAlternativeOffersToExtendTheSearch() {
        showNoProbeAlternative()
        let extend = app.buttons[AlternativeID.extend]
        guard revealProbeAction(extend) else { return }
        extend.tap()
        waitUntilGone(extend)
        XCTAssertTrue(app.staticTexts["Keine Alternative gefunden"].fastWaitForExistence(timeout: Self.timeout))
    }

    func testNoAlternativeReturnsToTheInput() {
        showNoProbeAlternative()
        let changeInput = app.buttons[AlternativeID.changeInput]
        guard revealProbeAction(changeInput) else { return }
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
        // Changing the font size can move the form back to its summary. Restore the
        // alternatives before each independent check so all passes inspect the same rows.
        let passes: [XCUIAccessibilityAuditType] = [
            .all.subtracting([.dynamicType, .textClipped, .elementDetection]),
            .textClipped, .elementDetection, .dynamicType
        ]
        for pass in passes {
            let first = app.buttons.matching(identifier: AlternativeID.choose).firstMatch
            guard revealProbeAction(first), revealProbeAction(app.buttons[AlternativeID.extend]) else { return }
            XCTAssertTrue(first.isHittable, "The first choice scrolled out of the audit area")
            try AuditAllowlist.audit(app, screen: "Terminprobe › Alternativen", for: pass)
        }
    }

    private func auditComparison() throws {
        openProbeAlternativesComparison()
        try AuditAllowlist.audit(app, screen: "Terminprobe › Alternativen vergleichen", for: .all)
    }

    private func auditEmptySearch() throws {
        showNoProbeAlternative()
        // The title alone can be visible while the actions still sit under the fixed footer.
        let change = app.buttons[AlternativeID.changeInput]
        guard revealProbeAction(change) else { return }
        let footer = app.staticTexts[AccessibilityID.EventProbe.acceptNote].firstMatch
        // The action is already above the footer. A second drag can make the
        // form snap back to an earlier section as the final rows settle.
        waitUntilScreenIsStable()
        XCTAssertTrue(app.staticTexts["Keine Alternative gefunden"].firstMatch.isHittable)
        XCTAssertTrue(change.isHittable)
        XCTAssertLessThanOrEqual(change.frame.maxY, footer.frame.minY - 10)
        try AuditAllowlist.audit(app, screen: "Terminprobe › Keine Alternative gefunden", for: .all)
    }

    func testAlternativesAudit() throws { try auditAlternatives() }
    func testAlternativesAuditInDarkMode() throws { try auditAlternatives() }
    func testCompareAudit() throws { try auditComparison() }
    func testCompareAuditInDarkMode() throws { try auditComparison() }
    func testNoAlternativeAudit() throws { try auditEmptySearch() }
    func testNoAlternativeAuditInDarkMode() throws { try auditEmptySearch() }
}
