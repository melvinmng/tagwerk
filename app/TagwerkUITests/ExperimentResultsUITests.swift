import XCTest

/// Exercise the production comparison in the simulator with six scheduled pairs and one missing B rating.
final class ExperimentResultsUITests: UITestCase {
    override var launchesInSetUp: Bool { false }
    override var extraLaunchArguments: [String] { ["-TagwerkUITestNow", "2027-02-19T20:00"] }

    private func open(allMarked: Bool = false, largest: Bool = false) {
        let screen = allMarked ? "layout.experimentMarkedResults" : "layout.experimentResults"
        let appearance = largest ? ["-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"] : []
        launchApp(extraArguments: ["-TagwerkUITestScreen", screen] + appearance)
        let coverage = app.staticTexts["experiment.coverage"].firstMatch
        XCTAssertTrue(coverage.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(coverage.label, "11 von 12 Tagen bewertet")
    }

    private var filter: XCUIElement { app.switches["experiment.filter"].firstMatch }

    private func heading(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func ratings(_ day: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "experiment.ratings.\(day)").firstMatch
    }

    func testNamedRatingsAndWholePairFilter() throws {
        open()
        let higherA = heading("A höher · 30 Min. freihalten")
        let higherB = heading("B höher · Wie üblich planen")
        dragUntilClearOfBars(higherB, towardsTopWhileAbsent: false, what: "Both named options")
        XCTAssertEqual(higherA.value as? String, "3 von 5")
        XCTAssertEqual(heading("Gleich").value as? String, "1 von 5")
        XCTAssertEqual(higherB.value as? String, "1 von 5")
        XCTAssertEqual(ratings("2027-01-11").label, "A, 30 Min. freihalten, 4. B, Wie üblich planen, 3.")
        XCTAssertEqual(ratings("2027-01-14").label, "A, 30 Min. freihalten, 5. B, Wie üblich planen, 1. Besonderheit")
        XCTAssertEqual(ratings("2027-01-25").label, "A, 30 Min. freihalten, 3. B, Wie üblich planen, 4.")
        XCTAssertEqual(ratings("2027-01-28").label, "A, 30 Min. freihalten, 3. B, Wie üblich planen, 3.")
        XCTAssertFalse(ratings("2027-02-08").exists)
        XCTAssertEqual(ratings("2027-02-11").label, "A, 30 Min. freihalten, 4. B, Wie üblich planen, 2. Besonderheit")
        try Self.exportLayout(app, screen: "Experiment › Paarwerte")

        dragUntilClearOfBars(filter, towardsTopWhileAbsent: true, what: "Comparison filter")
        enableSwitchByDragging(filter)
        // The excluded-pair count inserts a row above the chart in the lazy list.
        dragUntilClearOfBars(higherB, towardsTopWhileAbsent: false, what: "Filtered comparison")
        eventually("Marked pairs were not removed from the denominator") { higherA.value as? String == "1 von 3" }
        XCTAssertFalse(ratings("2027-01-14").exists)
        XCTAssertFalse(ratings("2027-02-11").exists)
        XCTAssertTrue(ratings("2027-01-11").exists)
        XCTAssertEqual(heading("Gleich").value as? String, "1 von 3")
        XCTAssertEqual(higherB.value as? String, "1 von 3")
        try Self.exportLayout(app, screen: "Experiment › Ohne Besonderheiten")
    }

    func testAllMarkedCanBeHiddenAndRestored() throws {
        open(allMarked: true)
        let message = app.staticTexts["experiment.allMarked"].firstMatch
        let higherA = heading("A höher · 30 Min. freihalten")
        dragUntilClearOfBars(filter, towardsTopWhileAbsent: false, what: "Comparison filter")
        XCTAssertFalse(message.exists)
        setSwitchByDragging(filter, to: true)
        XCTAssertTrue(message.fastWaitForExistence(timeout: Self.timeout))
        dragUntilClearOfBars(message, towardsTopWhileAbsent: false, what: "All marked pairs message")
        XCTAssertEqual(message.label, "Alle vollständigen Paare haben eine Markierung.")
        XCTAssertFalse(higherA.exists)
        XCTAssertFalse(ratings("2027-01-11").exists)
        XCTAssertEqual(app.staticTexts["experiment.coverage"].firstMatch.label, "11 von 12 Tagen bewertet")
        try Self.exportLayout(app, screen: "Experiment › Alle markiert")
        dragUntilClearOfBars(filter, towardsTopWhileAbsent: true, what: "Active comparison filter")
        setSwitchByDragging(filter, to: false)
        XCTAssertTrue(higherA.fastWaitForExistence(timeout: Self.timeout))
        dragUntilClearOfBars(higherA, towardsTopWhileAbsent: false, what: "Restored comparison")
        XCTAssertEqual(higherA.value as? String, "3 von 5")
        XCTAssertEqual(ratings("2027-01-11").label, "A, 30 Min. freihalten, 4. B, Wie üblich planen, 3. Besonderheit")
        XCTAssertFalse(message.exists)
    }

    func testNamedRowsGrowAtLargestTextAndKeepVoiceOverDescriptions() throws {
        open()
        let title = "A höher · 30 Min. freihalten"
        let standard = heading(title)
        scrollTo(standard)
        let standardHeight = standard.frame.height
        XCTAssertGreaterThan(standardHeight, 0)

        open(largest: true)
        let large = heading(title)
        dragUntilClearOfBars(large, towardsTopWhileAbsent: false, what: "Large A heading")
        XCTAssertGreaterThan(large.frame.height, standardHeight)
        XCTAssertEqual(large.value as? String, "3 von 5")
        try Self.exportLayout(app, screen: "Experiment › Paarwerte A AX5")
        try AuditAllowlist.audit(app, screen: "AX5/dark Experimente (A)", for: [.textClipped, .sufficientElementDescription])
        let marked = ratings("2027-01-14")
        dragUntilClearOfBars(marked, towardsTopWhileAbsent: false, what: "Flagged rating")
        XCTAssertEqual(marked.label, "A, 30 Min. freihalten, 5. B, Wie üblich planen, 1. Besonderheit")
        let other = heading("B höher · Wie üblich planen")
        dragUntilClearOfBars(other, towardsTopWhileAbsent: false, what: "Large B heading")
        XCTAssertGreaterThan(other.frame.height, standardHeight)
        XCTAssertEqual(other.value as? String, "1 von 5")
        try Self.exportLayout(app, screen: "Experiment › Paarwerte B AX5")
        try AuditAllowlist.audit(app, screen: "AX5/dark Experimente (B)", for: [.textClipped, .sufficientElementDescription])
    }
}
