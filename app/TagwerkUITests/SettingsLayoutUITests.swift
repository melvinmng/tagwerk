import XCTest

/// The settings index, the launch route and these tests all use the same destinations.
/// A fresh process per page avoids carrying search, sheet or navigation state into the next audit.
class SettingsLayoutTestCase: UITestCase {
    override var launchesInSetUp: Bool { false }

    func inspect(_ page: SettingsDestination) throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.\(page.rawValue)"])
        let title = String(localized: page.title)
        let bar = app.navigationBars[title].firstMatch
        guard bar.fastWaitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing settings page \(page.rawValue) with title \(title)")
            return
        }
        if page == .aiVoice { waitUntilGone(app.staticTexts["…"].firstMatch) }
        switch page {
        case .deadlineCalendars, .calendars, .reminderLists:
            let source = page == .reminderLists ? "Demo Aufgaben" : "Demo Uni"
            let item = app.buttons[source].firstMatch
            // EventKit order varies. A lazy list may not have built the demo row yet.
            dragUntilClearOfBars(item, towardsTopWhileAbsent: false, what: "Source after direct navigation")
        default: break
        }
        eventually("The back control is not reachable on \(page.rawValue)") { bar.buttons.firstMatch.isHittable }
        try AuditAllowlist.audit(app, screen: "Einstellungen › \(title)", for: [.textClipped])
    }
}

final class PlanningSettingsLayoutUITests: SettingsLayoutTestCase {
    func testWorkSchedule() throws { try inspect(.workSchedule) }

    func testWorkHoursCopyShowsSourceAndScopeAtLargestText() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.workSchedule", "-TagwerkUITestTextSize", "accessibility5"])
        let copy = app.buttons["Arbeitszeit von Montag kopieren"].firstMatch
        scrollClearOfTabBar(copy).tap()

        let confirmation = app.alerts["Arbeitszeit kopieren?"].firstMatch
        guard confirmation.fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("The work hours copy confirmation did not open")
        }
        let message = confirmation.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Arbeitszeit von Montag")).firstMatch
        guard message.exists else { return XCTFail("The confirmation did not name the source weekday") }
        for expected in ["9:00", "18:00", "Dienstag", "Mittwoch", "Donnerstag", "Freitag"] {
            XCTAssertTrue(message.label.contains(expected), "The confirmation is missing \(expected)")
        }
        XCTAssertFalse(message.label.contains("Samstag"))
        XCTAssertFalse(message.label.contains("Sonntag"))
        XCTAssertTrue(confirmation.buttons["Kopieren"].isEnabled)
        confirmation.buttons["Abbrechen"].tap()
        waitUntilGone(confirmation)
        XCTAssertTrue(copy.isEnabled)
    }

    func testDeadlineCalendars() throws {
        try inspect(.deadlineCalendars)
        let calendar = app.buttons["Demo Uni"].firstMatch
        // The text-size audit can restore the list at a different scroll offset.
        dragUntilClearOfBars(calendar, towardsTopWhileAbsent: true, what: "Deadline calendar after resizing")
        XCTAssertTrue(calendar.isSelected)
        calendar.tap()
        eventually("The calendar is still selected") { !calendar.isSelected }
        calendar.tap()
        eventually("The deadline calendar was not restored") { calendar.isSelected }
    }

    func testDeadlineCalendarNameSearchCombinesWithActiveAndKeepsHiddenSelection() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.\(SettingsDestination.deadlineCalendars.rawValue)",
                                   "-TagwerkUITestTextSize", "accessibility3"])
        let summary = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", " aktiv")).firstMatch
        guard summary.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing calendar count") }
        let initialCount = summary.label
        scrollClearOfTabBar(app.buttons["Aktiv"].firstMatch).tap()

        let field = adaptiveListSearchField
        guard field.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing calendar search") }
        field.tap()
        field.typeText("freigabe\n")
        let empty = app.staticTexts["Keine Quellen gefunden."].firstMatch
        scrollTo(empty)
        XCTAssertEqual(summary.label, initialCount)

        scrollClearOfTabBar(app.buttons["Alle"].firstMatch).tap()
        let sharedCalendar = app.buttons["Demo Freigabe"].firstMatch
        scrollClearOfTabBar(sharedCalendar).tap()
        eventually("The filtered calendar was not selected") { sharedCalendar.isSelected }

        tapButton("Suche leeren")
        field.tap()
        field.typeText("uni\n")
        let university = app.buttons["Demo Uni"].firstMatch
        XCTAssertTrue(university.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(university.isSelected, "Selecting a visible calendar removed a hidden selection")
    }

    func testDeadlineCalendarBulkActivationRespectsActiveFilter() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.\(SettingsDestination.deadlineCalendars.rawValue)",
                                   "-TagwerkUITestTextSize", "accessibility1"])
        let field = adaptiveListSearchField
        guard field.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing calendar search") }
        field.tap()
        field.typeText("demo\n")

        let activate = app.buttons[AccessibilityID.SettingsSources.activateVisible].firstMatch
        let deactivate = app.buttons[AccessibilityID.SettingsSources.deactivateVisible].firstMatch
        eventually("The search should match three inactive demo calendars") {
            activate.exists && activate.label == "Aktivieren (3)" && activate.isEnabled
        }
        scrollClearOfTabBar(app.buttons["Aktiv"].firstMatch).tap()
        eventually("The active filter should hide every activation candidate") {
            activate.exists && activate.label == "Aktivieren (0)" && !activate.isEnabled
        }
        scrollClearOfTabBar(app.buttons["Alle"].firstMatch).tap()
        scrollClearOfTabBar(activate).tap()
        eventually("All four matching calendars should now be active") {
            deactivate.exists && deactivate.label == "Deaktivieren (4)"
        }
    }

    func testTravel() throws { try inspect(.travel) }
    func testMergeRules() throws {
        try inspect(.mergeRules)
        XCTAssertTrue(app.staticTexts["Keine Regeln"].exists)
    }

    func testMergeRulesSearchDeletesAndRestoresTheFilteredRule() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.mergeRules", "-TagwerkUITestMergeRules"])

        func rule(_ title: String, calendar: String, decision: String) -> XCUIElement {
            let label = "„\(title)“ aus „\(calendar)“"
            return app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@",
                                                                        label, decision)).firstMatch
        }

        let storedFirst = rule("ablage", calendar: "Demo Tagwerk", decision: "wird immer zusammengefasst")
        let sameTitle = rule("übergabe", calendar: "Demo Tagwerk", decision: "wird immer zusammengefasst")
        let selected = rule("übergabe", calendar: "Demo Uni", decision: "bleibt immer getrennt")
        let noMatches = app.staticTexts["Keine passenden Regeln"].firstMatch
        XCTAssertTrue(app.navigationBars["Zusammenfassen-Regeln"].fastWaitForExistence(timeout: Self.timeout))
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(search.placeholderValue, "Titel oder Kalender")
        XCTAssertTrue(storedFirst.fastWaitForExistence(timeout: Self.timeout))

        search.tap()
        search.typeText("UBERGABE")
        XCTAssertTrue(sameTitle.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(selected.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(storedFirst.fastWaitForNonExistence(timeout: Self.timeout))

        replaceText(of: search, with: "ohne Treffer")
        XCTAssertTrue(noMatches.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(app.staticTexts["Keine Regeln"].exists)

        replaceText(of: search, with: "Demo Uni")
        XCTAssertTrue(selected.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(sameTitle.fastWaitForNonExistence(timeout: Self.timeout))
        selected.swipeLeft()
        let delete = app.buttons["Löschen"].firstMatch
        if delete.fastWaitForExistence(timeout: 2) { delete.tap() }
        XCTAssertTrue(noMatches.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(selected.exists)

        tapButton("Rückgängig")
        XCTAssertTrue(selected.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(sameTitle.exists)
        XCTAssertFalse(noMatches.exists)

        let clear = search.buttons.matching(NSPredicate(format: "label IN %@", ["Text löschen", "Clear text"])).firstMatch
        XCTAssertTrue(clear.fastWaitForExistence(timeout: Self.timeout) && clear.isHittable)
        clear.tap()
        XCTAssertTrue(storedFirst.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(sameTitle.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(selected.exists)
    }
    func testCalendarDiagnostics() throws {
        try inspect(.calendarDiagnostics)
        let summary = app.otherElements.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@",
                                                            "Demo Uni", "Deadline-Kalender")).firstMatch
        XCTAssertTrue(summary.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(summary.label.contains("wird gelesen"))

        let identifiers = app.buttons["calendarDiagnostics.identifiers"].firstMatch
        scrollClearOfTabBar(identifiers).tap()
        let details = app.navigationBars["Termin-IDs"]
        guard details.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing event identifiers") }
        let local = app.descendants(matching: .any)["calendarDiagnostics.id"].firstMatch
        let external = app.descendants(matching: .any)["calendarDiagnostics.externalID"].firstMatch
        for code in [local, external] {
            guard code.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing identifier text") }
            let content = code.value as? String ?? code.label
            XCTAssertFalse(content.isEmpty)
            XCTAssertFalse(content.contains("…"))
            XCTAssertGreaterThan(code.frame.height, 0)
        }
        XCTAssertLessThanOrEqual(local.frame.maxY, external.frame.minY)
        try AuditAllowlist.audit(app, screen: "Einstellungen › Termin-IDs", for: [.textClipped])
    }
    func testDayPlanner() throws { try inspect(.dayPlanner) }
}

final class SourceSettingsLayoutUITests: SettingsLayoutTestCase {
    func testEventKitRelaunchAndReturnFromSettings() {
        print("Simulator runtime: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        launchApp()
        app.terminate()
        launchApp(extraArguments: ["-TagwerkUITestReuseEventKit"])
        waitFor("Sprechstunde")
        // The fresh settings have no plan calendar. Open the system default without saving.
        app.buttons[AccessibilityID.EventProbe.plusMenu].firstMatch.tap()
        let newEvent = app.buttons["Neuer Termin"].firstMatch
        XCTAssertTrue(newEvent.fastWaitForExistence(timeout: Self.timeout))
        newEvent.tap()
        waitForSystemEventEditor().tap()
        tab("Aufgaben")
        let task = app.descendants(matching: .any)[AccessibilityID.Tasks.row("Literatur sichten")].firstMatch
        XCTAssertTrue(task.fastWaitForExistence(timeout: Self.timeout))

        tab("Einstellungen")
        let disclosure = app.buttons["Quellen und Zugriff"].firstMatch
        scrollClearOfTabBar(disclosure).tap()
        let calendar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Kalender")).firstMatch
        scrollClearOfTabBar(calendar).tap()
        let source = app.buttons["Demo Uni"].firstMatch
        XCTAssertTrue(source.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(source.isSelected)
        source.tap()
        eventually("The calendar was not deselected") { !source.isSelected }
        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        app.activate()
        XCTAssertTrue(source.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertFalse(source.isSelected)
        app.navigationBars["Kalender"].buttons.firstMatch.tap()
        let lists = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Erinnerungslisten")).firstMatch
        scrollClearOfTabBar(lists).tap()
        let reminder = app.buttons["Demo Aufgaben"].firstMatch
        XCTAssertTrue(reminder.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(reminder.isSelected)
        app.navigationBars["Erinnerungslisten"].buttons.firstMatch.tap()
        for identifier in [AccessibilityID.SettingsAccess.reminders, AccessibilityID.SettingsAccess.calendars] {
            let status = app.staticTexts[identifier].firstMatch
            scrollTo(status, maxSwipes: 15)
            XCTAssertEqual(status.label, "erlaubt")
        }
    }

    func testAccessRowsAtLargeText() throws {
        launchApp(extraArguments: ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"])
        tab("Einstellungen")
        let disclosure = app.buttons["Quellen und Zugriff"].firstMatch
        scrollClearOfTabBar(disclosure).tap()
        eventually("The access section did not open") { disclosure.value as? String == "Aufgeklappt" }
        let health = app.descendants(matching: .any).matching(identifier: AccessibilityID.SettingsAccess.health).firstMatch
        _ = scrollClearOfTabBar(health, maxSwipes: 18)
        try AuditAllowlist.audit(app, screen: "AX3/dark Einstellungen › Zugriff", for: [.textClipped])
    }

    func testCalendars() throws { try inspect(.calendars) }

    func testCalendarNameSearchKeepsDefaultSelectionAndCount() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.\(SettingsDestination.calendars.rawValue)"])
        let summary = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", " aktiv")).firstMatch
        guard summary.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing calendar count") }
        let initialCount = summary.label
        let university = app.buttons["Demo Uni"].firstMatch
        // The EventKit source order varies; the default row may not be built until it is scrolled into view.
        dragUntilClearOfBars(university, towardsTopWhileAbsent: false, what: "Default calendar")
        XCTAssertTrue(university.isSelected)
        // Return to the top so the search and count are visible before applying the filter.
        dragUntilClearOfBars(summary, towardsTopWhileAbsent: true, what: "Calendar count")

        let field = adaptiveListSearchField
        guard field.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing calendar search") }
        field.tap()
        field.typeText("freigabe\n")
        let sharedCalendar = app.buttons["Demo Freigabe"].firstMatch
        eventually("The filter should preserve the shared calendar and hide the university calendar") {
            sharedCalendar.exists && sharedCalendar.isSelected && !university.exists
        }
        XCTAssertEqual(summary.label, initialCount)
    }

    func testCalendarBulkDeactivationRequiresConfirmationAndKeepsHiddenSelection() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.\(SettingsDestination.calendars.rawValue)",
                                   "-TagwerkUITestTextSize", "accessibility1"])
        let field = adaptiveListSearchField
        guard field.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing calendar search") }
        field.tap()
        field.typeText("freigabe\n")

        let deactivate = app.buttons[AccessibilityID.SettingsSources.deactivateVisible].firstMatch
        eventually("Only the shared calendar should be offered for deactivation") {
            deactivate.exists && deactivate.label == "Deaktivieren (1)"
        }
        scrollClearOfTabBar(deactivate).tap()
        let confirmation = app.alerts["Sichtbare Quellen deaktivieren?"].firstMatch
        guard confirmation.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing confirmation") }
        XCTAssertTrue(confirmation.staticTexts["1 sichtbare Quelle wird in Tagwerk deaktiviert."].exists)
        confirmation.buttons["Abbrechen"].tap()
        waitUntilGone(confirmation)
        XCTAssertEqual(deactivate.label, "Deaktivieren (1)")

        scrollClearOfTabBar(deactivate).tap()
        guard confirmation.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing confirmation") }
        confirmation.buttons["Deaktivieren"].tap()
        let activate = app.buttons[AccessibilityID.SettingsSources.activateVisible].firstMatch
        eventually("The shared calendar should become inactive after confirmation") {
            activate.exists && activate.label == "Aktivieren (1)"
        }

        tapButton("Suche leeren")
        field.tap()
        field.typeText("uni\n")
        let university = app.buttons["Demo Uni"].firstMatch
        eventually("The calendar hidden at confirmation should stay active") {
            university.exists && university.isSelected
        }
    }

    func testReminderLists() throws {
        try inspect(.reminderLists)
        let list = app.buttons["Demo Aufgaben"].firstMatch
        let previous = list.isSelected
        XCTAssertGreaterThanOrEqual(list.frame.height, Self.minimumTapTarget)
        list.tap()
        eventually("The reminder source did not toggle") { list.isSelected != previous }
        list.tap()
        eventually("The reminder source did not return to its original state") { list.isSelected == previous }
        XCTAssertFalse(app.buttons["Demo Einkauf"].exists, "The shopping source cannot be toggled as a task list")
    }

    func testReminderListNameSearchKeepsShoppingListLocked() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.\(SettingsDestination.reminderLists.rawValue)"])
        let field = adaptiveListSearchField
        guard field.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing reminder list search") }
        field.tap()
        field.typeText("einkauf\n")
        let shopping = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "Demo Einkauf", "Einkaufsliste")).firstMatch
        eventually("Only the locked shopping list should match") {
            shopping.exists && !self.app.buttons["Demo Aufgaben"].exists
        }
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Demo Einkauf")).firstMatch.exists)
    }

    func testReminderListBulkSelectionExcludesShoppingList() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.\(SettingsDestination.reminderLists.rawValue)",
                                   "-TagwerkUITestTextSize", "accessibility1"])
        let field = adaptiveListSearchField
        guard field.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing reminder list search") }
        field.tap()
        field.typeText("einkauf\n")

        let activate = app.buttons[AccessibilityID.SettingsSources.activateVisible].firstMatch
        let deactivate = app.buttons[AccessibilityID.SettingsSources.deactivateVisible].firstMatch
        let shopping = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "Demo Einkauf", "Einkaufsliste")).firstMatch
        eventually("A locked-only result should offer no bulk actions") {
            shopping.exists && !activate.exists && !deactivate.exists
        }
        tapButton("Suche leeren")
        field.tap()
        field.typeText("demo\n")
        eventually("Only the task list should be offered for deactivation") {
            deactivate.exists && deactivate.label == "Deaktivieren (1)"
        }
        scrollClearOfTabBar(deactivate).tap()
        let confirmation = app.alerts["Sichtbare Quellen deaktivieren?"].firstMatch
        guard confirmation.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing confirmation") }
        confirmation.buttons["Deaktivieren"].tap()
        eventually("Only the task list should be offered for activation") {
            activate.exists && activate.label == "Aktivieren (1)" && activate.isEnabled
        }
        scrollClearOfTabBar(activate).tap()
        eventually("The task list should become active again") {
            deactivate.exists && deactivate.label == "Deaktivieren (1)"
        }
        XCTAssertTrue(shopping.exists)
        XCTAssertFalse(app.buttons["Demo Einkauf"].exists)
    }

    func testGithubProjects() throws {
        try inspect(.githubProjects)
        XCTAssertTrue(app.buttons["Mit GitHub anmelden"].firstMatch.isHittable)
    }
    func testShopping() throws { try inspect(.shopping) }
    func testLanguages() throws {
        try inspect(.languages)
        let appLanguage = app.buttons["App-Sprache"].firstMatch
        XCTAssertEqual(appLanguage.value as? String, "Deutsch")
        let answer = app.buttons["Sprachchat-Antwort"].firstMatch
        scrollClearOfTabBar(answer).tap()
        let english = app.buttons["English"].firstMatch
        guard english.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing English language choice") }
        english.tap()
        eventually("The chosen language did not appear in the row") { answer.value as? String == "English" }
        try Self.exportLayout(app, screen: "Einstellungen › Sprachauswahl")
    }
    func testBackup() throws { try inspect(.backup) }

    func testBackupActionsAndRetentionAtLargestSize() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.backup", "-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"])
        guard app.navigationBars["Datensicherung"].fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("Missing backup settings")
        }
        let restore = app.buttons["Wiederherstellen"].firstMatch
        dragUntilClearOfBars(restore, towardsTopWhileAbsent: false, what: "Restore")
        XCTAssertGreaterThanOrEqual(restore.frame.height, Self.minimumTapTarget)
        waitUntilScreenIsStable()
        try AuditAllowlist.audit(app, screen: "AX5/dark Datensicherung › Aktionen", for: [.textClipped])

        let copies = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sicherheitskopien'")).firstMatch
        dragUntilClearOfBars(copies, towardsTopWhileAbsent: false, what: "Safety copies")
        copies.tap()
        guard app.navigationBars["Sicherheitskopien"].fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("Missing safety copies")
        }
        let contents = app.descendants(matching: .any)["backup.copies.contents"].firstMatch
        let retention = app.descendants(matching: .any)["backup.copies.retention"].firstMatch
        dragUpUntilHittable(contents)
        XCTAssertTrue(contents.exists && contents.label.contains("Bible Study"))
        try AuditAllowlist.audit(app, screen: "AX5/dark Sicherheitskopien › Inhalt", for: [.textClipped])
        dragUntilClearOfBars(retention, towardsTopWhileAbsent: false, what: "Retention policy")
        XCTAssertLessThanOrEqual(contents.frame.maxY, retention.frame.minY)
        XCTAssertGreaterThan(retention.frame.height, 44)
        waitUntilScreenIsStable()
        try Self.exportLayout(app, screen: "AX5/dark Sicherheitskopien › Aufbewahrung")
    }
}

final class ModuleSettingsLayoutUITests: SettingsLayoutTestCase {
    func testCapture() throws { try inspect(.capture) }
    func testRoutines() throws { try inspect(.routines) }
    func testBibleStudy() throws { try inspect(.bibleStudy) }
    func testHabits() throws {
        try inspect(.habits)
        let choices = app.buttons["Gewohnheiten auswählen"].firstMatch
        XCTAssertTrue(choices.isHittable)
        choices.tap()
        XCTAssertTrue(app.navigationBars["Gewohnheiten auswählen"].fastWaitForExistence(timeout: Self.timeout))
    }
    func testNotes() throws { try inspect(.notes) }
    func testFriends() throws { try inspect(.friends) }
    func testFinance() throws { try inspect(.finance) }
}

final class PreferenceSettingsLayoutUITests: SettingsLayoutTestCase {
    func testAi() throws { try inspect(.ai) }
    func testAiVoice() throws { try inspect(.aiVoice) }

    func testVoicePermissionUsesTheAppLanguage() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.\(SettingsDestination.aiVoice.rawValue)",
                                   "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"])
        XCTAssertTrue(app.navigationBars["Voice input and read-aloud"].fastWaitForExistence(timeout: Self.timeout))
        // The simulator may already have granted or denied access. Opening settings must never request it.
        let states = ["Allowed", "Not allowed · Open Settings", "You’ll be asked the first time you speak"]
        let predicate = NSCompoundPredicate(orPredicateWithSubpredicates: states.map {
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", $0, $0)
        })
        let status = app.descendants(matching: .any).matching(predicate).firstMatch
        XCTAssertTrue(status.fastWaitForExistence(timeout: Self.timeout), "The microphone status is missing or untranslated")
        waitUntilGone(app.staticTexts["…"].firstMatch)
        try AuditAllowlist.audit(app, screen: "Settings › Voice input and read-aloud", for: [.textClipped])
    }

    func testAiPrivacy() throws {
        try inspect(.aiPrivacy)
        let example = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "„Mit KI planen“")).firstMatch
        scrollTo(example)
        XCTAssertTrue(example.exists, "The notice must refer to the planning action that contacts the assistant")
    }
    func testSiri() throws { try inspect(.siri) }
    func testFocus() throws { try inspect(.focus) }

    func testFocusAppLockDefaultsOnButWaitsForScreenTimeAndAChoice() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "settings.focus"])
        let toggle = app.switches["focus.shield.toggle"].firstMatch
        scrollTo(toggle)
        if toggle.frame.maxY >= app.tabBars.firstMatch.frame.minY { dragPage(towardsTop: false) }
        XCTAssertEqual(toggle.value as? String, "1")
        let authorize = app.buttons["focus.shield.authorize"].firstMatch
        scrollTo(authorize)
        XCTAssertFalse(app.buttons["focus.shield.exceptions"].exists)
        XCTAssertFalse(app.buttons["focus.shield.noExceptions"].exists)
        XCTAssertFalse(app.staticTexts["focus.shield.problem"].exists)
        try Self.exportLayout(app, screen: "Einstellungen › App-Sperre im Fokus")
        authorize.tap()
        let message = app.staticTexts["focus.shield.problem"].firstMatch
        scrollTo(message)
        XCTAssertTrue(message.label.contains("nicht verfügbar"))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.buttons["focus.shield.exceptions"].exists)
        XCTAssertFalse(app.buttons["focus.shield.noExceptions"].exists)
    }
    func testReminderDefaults() throws { try inspect(.reminderDefaults) }
    func testQuietHours() throws { try inspect(.quietHours) }
}
