import XCTest

/// Shared steps of the UI tests of the rating "Anspruch" and of the page Einstellungen › Tagesplaner (day planner S2). The tests are
/// split over classes (`TaskLoadUITests`: behaviour; `AccessibilityAuditTaskLoadUITests`: the audits) so the shards can balance them.
class TaskLoadUITestCase: UITestCase {
    override var extraLaunchArguments: [String] { Self.morningClockArguments }

    let taskTitle = "UI-Test Anspruch"

    // MARK: Elements

    func option(_ name: String) -> XCUIElement { app.buttons[AccessibilityID.TaskLoad.option(name)].firstMatch }
    var caption: XCUIElement { app.staticTexts[AccessibilityID.TaskLoad.caption].firstMatch }

    /// Aufgaben › a new local task, left in the list.
    func createLocalTask() {
        tab("Aufgaben")
        tapButton("Neue Aufgabe")
        onScreen(label: "Lokal").tap()
        typeIn("Titel", text: taskTitle)
        tapButton("Hinzufügen")
    }

    /// Aufgaben › a new local task › its editor.
    func openEditorOfNewLocalTask() {
        createLocalTask()
        openEditor()
    }

    /// The editor of the task that `createLocalTask` created, from the list.
    func openEditor() {
        let row = app.descendants(matching: .any)[AccessibilityID.Tasks.row(taskTitle)]
        // Lazy rows change the estimated list height while scrolling. Follow the actual target
        // in either direction and tap its centre, away from the completion control.
        dragUntilClearOfBars(row, towardsTopWhileAbsent: false, what: taskTitle)
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitForEditorRow()
    }

    /// With the accessibility text sizes the choices are a menu, so the row is found by its identifier, not by a choice.
    func waitForEditorRow() {
        // The row lies below the fields of the task; the form builds it only when it scrolls in.
        let row = app.descendants(matching: .any)[AccessibilityID.TaskLoad.row].firstMatch
        if !row.fastWaitForExistence(timeout: Self.timeout) { scrollTo(row) }
        XCTAssertTrue(row.exists, "The row \"Anspruch\" is not in the editor")
    }

    func assertCaption(_ text: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        eventually("\(message): the caption is \"\(caption.label)\", not \"\(text)\"", file: file, line: line) { self.caption.label == text }
    }

    func save() { tapButton("Sichern") }

    /// Einstellungen › Planen › Tagesplaner.
    func openDayPlannerSettings() {
        tab("Einstellungen")
        openSettingsRow("Tagesplaner", fromTop: false)
        XCTAssertTrue(app.navigationBars["Tagesplaner"].fastWaitForExistence(timeout: Self.timeout), "The page \"Tagesplaner\" did not open")
    }
}

/// The rating "Anspruch" of a task and the page Einstellungen › Tagesplaner. The UI test mode keeps its data in memory, so these tests
/// show that a value reaches the store and comes back within one launch; that it survives a restart is covered by the unit tests of the
/// store and the settings (`TaskLoadStoreTests`, `DayPlannerSettingsTests`).
final class TaskLoadUITests: TaskLoadUITestCase {
    // MARK: Editor

    func testEffortPresetsSaveTheSelectedDuration() {
        openEditorOfNewLocalTask()
        let short = app.buttons[AccessibilityID.TaskLoad.estimate(45)].firstMatch
        let long = app.buttons[AccessibilityID.TaskLoad.estimate(90)].firstMatch
        dragUntilClearOfBars(short, towardsTopWhileAbsent: true, what: "45-minute preset")
        XCTAssertEqual(short.label, "45 Minuten")
        short.tap()
        eventually("The 45-minute preset was not applied") { short.isSelected }
        dragUntilClearOfBars(long, towardsTopWhileAbsent: false, what: "90-minute preset")
        XCTAssertEqual(long.label, "90 Minuten")
        long.tap()
        eventually("The new estimate did not replace the first one") { long.isSelected && !short.isSelected }
        save()
        openEditor()
        dragUntilClearOfBars(long, towardsTopWhileAbsent: true, what: "Saved estimate")
        XCTAssertTrue(long.isSelected, "The editor did not restore the 90-minute estimate")
    }

    func testEditorOffersFourChoicesAndNamesTheSource() throws {
        openEditorOfNewLocalTask()
        for name in ["none", "low", "medium", "high"] { XCTAssertTrue(option(name).exists, "The choice \(name) is missing") }
        assertCaption("keine Angabe", "A new task has no rating")
        XCTAssertTrue(option("none").isSelected, "\"Keine Angabe\" is not selected for a task without a rating")

        option("high").tap()
        assertCaption("von dir gesetzt", "After choosing \"Hoch\"")
        XCTAssertTrue(option("high").isSelected && !option("none").isSelected, "The selection did not move to \"Hoch\"")
        try Self.exportLayout(app, screen: "Aufgaben › Aufwand und Quelle")
        let priority = onScreen(label: "Priorität")
        XCTAssertEqual(priority.value as? String, "P4")
        priority.tap()
        onScreen(label: "P2").tap()
        eventually("The priority field does not show the selected value") {
            self.app.buttons["Priorität"].firstMatch.value as? String == "P2"
        }
        XCTAssertTrue(option("high").isSelected, "Changing the priority changed the load")

        option("none").tap()
        assertCaption("keine Angabe", "\"Keine Angabe\" takes the rating off again")
        XCTAssertTrue(option("none").isSelected)
    }

    func testRatingIsKeptWithSichernAndDroppedWithAbbrechen() {
        openEditorOfNewLocalTask()
        option("low").tap()
        tapButton("Abbrechen")
        openEditor()
        assertCaption("keine Angabe", "\"Abbrechen\" must drop the choice")

        option("medium").tap()
        save()
        openEditor()
        assertCaption("von dir gesetzt", "\"Sichern\" must keep the choice")
        XCTAssertTrue(option("medium").isSelected, "The saved level is not selected")

        // "Keine Angabe" with "Sichern" removes the stored rating.
        option("none").tap()
        save()
        openEditor()
        assertCaption("keine Angabe", "\"Keine Angabe\" with \"Sichern\" must remove the rating")
    }

    func testListDefaultShowsItsSourceAndAnOwnChoiceReplacesIt() {
        // Einstellungen › Tagesplaner › Standard-Anspruch je Liste: "Lokal" gets "Hoch".
        openDayPlannerSettings()
        let localList = app.buttons[AccessibilityID.TaskLoad.settingsListDefault("local")].firstMatch
        dragUntilClearOfBars(localList, towardsTopWhileAbsent: false, what: "Local list default")
        waitUntilScreenIsStable()
        XCTAssertTrue(isClearOfBars(localList))
        localList.tap()
        onScreen(label: "Hoch").tap()
        eventually("The default of the list \"Lokal\" did not change to \"Hoch\"") { localList.value as? String == "Hoch" }

        openEditorOfNewLocalTask()
        assertCaption("Standard der Liste „Lokal“", "A task of a list with a default")
        XCTAssertTrue(option("high").isSelected, "The default of the list is not shown as selected")
        // Tapping the shown level sets it as the own rating, although it is selected already.
        option("high").tap()
        assertCaption("von dir gesetzt", "A tap on the shown default level")
    }

    // MARK: Context menu

    func testContextMenuSetsTheRating() {
        createLocalTask()
        let row = app.descendants(matching: .any)[AccessibilityID.Tasks.row(taskTitle)]
        scrollClearOfTabBar(row).press(forDuration: 1.0)
        // Entries of a context menu carry no identifier; the submenu is found by its label ("Anspruch, <value>").
        let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Anspruch")).firstMatch
        XCTAssertTrue(menu.fastWaitForExistence(timeout: Self.timeout), "The context menu has no \"Anspruch\"")
        menu.tap()
        onScreen(label: "Mittel").tap()
        openEditor()
        assertCaption("von dir gesetzt", "The choice from the context menu")
        XCTAssertTrue(option("medium").isSelected)
    }

    // MARK: Settings

    func testSettingsPageChangesVarietyAndFocusLength() {
        openDayPlannerSettings()
        let variety = app.segmentedControls[AccessibilityID.TaskLoad.settingsVariety].firstMatch
        XCTAssertTrue(variety.fastWaitForExistence(timeout: Self.timeout), "The choice of the variety is missing")
        XCTAssertTrue(variety.buttons["Leicht"].isSelected, "The standard variety is not \"Leicht\"")
        variety.buttons["Stark"].tap()
        eventually("\"Stark\" is not selected") { variety.buttons["Stark"].isSelected }

        let focus = app.buttons[AccessibilityID.TaskLoad.settingsFocus].firstMatch
        XCTAssertEqual(focus.label, "Fokuslänge")
        XCTAssertEqual(focus.value as? String, "90 min")
        focus.tap()
        onScreen(label: "120 min").tap()
        eventually("The focus length did not change to 120 min") { focus.value as? String == "120 min" }

        let recovery = app.buttons[AccessibilityID.TaskLoad.settingsRecovery].firstMatch
        XCTAssertEqual(recovery.label, "Pause nach einer Fokusstrecke")
        XCTAssertEqual(recovery.value as? String, "Aus")
        recovery.tap()
        onScreen(label: "15 min").tap()
        eventually("The pause did not change to 15 min") { recovery.value as? String == "15 min" }

        // Back to the list: the row shows the variety, and the page shows the values again.
        app.navigationBars.buttons.firstMatch.tap()
        let row = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tagesplaner")).firstMatch
        XCTAssertTrue(row.fastWaitForExistence(timeout: Self.timeout), "The row \"Tagesplaner\" is not in the list")
        XCTAssertTrue(row.label.contains("Stark"), "The row does not show the variety: \(row.label)")
        row.tap()
        XCTAssertTrue(app.segmentedControls[AccessibilityID.TaskLoad.settingsVariety].firstMatch.buttons["Stark"].fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(focus.value as? String, "120 min")
        XCTAssertEqual(recovery.value as? String, "15 min")
    }

    func testSettingsSearchFindsTheDayPlanner() {
        tab("Einstellungen")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "The settings have no search field")
        field.tap()
        field.typeText("Tagesplaner")
        let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tagesplaner")).firstMatch
        XCTAssertTrue(hit.fastWaitForExistence(timeout: Self.timeout), "The page is not among the hits")
        hit.tap()
        XCTAssertTrue(app.navigationBars["Tagesplaner"].fastWaitForExistence(timeout: Self.timeout), "The page did not open from the hit")
    }
}
