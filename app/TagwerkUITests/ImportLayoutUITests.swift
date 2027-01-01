import XCTest

/// Inspect the real import forms with in-process fixtures. No item is saved to a shared container.
final class ImportLayoutUITests: UITestCase {
    override var launchesInSetUp: Bool { false }

    private func inspect(_ target: String, title: String) throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "share.\(target)"])
        let bar = app.navigationBars[title].firstMatch
        guard bar.fastWaitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing import preview for \(target)")
            return
        }
        let cancel = bar.buttons["Abbrechen"].firstMatch
        eventually("Cannot close import for \(target)") { cancel.exists && cancel.isHittable }
        if target == "note" || target == "task" {
            let actionName = target == "note" ? "Sichern" : "Hinzufügen"
            let confirm = bar.buttons[actionName].firstMatch
            guard confirm.fastWaitForExistence(timeout: Self.timeout) else {
                return XCTFail("Missing \(actionName) in \(title)")
            }
            XCTAssertEqual(cancel.label, "Abbrechen")
            XCTAssertEqual(confirm.label, actionName)
            XCTAssertFalse(cancel.frame.intersects(confirm.frame))
        }
        if target == "task" || target == "mailTask" {
            let field = app.descendants(matching: .any).matching(identifier: AccessibilityID.Tasks.sharedTitle).firstMatch
            guard field.fastWaitForExistence(timeout: Self.timeout) else {
                return XCTFail("Missing multiline title in shared task")
            }
            waitUntilScreenIsStable()
            XCTAssertTrue(field.isHittable)
            XCTAssertEqual(field.value as? String, "Planning the spring picnic with the whole team")
            XCTAssertGreaterThan(field.frame.height, 35)
        }
        if target == "recipe" {
            let excerpt = app.staticTexts[AccessibilityID.Shopping.recipeExcerpt]
            let list = app.buttons[AccessibilityID.Shopping.recipeToList]
            XCTAssertTrue(excerpt.fastWaitForExistence(timeout: Self.timeout))
            XCTAssertTrue(excerpt.label.contains("2 apples") && excerpt.label.contains("2 bananas"))
            XCTAssertTrue(list.isHittable && app.buttons[AccessibilityID.Shopping.recipeSaveOnly].isHittable)
            XCTAssertLessThanOrEqual(excerpt.frame.maxY, list.frame.minY)
        }
        try AuditAllowlist.audit(app, screen: "Teilen › \(title)", for: [.textClipped])
        if target == "task" {
            let list = app.buttons["Liste"].firstMatch
            guard list.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing reminder list menu") }
            XCTAssertEqual(list.value as? String, "Standard")
            list.tap()
            onScreen(label: "Demo Aufgaben").tap()
            eventually("The selected reminder list is missing from the form") { list.value as? String == "Demo Aufgaben" }
            let title = app.descendants(matching: .any)[AccessibilityID.Tasks.sharedTitle].firstMatch
            XCTAssertEqual(title.value as? String, "Planning the spring picnic with the whole team")
        }
        if target == "note" {
            let folder = onScreen(label: "Ordner")
            folder.tap()
            onScreen(label: "Brain Dump").tap()
            eventually("The folder choice did not update") {
                folder.exists && folder.isHittable && folder.value as? String == "Brain Dump"
            }
            bar.swipeDown()
            cancel.tap()
            tapButton("Weiter bearbeiten")
            XCTAssertEqual(folder.value as? String, "Brain Dump")
        }
        cancel.tap()
        if target == "note" { tapButton("Änderungen verwerfen") }
        waitUntilGone(bar)
    }

    private func reviewImport(_ page: String, row: String, title: String, largeText: Bool = false) throws {
        var arguments = ["-TagwerkUITestScreen", "layout.\(page)"]
        if largeText { arguments += ["-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"] }
        launchApp(extraArguments: arguments)
        waitFor("2 · Vorschau")
        let detail = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", row)).firstMatch
        scrollTo(detail)
        try Self.exportLayout(app, screen: "Notion › Vorschau \(page)")
        detail.tap()
        XCTAssertTrue(app.navigationBars[title].fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "Notion › \(title)", for: [.textClipped])
    }

    func testJournalConflicts() throws {
        try reviewImport("journalReview", row: "Text an bestehende Einträge anhängen", title: "1 Tag mit Eintrag")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@", "Finish the reading notes")).firstMatch.exists)
    }

    func testJournalWithoutDate() throws {
        try reviewImport("journalReview", row: "Ohne erkennbares Datum", title: "Ohne erkennbares Datum")
    }

    func testBibleStudyWithoutBook() throws {
        try reviewImport("bookReview", row: "Kein Bibelbuch", title: "Kein Bibelbuch", largeText: true)
    }

    private func checkFileWarnings() {
        let warning = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Übersprungene Markdown- und CSV-Dateien")).firstMatch
        scrollTo(warning)
        XCTAssertTrue(warning.label.contains("Zu groß (über 2 MB): 1"))
        XCTAssertTrue(warning.label.contains("Nicht lesbar: 2"))
        XCTAssertTrue(warning.label.contains("Ungültige UTF-8-Kodierung: 3"))
    }

    func testBibleStudyFileWarnings() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.bookReview"])
        waitFor("2 · Vorschau")
        checkFileWarnings()
        try AuditAllowlist.audit(app, screen: "Notion › Dateifehler", for: [.textClipped])
    }

    func testImportSummary() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.importSummary"])
        waitFor("3 · Ergebnis")
        XCTAssertTrue(app.buttons["Zum Tagebuch"].firstMatch.exists)
        checkFileWarnings()
        try AuditAllowlist.audit(app, screen: "Notion › Ergebnis", for: [.textClipped])
    }

    func testTextInShareExtension() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.shareText"])
        let bar = app.navigationBars["In Tagwerk sichern"].firstMatch
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(bar.buttons["Abbrechen"].firstMatch.isHittable)
        let title = app.descendants(matching: .any)["share.title"].firstMatch
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(title.isHittable)
        XCTAssertEqual(title.value as? String, "Meeting agenda and next steps for the spring picnic with the whole team")
        XCTAssertGreaterThanOrEqual(title.frame.height, 43.5)
        try AuditAllowlist.audit(app, screen: "Teilen › Auswahl", for: [.textClipped])
        for name in ["task", "note", "shopping", "recipe", "mailTask"] {
            let item = app.buttons["share.target." + name].firstMatch
            scrollTo(item)
            XCTAssertGreaterThanOrEqual(item.frame.height, 43.5)
            item.tap()
            eventually("The selected share target did not change") { item.isSelected }
        }
        tapButton("share.save")
        try checkShareConfirmation(screen: "Teilen › Bestätigung")
        waitUntilGone(bar)
    }

    private func checkShareConfirmation(screen: String) throws {
        let done = app.buttons["Fertig"].firstMatch
        XCTAssertTrue(done.fastWaitForExistence(timeout: Self.timeout))
        let instruction = app.staticTexts["Beim nächsten Öffnen in Tagwerk prüfen und speichern."].firstMatch
        let heading = app.staticTexts["In Tagwerk vorgemerkt"].firstMatch
        XCTAssertTrue(heading.exists && instruction.exists)
        XCTAssertLessThanOrEqual(heading.frame.maxY, instruction.frame.minY)
        scrollTo(done)
        XCTAssertLessThanOrEqual(instruction.frame.maxY, done.frame.minY)
        XCTAssertGreaterThanOrEqual(done.frame.height, 43.5)
        try AuditAllowlist.audit(app, screen: screen, for: [.textClipped])
        done.tap()
    }

    func testShareExtensionFilesAtLargeText() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.shareFiles", "-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"])
        let withoutFiles = app.buttons["share.save"].firstMatch
        XCTAssertTrue(app.navigationBars["In Tagwerk sichern"].fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "AX3/dark Teilen › Dateien", for: [.textClipped])
        scrollTo(withoutFiles, maxSwipes: 16)
        waitUntilScreenIsStable()
        XCTAssertEqual(withoutFiles.label, "Ohne Dateien sichern")
        XCTAssertLessThanOrEqual(withoutFiles.frame.maxY, app.frame.maxY - 8,
                                 "The action for saving without attachments is cut off at the bottom")
        let keep = app.buttons["Als Notiz mit Dateien"].firstMatch
        XCTAssertTrue(keep.isHittable)
        XCTAssertLessThanOrEqual(keep.frame.maxY, withoutFiles.frame.minY)
        try Self.exportLayout(app, screen: "AX3/dark Teilen › Dateiwarnung")
        keep.tap()
        eventually("The note still warns that the files will be dropped") {
            withoutFiles.exists && withoutFiles.label == "Sichern" && withoutFiles.isHittable && !keep.exists
        }
        XCTAssertTrue(app.buttons["share.target.note"].firstMatch.isSelected)
        try Self.exportLayout(app, screen: "AX3/dark Teilen › Mit Dateien")
        withoutFiles.tap()
        try checkShareConfirmation(screen: "AX3/dark Teilen › Bestätigung")
        waitUntilGone(app.navigationBars["In Tagwerk sichern"].firstMatch)
    }

    func testShareExtensionError() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.shareFailure", "-TagwerkUITestTextSize", "accessibility5", "-TagwerkUITestDark"])
        let cancel = app.buttons["Abbrechen"].firstMatch
        XCTAssertTrue(cancel.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(cancel.isHittable)
        XCTAssertFalse(app.buttons["share.save"].exists)
        XCTAssertTrue(app.staticTexts["Es gab nichts zum Sichern."].firstMatch.exists)
        try AuditAllowlist.audit(app, screen: "AX5/dark Teilen › Fehler", for: [.textClipped])
        cancel.tap()
        waitUntilGone(app.navigationBars["In Tagwerk sichern"].firstMatch)
    }

    func testPendingAttachmentsPreserveTheRetryActionAtLargeText() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "layout.pendingAttachments",
                                   "-TagwerkUITestTextSize", "accessibility3", "-TagwerkUITestDark"])
        let bar = app.navigationBars["Anhänge"]
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout))
        let retry = bar.buttons["Erneut versuchen"]
        let later = bar.buttons["Später"]
        XCTAssertTrue(retry.isHittable && later.isHittable)
        XCTAssertFalse(app.buttons["Ordner"].exists)
        XCTAssertLessThanOrEqual(later.frame.maxX, retry.frame.minX)
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "December.pdf")).firstMatch
        XCTAssertTrue(file.fastWaitForExistence(timeout: Self.timeout))
        try AuditAllowlist.audit(app, screen: "AX3/dark Teilen › Fehlende Anhänge", for: [.textClipped])
        retry.tap()
        let unavailable = app.staticTexts["Die Notiz ist gesperrt oder nicht verfügbar. Prüfe sie vor dem nächsten Versuch."]
        XCTAssertTrue(unavailable.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertTrue(retry.isHittable && later.isHittable)
        try Self.exportLayout(app, screen: "AX3/dark Teilen › Notiz nicht verfügbar")
        later.tap()
        waitUntilGone(bar)
    }

    func testSharedNoteKeepsEditsUntilDiscardIsConfirmed() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "share.note"])
        let bar = app.navigationBars["Neue Notiz"].firstMatch
        XCTAssertTrue(bar.fastWaitForExistence(timeout: Self.timeout))
        let editor = app.textViews["Notiz"].firstMatch
        typeIn("Notiz", text: "8472")
        tapButton("Tastatur ausblenden")
        waitUntilGone(app.keyboards.firstMatch)
        let edited = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(edited.contains("8472"))
        bar.swipeDown()
        tapButton("Verwerfen")
        waitFor("Aus dem Eingang entfernen")
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(editor.value as? String, edited)

        let folder = onScreen(label: "Ordner")
        folder.tap()
        onScreen(label: "Brain Dump").tap()
        eventually("Missing chosen destination") { folder.exists && folder.isHittable && folder.value as? String == "Brain Dump" }
        bar.buttons["Abbrechen"].firstMatch.tap()
        waitFor("Änderungen verwerfen")
        tapButton("Weiter bearbeiten")
        XCTAssertEqual(editor.value as? String, edited)
        XCTAssertEqual(folder.value as? String, "Brain Dump")
        tapButton("Verwerfen")
        tapButton("Aus dem Eingang entfernen")
        waitUntilGone(bar)
    }

    func testSharedNoteCancelsWithoutPromptAfterRestoringFolder() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "share.note"])
        let bar = app.navigationBars["Neue Notiz"].firstMatch
        let folder = onScreen(label: "Ordner")
        for name in ["Brain Dump", "Notizen"] {
            folder.tap()
            onScreen(label: name).tap()
            eventually("Missing chosen destination") { folder.exists && folder.isHittable && folder.value as? String == name }
        }
        bar.buttons["Abbrechen"].firstMatch.tap()
        waitUntilGone(bar)
    }

    func testSharedNoteSavesInSearchedSubfolderAtLargeText() throws {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "share.note", "-TagwerkUITestTextSize", "accessibility3"])
        let bar = app.navigationBars["Neue Notiz"].firstMatch
        let folder = app.buttons["Ordner"].firstMatch
        XCTAssertTrue(folder.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(folder.value as? String, "Notizen")
        XCTAssertGreaterThanOrEqual(folder.frame.height, Self.minimumTapTarget)
        folder.tap()
        let search = adaptiveListSearchField
        XCTAssertTrue(search.fastWaitForExistence(timeout: Self.timeout))
        search.tap()
        search.typeText("Studium/Hausarbeit\n")
        onScreen(label: "(?s)Hausarbeit.*", matching: true).tap()
        eventually("Missing selected subfolder path") {
            folder.exists && folder.value as? String == "Studium › Hausarbeit"
        }
        try AuditAllowlist.audit(app, screen: "AX3 Teilen › Notiz im Unterordner", for: [.textClipped])
        bar.buttons["Sichern"].firstMatch.tap()
        waitUntilGone(bar)
        openNotes()
        let subfolder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Hausarbeit")).firstMatch
        scrollTo(subfolder)
        subfolder.tap()
        let note = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Planning the spring picnic")).firstMatch
        XCTAssertTrue(note.fastWaitForExistence(timeout: Self.timeout))
    }

    func testSharedTask() throws { try inspect("task", title: "Neue Aufgabe") }

    func testEditedSharedTaskDistinguishesClosingFromRemovingTheSharedItem() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "share.task"])
        let bar = app.navigationBars["Neue Aufgabe"].firstMatch
        let title = app.descendants(matching: .any)[AccessibilityID.Tasks.sharedTitle].firstMatch
        XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout))
        title.tap()
        title.typeText("123")
        tapButton("Tastatur ausblenden")
        waitUntilGone(app.keyboards.firstMatch)
        let edited = title.value as? String
        XCTAssertTrue(edited?.contains("123") == true)

        tapButton("Verwerfen")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.staticTexts["Der geteilte Inhalt wird ebenfalls aus dem Eingang entfernt."].fastWaitForExistence(timeout: Self.timeout))
        alert.buttons["Weiterbearbeiten"].tap()
        waitUntilGone(alert)
        XCTAssertEqual(title.value as? String, edited)

        bar.buttons["Abbrechen"].tap()
        XCTAssertTrue(alert.staticTexts["Der geteilte Inhalt bleibt im Eingang."].fastWaitForExistence(timeout: Self.timeout))
        alert.buttons["Verwerfen"].tap()
        waitUntilGone(bar)
    }

    func testSharedMailLocalPreviewInEnglish() {
        launchApp(extraArguments: ["-TagwerkUITestScreen", "share.mailTask", "-TagwerkLocalPreview",
                                   "-AppleLanguages", "(en)", "-AppleLocale", "en_US"])
        let disclosure = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Planning the spring picnic")).firstMatch
        XCTAssertTrue(disclosure.fastWaitForExistence(timeout: Self.timeout))
        disclosure.tap()
        let local = app.buttons["local.summarize_shared_mail"]
        XCTAssertTrue(local.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertEqual(local.label, "Summarize locally")
        local.tap()
        waitFor("Friday picnic")
        tapButton("Use as task notes")
        waitUntilGone(app.navigationBars["Local preview"])
        let notes = app.descendants(matching: .any).matching(NSPredicate(format: "value == %@", "Friday picnic")).firstMatch
        XCTAssertTrue(notes.fastWaitForExistence(timeout: Self.timeout))
    }

    func testSharedMail() throws { try inspect("mailTask", title: "Mail zu Aufgabe") }
    func testSharedNote() throws {
        try inspect("note", title: "Neue Notiz")
        openNotes()
        XCTAssertTrue(app.buttons["Brain Dump, 0"].fastWaitForExistence(timeout: Self.timeout),
                      "Cancelling the import created a note")
    }
    func testSharedShoppingListAddsAllLinesWithOneTap() {
        let lines = (1...26).map { "Ware \($0)" } + ["1,5 kg Mehl", "2 Dosen Tomaten"]
        // The simulator launch service splits arguments at line breaks.
        let encoded = Data(lines.joined(separator: "\n").utf8).base64EncodedString()
        launchApp(extraArguments: ["-TagwerkUITestScreen", "share.shopping", "-TagwerkUITestShoppingText", encoded])
        let bar = app.navigationBars["Einkauf"].firstMatch
        let add = bar.buttons["28 hinzufügen"].firstMatch
        XCTAssertTrue(add.fastWaitForExistence(timeout: Self.timeout))
        add.tap()
        waitUntilGone(bar)
        openShoppingList()
        verifyShoppingPreview(count: 28, containing: ["1,5 kg Mehl", "2 Dosen Tomaten"])
    }

    func testSharedShoppingList() throws { try inspect("shopping", title: "Einkauf") }
    func testSharedRecipe() throws { try inspect("recipe", title: "Rezept hinzufügen") }
}

final class SetupLayoutUITests: UITestCase {
    func testRestartSetupAndSkipAvailableSteps() throws {
        tab("Einstellungen")
        let restart = app.buttons["Einrichtung erneut starten"].firstMatch
        scrollTo(restart, maxSwipes: 16)
        restart.tap()
        let setup = app.navigationBars["Willkommen"].firstMatch
        XCTAssertTrue(setup.fastWaitForExistence(timeout: Self.timeout))
        for number in 1...6 {
            let title = app.staticTexts["setup.title.\(number)"].firstMatch
            // A previously connected account or an existing notification grant can skip the last steps.
            if number >= 5 && !title.fastWaitForExistence(timeout: 2) { continue }
            XCTAssertTrue(title.fastWaitForExistence(timeout: Self.timeout), "Missing setup step \(number)")
            try AuditAllowlist.audit(app, screen: "Einrichtung \(number)", for: [.textClipped])
            if number <= 2 {
                XCTAssertTrue(app.staticTexts["Erlaubt"].firstMatch.fastWaitForExistence(timeout: Self.timeout))
                XCTAssertFalse(app.buttons["Erlauben"].exists)
            }
            if number == 5 {
                scrollTo(app.buttons["Mit ChatGPT anmelden"].firstMatch)
                assertChatGPTPlanNotice()
            }
            let skip = app.buttons[number <= 2 ? "Weiter" : "Überspringen"].firstMatch
            scrollTo(skip)
            if number == 1 {
                let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Alle Schritte")).firstMatch
                scrollTo(all)
                all.tap()
                let lastStep = app.descendants(matching: .any)["setup.overview.6"].firstMatch
                scrollTo(lastStep)
                XCTAssertTrue(lastStep.label.contains("Benachrichtigungen"))
                try Self.exportLayout(app, screen: "Einrichtung › Alle Schritte")
                all.tap()
                waitUntilScreenIsStable()
            }
            skip.tap()
            waitUntilGone(title)
        }
        waitUntilGone(setup)
    }
}
