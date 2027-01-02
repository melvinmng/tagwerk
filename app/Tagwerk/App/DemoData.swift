#if DEBUG && targetEnvironment(simulator)
import EventKit
import Foundation
import RemindersKit
import SwiftData
import TagwerkCore
import TagwerkFinance
import UIKit

/// Simulator-only sample data for manual checks, enabled with the launch argument `-TagwerkDemoData`.
/// It wipes and recreates dedicated calendars and a reminder list (all prefixed "Demo"), so it never
/// touches other data and never runs on a device.
@MainActor
enum DemoData {
    static let launchArgument = "-TagwerkDemoData"
    /// Consecutive groups of simultaneous appointments, first an hour and then a quarter hour.
    static let overlapArgument = "-TagwerkDemoOverlap"
    private static var meetingFixtureTitle: String {
        UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestMeetingPreparation")
            ? "Team-Jour-fixe jo@example.invalid" : "Team-Jour-fixe"
    }

    private static let prefix = "Demo "
    private static let planCalendarTitle = "Demo Tagwerk"

    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) || UITestMode.isActive }

    private static var isBusyAgenda: Bool {
        UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestBusyAgenda")
    }

    private static var seedPretestWithReminder: Bool { UITestMode.probeScenario != nil || isBusyAgenda }

    private static var weeklySeries: Bool {
        UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestWeeklySeries")
    }

    enum SeedResult: Equatable {
        case notRequested
        case reusedEventKit
        case seeded(settled: Bool)

        var created: Bool { self != .notRequested }
    }

    /// Creates the sample data. Returns how the data was prepared; the caller reports the app as ready (`isDemoDataReady`)
    /// only after the rest of the start, so the UI tests never see a screen that is still changing.
    static func seedIfRequested(_ environment: AppEnvironment) async -> SeedResult {
        guard isRequested else { return .notRequested }
        // A second process can read the prior run's synthetic EventKit data through the
        // normal startup path, without requesting permissions, seeding or resetting the store.
        if UITestMode.isActive, ProcessInfo.processInfo.arguments.contains("-TagwerkUITestReuseEventKit") {
            environment.settings.setupCompleted = true
            return .reusedEventKit
        }
        let store = EKEventStore()
        let handledBeforeSeed = environment.storeChangesHandled
        do {
            UITestMode.trace("requesting calendar and reminder access")
            guard try await store.requestFullAccessToEvents(), try await store.requestFullAccessToReminders() else {
                print("DemoData: calendar or reminder access denied; grant it with simctl privacy")
                return .notRequested
            }
            UITestMode.trace("access granted, seeding")
            try wipe(store)
            let ids = try seed(store, leadTimeMinutes: environment.settings.leadTimeMinutes)
            environment.gateway.discardCachedData()
            let settings = environment.settings
            settings.setupCompleted = true
            // The planner fixture must be independent of holidays on the simulator.
            settings.selectedCalendarIDs = UITestMode.isPlannerDayRequested
                ? store.calendars(for: .event).filter { $0.title.hasPrefix(prefix) }.map(\.calendarIdentifier)
                : nil
            settings.selectedReminderListIDs = [ids.reminderList]
            // The UI tests need a shopping list; it is not part of the normal demo data.
            if let shoppingList = ids.shoppingList { settings.shoppingListID = shoppingList }
            settings.planCalendarID = ids.planCalendar
            if DemoTravelEstimator.isRequested {
                settings.homeAddress = "Musterstraße 1, Berlin"
                settings.homeLatitude = 52.52
                settings.homeLongitude = 13.405
            }
            settings.deadlineCalendarIDs = [ids.deadlineCalendar]
            if !UITestMode.isPlannerDayRequested { seedRecurringLocalTask(environment) }
            seedCompletedTasks(environment)
            // The UI tests show the same screens on every weekday: today and tomorrow are working days (see `uiTestWorkdayOverrides`).
            if UITestMode.isActive {
                let planning = environment.planning
                let today = PlanDay(date: UITestMode.now(), calendar: planning.calendar)
                if settings.decisionsModuleEnabled, ProcessInfo.processInfo.arguments.contains("-TagwerkUITestDecisionReview") {
                    let card = DecisionCard(id: UUID(), createdAt: UITestMode.now(), question: "Testweg?",
                                            options: ["Alpha", "Beta"], choice: 1, assumptions: "Testannahme",
                                            confidence: 60, prediction: "Testprognose", reviewDay: today, links: DecisionLinks())
                    try environment.decisions.create(card)
                    settings.decisionLockEnabled = ProcessInfo.processInfo.arguments.contains("-TagwerkUITestDecisionLocked")
                }
                if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestBookGoal") {
                    let file = environment.books.temporary()
                    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
                    try renderer.writePDF(to: file) { context in
                        for page in 1...24 {
                            context.beginPage()
                            "Island \(page)".draw(at: CGPoint(x: 20, y: 20), withAttributes: nil)
                        }
                    }
                    let book = ReadingBook(id: try BookPDF.digest(file), title: "Island", pages: 24, last: 24,
                                           chapters: [.init(title: "Coast", start: 1)], position: .init(read: 0, next: today))
                    try environment.books.install(book, copy: file)
                }
                if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestRecallDue") {
                    let deck = try environment.recall.createDeck(name: "Planets")
                    try environment.recall.createCard(deckID: deck, front: "Red planet", back: "Mars")
                    if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestRecallConsent") {
                        environment.recallWidget.setEnabled(true)
                    }
                }
                for (day, value) in uiTestWorkdayOverrides(today: today, calendar: planning.calendar) {
                    planning.planStore.setOverride(value, on: day)
                }
                // The weekday argument changes the weekly review, not the calendar date. Keep the exam
                // on a working day and the day-off probe on a separate date without a demo appointment.
                if UITestMode.probeScenario != nil {
                    planning.planStore.setOverride(.hours(WorkHours(startMinutes: 540, endMinutes: 1080)),
                                                   on: today.adding(days: 3, calendar: planning.calendar))
                    planning.planStore.setOverride(.off, on: today.adding(days: 6, calendar: planning.calendar))
                }
                // The card "Wochenplanung" shows on the planning weekday (Sunday by default); the tests keep it hidden, so the screens
                // do not depend on the weekday of the run. The rules of the card are covered by unit tests.
                settings.weekPlanningCardDismissedDayKey = today.dayKey
                // The daily advice adds a row to "Planen" and a section to the morning sheet; it is off unless a test asks for it.
                settings.adviceEnabled = UITestMode.isAdviceRequested
                if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestParallelBooks") {
                    try seedReadingBooks(environment)
                }
                if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestForecast") {
                    settings.deadlineForecastEnabled = true
                    settings.effortHistoryInPlanning = true
                    let context = environment.modelContainer.mainContext
                    let target = today.adding(days: 3, calendar: planning.calendar)
                    let task = LocalTask(title: "Release checklist")
                    task.due = DueDate(year: target.year, month: target.month, day: target.day, hour: 10)
                    task.estimateMinutes = 1800
                    task.priorityRaw = 1
                    context.insert(task)
                    try context.save()
                    planning.planStore.assign(TaskID(source: .local, rawValue: task.id.uuidString), to: target)
                    for index in 1...3 {
                        environment.focusStore.add(EffortSampleRecord(
                            taskKey: "local:forecast-\(index)", source: .local, labels: [], estimateMinutes: 60,
                            actualMinutes: 90, method: .blocks, completedAt: planning.now().addingTimeInterval(TimeInterval(-index * 86_400))))
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestMergeRules") {
                    seedMergeRules(environment.planning.marks, calendars: ids)
                }
            }
            await environment.taskList.reload()
            if UITestMode.isActive, ProcessInfo.processInfo.arguments.contains("-TagwerkUITestStudySchedule") {
                let planning = environment.planning
                let exam = planning.today.adding(days: 2, calendar: planning.calendar)
                let unit = StudyUnit(title: "Island", prompt: "Private question", initialMinutes: 30, reviewMinutes: 5)
                let store = StudyGoalStore(context: environment.modelContainer.mainContext, settings: settings)
                try store.save(StudyGoal(title: "Atlas", exam: .manual(exam), bufferDays: 1, units: [unit]), replacing: nil)
                if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestInvalidStudyDate") {
                    let reference = EventReference(eventKey: "import", externalID: nil, calendarID: "test", title: "",
                                                   start: Date(timeIntervalSinceReferenceDate: .greatestFiniteMagnitude))
                    let goal = StudyGoal(title: "Archive", exam: .event(reference),
                                         units: [.init(title: "Coast", initialMinutes: 45, reviewMinutes: 5)])
                    let backup = try StudyGoalBackup(StudyGoalArchive(goal: goal))
                    store.context.insert(backup.makeRecord())
                    try store.context.save()
                }
            } else if UITestMode.isPlannerDayRequested {
                await seedPlannerDay(environment)
            }
            planSamples(environment, weeklyTrainingID: ids.weeklyTrainingID)
            if case .layout(let page) = UITestMode.screen, page == .planResult || page == .planDiscussion {
                UITestLayoutSheet.seedSuggestions(environment.planning, withUnscheduled: page == .planResult)
            }
            if !UITestMode.isActive {
                await environment.planning.reload()
            }
            try seedIntake(environment)
            if UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestGoalHistory") {
                let calendar = environment.capture.calendar
                let today = PlanDay(date: Date(), calendar: calendar)
                let yesterday = today.adding(days: -1, calendar: calendar)
                environment.goals.adopt(GoalPlan(validFrom: yesterday, kcal: 2150, waterMilliliters: 1750,
                                                stepsPerDay: 0, workoutMinutesPerWeek: 0, targetWeightKg: 73))
                environment.goals.adopt(GoalPlan(validFrom: today, kcal: 2300, waterMilliliters: 2000,
                                                stepsPerDay: 8000, workoutMinutesPerWeek: 150))
            }
            await environment.capture.reload()
            seedNotes(environment)
            if UITestMode.isActive, ProcessInfo.processInfo.arguments.contains("-TagwerkUITestLearningImage") {
                try seedLearningImage(environment)
            }
            if case .layout(.morningGratitude) = UITestMode.screen {
                environment.routines.setGratitude(["An early walk before the rest of the city woke up",
                                                   "Breakfast with friends", "A quiet evening"], on: environment.planning.today)
            }
            if UITestMode.isFriendsRequested { seedFriends(environment) }
            if UITestMode.isFinanceRequested {
                seedFinance(environment)
                seedFinanceForecast(environment)
            }
            if UITestMode.isWaitingRequested { await seedWaiting(environment) }
            let handledAfterMutations = environment.storeChangesHandled
            // The seeding wrote through its own store; the gateway's store reports that later and the app reloads.
            var settled = false
            if UITestMode.isActive {
                settled = await waitForStoreChangeEcho(environment, handledBeforeSeed: handledBeforeSeed)
                // If the EventKit echo was already handled before planSamples/seedPlannerDay/seedWaiting finished,
                // reload planning once so every local assignment and block is guaranteed visible before demoReady.
                if settled && environment.storeChangesHandled == handledAfterMutations {
                    await environment.planning.reload()
                }
            }
            // Phase 4: the widget reads the demo plan right away (after the UI-test store echo settled).
            environment.writeSnapshot()
            print("DemoData: sample data created")
            return .seeded(settled: settled)
        } catch {
            print("DemoData: seeding failed: \(error)")
            return .notRequested
        }
    }

    private static func seedReadingBooks(_ environment: AppEnvironment) throws {
        let library = environment.books
        let day = environment.routines.eveningDay
        let reader = ProcessInfo.processInfo.arguments.contains("-TagwerkUITestBookReader")
        environment.settings.booksInEvening = true
        for (title, chapter) in [("Alpenlicht", "Wege über den Pass"), ("Blaue See", "An der Küste")] {
            let copy = library.temporary()
            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 500))
            try renderer.writePDF(to: copy) { context in
                for page in 1...4 {
                    context.beginPage()
                    if reader, page == 4 {
                        let scan = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 100)).image { image in
                            image.cgContext.fillEllipse(in: CGRect(x: 10, y: 20, width: 60, height: 60))
                        }
                        scan.draw(in: CGRect(x: 0, y: 0, width: 400, height: 500))
                        continue
                    }
                    ("\(chapter) \(page)" as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
                }
            }
            var book = ReadingBook(id: try BookPDF.digest(copy), title: title, pages: 4, last: 4,
                                   chapters: [.init(title: chapter, start: 1), .init(title: "Rückweg", start: 3)],
                                   position: .init(read: reader ? 1 : 0, next: day, budget: 1))
            if title == "Alpenlicht", ProcessInfo.processInfo.arguments.contains("-TagwerkUITestReadingPace") {
                let calendar = environment.routines.calendar
                book.position.next = day.adding(days: -3, calendar: calendar)
                for (offset, seconds) in [180, 240, 120].enumerated() {
                    book.recordSession(through: offset + 1, on: book.position.next, calendar: calendar, readingSeconds: seconds)
                }
            }
            try library.install(book, copy: copy)
            if reader, title == "Blaue See" { try FileManager.default.removeItem(at: library.file(book.id)) }
        }
    }

    private static func seedMergeRules(_ marks: EventMarkStore, calendars: SeededIDs) {
        for (title, calendarID, merges) in [("Ablage", calendars.planCalendar, true),
                                            ("Übergabe", calendars.planCalendar, true),
                                            ("Übergabe", calendars.deadlineCalendar, false)] {
            let suggestion = MergeSuggestion(placeholderID: "", keptID: "", placeholderTitle: title,
                                             placeholderCalendarID: calendarID)
            marks.decide(suggestion, merge: merges, always: true)
        }
    }

    /// UI test mode: waits until the app has handled the EventKit changes of the seeding and nothing new arrived for
    /// `StoreChangeSettle.quietTime`, at most `StoreChangeSettle.limit` seconds (then the run continues with a log line).
    /// Returns `true` when the store change echo settled cleanly, `false` when it timed out.
    private static func waitForStoreChangeEcho(_ environment: AppEnvironment, handledBeforeSeed: Int) async -> Bool {
        let clock = ContinuousClock()
        func seconds(_ duration: Duration) -> TimeInterval {
            TimeInterval(duration.components.seconds) + TimeInterval(duration.components.attoseconds) / 1e18
        }
        let started = clock.now
        var lastActivity = started
        var lastHandled = environment.storeChangesHandled
        while true {
            let now = clock.now
            if environment.isHandlingStoreChange || environment.storeChangesHandled != lastHandled {
                lastHandled = environment.storeChangesHandled
                lastActivity = now
            }
            let state = StoreChangeSettle.state(handled: environment.storeChangesHandled, handledBeforeSeed: handledBeforeSeed,
                                                isHandling: environment.isHandlingStoreChange,
                                                quietFor: seconds(now - lastActivity), waited: seconds(now - started))
            switch state {
            case .settled: return true
            case .timedOut:
                print("DemoData: no store change echo within \(Int(StoreChangeSettle.limit)) s")
                return false
            case .waiting: try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Working hours of today and tomorrow in the UI test mode: the standard week (09:00–18:00) on every weekday. Without
    /// them a Saturday or Sunday run shows "heute ist vorbei" ("Unerledigtes verschieben", "Unerledigt von heute") at 09:30
    /// and the next planning day is Monday, so the audits would test different screens depending on the weekday.
    /// Pure function so the weekday logic is covered by a unit test.
    nonisolated static func uiTestWorkdayOverrides(today: PlanDay, calendar: Calendar) -> [PlanDay: DayOverride] {
        let hours = DayOverride.hours(WorkHours(startMinutes: 540, endMinutes: 1080))
        return [today: hours, today.adding(days: 1, calendar: calendar): hours]
    }

    /// Phase 5: three notes (one pinned, one dictated, one evening thought of yesterday, so the filter shows)
    /// and the built-in shopping categories. There is no demo reminder store: the shopping list shows the
    /// simulator's real reminders once a list is chosen.
    private static func seedLearningImage(_ environment: AppEnvironment) throws {
        let size = CGSize(width: 320, height: 160)
        let bytes = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.9) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 96, y: 48, width: 128, height: 24))
        }
        let note = environment.notes.createBlank()
        var draft = try environment.recall.outline(noteID: note.id)
        let id = UUID()
        draft.pendingImages[id] = bytes
        draft.blocks = [
            LearningBlock(depth: 0, text: "Diagram"),
            LearningBlock(depth: 0, text: MarkdownText.reference(for: id, name: "Chart", isImage: true))
        ]
        try environment.recall.saveOutline(draft)
    }

    private static func seedNotes(_ environment: AppEnvironment) {
        environment.shoppingCategories.seedIfNeeded()
        let notes = environment.notes
        guard notes.count == 0 else { return }
        let planning = environment.planning
        let yesterday = planning.today.adding(days: -1, calendar: planning.calendar)
        notes.create(text: "Heute lief die Gliederung gut.\nMorgen zuerst die Quellen sichten.", kind: .evening,
                     dayKey: NoteDayKey.string(yesterday))
        notes.create(text: "Geschenkidee für Lea\nKochbuch oder Konzertkarten", wasDictated: true)
        if let pinned = notes.create(text: "Ideen Hausarbeit\nGliederung überarbeiten\nZwei weitere Quellen suchen") {
            notes.setPinned(pinned.id, true)
        }
        // Two folders (one with a subfolder) and a note in "Zuletzt gelöscht".
        if let study = try? notes.createFolder(name: "Studium") {
            notes.create(text: "Literaturliste\nDrei Quellen zur Statistik", folderID: study.id)
            if let thesis = try? notes.createFolder(name: "Hausarbeit", parentID: study.id) {
                notes.create(text: "Gliederung\n1 Einleitung, 2 Methode, 3 Ergebnisse", folderID: thesis.id)
            }
        }
        if let home = try? notes.createFolder(name: "Haushalt") {
            notes.create(text: "Handwerker anrufen\nHeizung entlüften", folderID: home.id)
        }
        // One journal entry for yesterday, with the template filled in.
        let entry = notes.openJournalEntry(dayKey: NoteDayKey.string(yesterday))
        notes.updateText(entry.id, text: """
            Allgemeine Stimmung
            Wie geht es mir im Moment grundsätzlich?
            Ruhig und dankbar.

            Haupterlebnisse des heutigen Tages
            Ein langer Spaziergang am Fluss.

            Tagebuch
            Heute war ein guter Tag. Ich habe mir Zeit zum Nachdenken genommen.
            """)
        // Bible Study: the note of Romans with a completed session yesterday.
        if let romans = BibleBooks.book(number: 45) {
            let started = notes.startSession(book: romans, passage: "3,21-31", dayKey: NoteDayKey.string(yesterday),
                                             dateText: BibleStudyStartSheet.dateText(yesterday))
            notes.updateText(started.note.id, text: started.note.text + "3,24: ohne Verdienst gerecht gemacht, aus seiner Gnade.\n")
            notes.completeSession(started.session.id)
            // A reading plan for the tests of the plan: Romans, a chapter a day, begun four days ago with three sections read, so
            // one reading day is outstanding and the next section is 4,1–25.
            if UITestMode.isReadingPlanRequested {
                let today = environment.routines.eveningDay
                let begin = today.adding(days: -4, calendar: environment.planning.calendar)
                if let plan = notes.createReadingPlan(book: romans, fromChapter: 1, toChapter: 16, unit: .chapters, amount: 1,
                                                      weekdays: Set(1...7), startDay: begin) {
                    notes.markReadingPlanRead(plan, throughSection: 2)
                }
            }
        }
        if let discarded = notes.create(text: "Alte Einkaufsidee\nNicht mehr nötig") {
            notes.trash(discarded.id)
        }
        // A recipe note in the folder "Rezepte" (invented dish), to try the recipe note and "Zutaten auf die Einkaufsliste".
        let soup = RecipeNote(title: "Demo Linsensuppe", servings: 4,
                              ingredients: ["250 g rote Linsen", "1 Zwiebel", "2 Karotten", "1 l Gemüsebrühe", "Salz"],
                              steps: ["Zwiebel und Karotten würfeln und andünsten.", "Linsen und Brühe zugeben und 20 Minuten köcheln."])
        RecipeNoteWriter.save(soup, language: .german, store: notes)
    }

    /// Four invented accounts for the UI tests (`-TagwerkUITestFinance`); every day is counted back from today. The module is on (off with
    /// `-TagwerkUITestFinanceOff`), the sheets of the first run are marked as shown and the lock is on only when the test brings fixed
    /// answers for the device check (`-TagwerkUITestLockAuthentication`). Net worth 21.850,18 €, liquid 10.840,18 €, the oldest of the
    /// latest balances is 11 days old (40 with `-TagwerkUITestFinanceStale`).
    private static func seedFinance(_ environment: AppEnvironment) {
        let store = environment.financeStore
        let settings = environment.settings
        let today = store.today
        let stale = UITestMode.isFinanceStaleRequested
        func ago(_ days: Int) -> PlanDay { today.adding(days: -days, calendar: store.calendar) }
        settings.financeEnabled = !UITestMode.isFinanceOffRequested
        settings.financeIntroShown = true
        settings.financeEncryptionPromptShown = true
        settings.financeLockEnabled = UITestMode.lockAuthentication != nil
        settings.financeVariableSpendingCents = 65_000
        settings.financeVariableMarginPercent = 15
        settings.financeBufferCents = 850_000
        let accounts: [(name: String, kind: FinanceAccountKind, cents: Int, daysAgo: Int)] = [
            ("Girokonto", .checking, 234_018, 2),
            ("Tagesgeld", .savings, 850_000, 2),
            ("Depot", .securities, 1_421_000, 11),
            ("Studienkredit", .liability, -320_000, 2),
        ]
        for entry in accounts {
            guard let account = store.addAccount(name: entry.name, kind: entry.kind) else { continue }
            store.setBalance(accountID: account.id, day: ago(stale ? 40 : entry.daysAgo), cents: entry.cents)
        }

        var savings = FinanceCalculatorDraft(kind: .savingsPlan)
        savings.fields = [.start: "0", .monthlyRate: "200", .years: "20", .yearlyReturn: "6", .inflation: "2"]
        var loan = FinanceCalculatorDraft(kind: .loan)
        loan.usesInitialRepayment = true
        loan.fields = [.principal: "300000", .yearlyRate: "3.6", .initialRepayment: "2", .horizon: "120"]
        let locale = Locale(identifier: "en_US_POSIX")
        for (title, draft) in [("ETF 200 €", savings), ("Wohnung", loan)] {
            if let parameters = try? draft.parameters(locale: locale), let data = try? JSONEncoder().encode(parameters) {
                store.saveCalculation(kind: draft.kind, title: title, parameters: data, version: FinanceCalculatorParameters.version)
            }
        }
    }

    /// Finance forecast fixtures stay in the shared finance UI-test mode and use its pinned day.
    private static func seedFinanceForecast(_ environment: AppEnvironment) {
        let store = environment.financeStore
        let today = store.today
        let month = FinanceMonth(year: today.year, month: today.month)
        func dayKey(_ number: Int, in month: FinanceMonth) -> String {
            FinanceDay(year: month.year, month: month.month, day: min(number, month.numberOfDays)).key
        }
        let goal = store.addGoal(FinanceGoalDraft(title: "Urlaub", targetCents: 120_000,
                                                  targetDayKey: dayKey(today.day, in: month.adding(months: 7))))
        if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestFinanceLinkedGoals"),
           let account = store.accounts().first(where: { $0.name == "Girokonto" }) {
            store.addGoal(FinanceGoalDraft(title: "Fahrrad", targetCents: 300_000, targetDayKey: dayKey(1, in: month.adding(months: 2)),
                                           savedCents: 12_300, accountID: account.id))
            store.addGoal(FinanceGoalDraft(title: "Umzug", targetCents: 400_000, targetDayKey: dayKey(1, in: month.adding(months: 3)),
                                           accountID: account.id))
        }
        let drafts: [FinanceRecurringDraft] = [
            .init(title: "Gehalt", direction: .income, amountCents: 245_000, anchorDayKey: dayKey(30, in: month), category: .income),
            .init(title: "Miete", amountCents: 78_000, anchorDayKey: dayKey(1, in: month), adjustBasisPointsPerYear: 200, category: .housing),
            .init(title: "Strom", amountCents: 6_200, anchorDayKey: dayKey(5, in: month), category: .housing),
            .init(title: "Deutschlandticket", amountCents: 6_300, anchorDayKey: dayKey(1, in: month), category: .mobility),
            .init(title: "Fitnessstudio", amountCents: 2_990, anchorDayKey: dayKey(20, in: month), category: .subscription,
                  cancelByDayKey: month.adding(months: 2).lastDay.key),
            .init(title: "Rundfunkbeitrag", amountCents: 5_508, intervalMonths: 3, anchorDayKey: dayKey(15, in: month)),
            .init(title: "Internet", amountCents: 3_999, anchorDayKey: dayKey(3, in: month), category: .subscription),
            .init(title: "Handy", amountCents: 1_999, anchorDayKey: dayKey(10, in: month), category: .subscription),
            .init(title: "Streaming", amountCents: 1_099, anchorDayKey: dayKey(28, in: month), category: .subscription),
            .init(title: "ETF-Sparplan", direction: .saving, amountCents: 30_000, anchorDayKey: dayKey(15, in: month), category: .saving),
            .init(title: "Urlaubskasse", direction: .saving, amountCents: 15_000, anchorDayKey: dayKey(15, in: month),
                  category: .saving, goalID: goal.id),
        ]
        for draft in drafts { store.addRecurring(draft) }
        if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestRecurringSearch") {
            let anchor = dayKey(1, in: month.adding(months: -12))
            store.addRecurring(.init(title: "Verein jährlich", amountCents: 12_000, intervalMonths: 12, anchorDayKey: anchor))
            let paused = store.addRecurring(.init(title: "Verein pausiert", amountCents: 3_000, anchorDayKey: anchor))
            store.setPaused(paused.id, true)
            store.addRecurring(.init(title: "Verein beendet", amountCents: 4_000, anchorDayKey: anchor,
                                     endDayKey: month.adding(months: -1).lastDay.key))
        }
        if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestFinanceTemplate") {
            store.addPlannedItem(FinancePlannedItemDraft(title: "Erstattung", direction: .income, amountCents: 2_475,
                                                        dayKey: dayKey(15, in: month.adding(months: 1)),
                                                        isIncluded: false, note: "Beleg aufheben"))
        }
        store.addPlannedItem(FinancePlannedItemDraft(title: "Laptop", amountCents: 140_000,
                                                    dayKey: dayKey(15, in: month.adding(months: 3))))
        store.addPlannedItem(FinancePlannedItemDraft(title: "Urlaub", amountCents: 120_000,
                                                    dayKey: dayKey(15, in: month.adding(months: 7))))
        if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestFinanceGoalSources"),
           let savings = store.accounts().first(where: { $0.name == "Tagesgeld" }),
           let reserve = store.addAccount(name: "Reserve", kind: .savings) {
            store.addGoal(FinanceGoalDraft(title: "Auto", targetCents: 1_000_000,
                                           targetDayKey: dayKey(1, in: month.adding(months: 8)), accountID: savings.id))
            store.addGoal(FinanceGoalDraft(title: "Rad", targetCents: 100_000,
                                           targetDayKey: dayKey(1, in: month.adding(months: 9)), accountID: reserve.id))
            store.archive(reserve.id)
        }
        if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestFinanceDateNotices") {
            store.addPlannedItem(FinancePlannedItemDraft(title: "Today Expense", amountCents: 500,
                                                        dayKey: dayKey(today.day, in: month)))
            store.addPlannedItem(FinancePlannedItemDraft(title: "Later Expense", amountCents: 500,
                                                        dayKey: dayKey(1, in: month.adding(months: 12))))
        }
    }

    /// Ten invented friends with a contact history for the UI tests (`-TagwerkUITestFriends`); every day is counted back from today.
    /// With the standard circles (14, 28 and 84 days) four of them are red (Jonas, David, Ben and Nina, in that order), two yellow
    /// (Opa Karl: a call counts in full; Lea), two green (Paul has a birthday in three days), one has no entry yet and one is paused.
    private static func seedFriends(_ environment: AppEnvironment) {
        let store = environment.friendsStore
        let calendar = store.calendar
        let today = store.today
        func ago(_ days: Int) -> PlanDay { today.adding(days: -days, calendar: calendar) }
        func add(_ given: String, _ family: String, _ circle: FriendCircle, _ contacts: [(days: Int, kind: FriendContactKind)] = []) -> FriendRecord? {
            guard let friend = store.addFriend(givenName: given, familyName: family, circle: circle) else { return nil }
            for contact in contacts { store.logContact(friendID: friend.id, day: ago(contact.days), kind: contact.kind) }
            return friend
        }
        let jonas = add("Jonas", "Weber", .close, [(21, .met), (33, .wrote), (42, .met)])
        let david = add("David", "Aksoy", .friends, [(41, .met)])
        if UITestMode.isFriendsHistorySearchRequested {
            if let jonas {
                store.logContact(friendID: jonas.id, day: ago(70), kind: .called, note: "Übergabe am Bahnhof")
            }
            if let david {
                store.logContact(friendID: david.id, day: ago(75), kind: .called, note: "Übergabe im Büro")
            }
        }
        _ = add("Ben", "Schulte", .acquaintances, [(100, .met)])
        _ = add("Nina", "Roth", .close, [(16, .met)])
        if let karl = add("Opa Karl", "", .close, [(5, .called)]) { store.setCustomInterval(karl.id, days: 7) }
        // Taken over from the contacts, so that the fixed choice of the picker finds her and replaces her name.
        store.importContacts([PickedContact(identifier: "demo-lea", givenName: "Lea", familyName: "Hoffmann")], circle: .friends)
        if let lea = store.friends().first(where: { $0.contactIdentifier == "demo-lea" }) {
            store.logContact(friendID: lea.id, day: ago(24), kind: .met)
        }
        if let paul = add("Paul", "Lehmann", .friends, [(2, .met)]) {
            let birthday = today.adding(days: 3, calendar: calendar)
            store.setBirthday(paul.id, FriendBirthday(month: birthday.month, day: birthday.day))
        }
        _ = add("Tim", "Krüger", .friends, [(10, .met)])
        _ = add("Sophie", "Brandt", .acquaintances)
        if let mara = add("Mara", "Vogel", .friends, [(60, .met)]) { store.setPaused(mara.id, true) }
    }

    /// Waiting marks for the UI tests (`-TagwerkUITestWaiting`): six local tasks with a mark and two marks whose task is gone. Every day
    /// is counted from today (the clock of the store), so the sections are the same on every day of the run. With the standard rule the
    /// list shows "Nachfassen" with two rows and "Warte auf" with three tasks and one hint line (four tasks with the GitHub source),
    /// "Vertrag zurückschicken" stays in "Heute" with its badge, and the day page says that three waiting tasks rest.
    private static func seedWaiting(_ environment: AppEnvironment) async {
        let context = environment.modelContainer.mainContext
        let store = environment.waitingStore
        let calendar = store.calendar
        let today = store.today
        func day(_ offset: Int) -> PlanDay { today.adding(days: offset, calendar: calendar) }
        func due(_ offset: Int?) -> DueDate? {
            offset.map { let target = day($0); return DueDate(year: target.year, month: target.month, day: target.day) }
        }
        /// The mark was set `daysAgo` days ago at 09:00.
        func created(_ daysAgo: Int) -> Date { day(-daysAgo).date(wallMinutes: 9 * 60, calendar: calendar) }

        struct Row {
            let title: String
            let dueOffset: Int?
            let person: String
            let note: String
            let followUpOffset: Int?
            let waitedDays: Int
        }
        let rows = [
            Row(title: "Angebot Druckerei prüfen", dueOffset: 4, person: "Anna Weber", note: "Korrigiertes Angebot mit Staffelpreisen",
                followUpOffset: 0, waitedDays: 5),
            Row(title: "Rückruf Steuerberater", dueOffset: nil, person: "Hr. Brandt", note: "", followUpOffset: -3, waitedDays: 8),
            Row(title: "Vertrag zurückschicken", dueOffset: 0, person: "Kanzlei Brandt", note: "", followUpOffset: 2, waitedDays: 1),
            Row(title: "Logo-Varianten", dueOffset: nil, person: "Mira", note: "", followUpOffset: 3, waitedDays: 2),
            Row(title: "Kaution zurück?", dueOffset: nil, person: "", note: "", followUpOffset: 7, waitedDays: 21),
            Row(title: "Folien einsammeln", dueOffset: 4, person: "Lea", note: "", followUpOffset: nil, waitedDays: 3),
        ]
        for row in rows {
            let task = LocalTask(title: row.title)
            task.due = due(row.dueOffset)
            context.insert(task)
        }
        try? context.save()
        await environment.taskList.reload()
        for row in rows {
            guard let item = environment.taskList.items.first(where: { $0.title == row.title && $0.id.source == .local }) else { continue }
            let value = WaitingMarkValue(
                taskKey: item.id.key, personName: row.person, friendID: nil, note: row.note, followUp: row.followUpOffset.map(day),
                createdAt: created(row.waitedDays), updatedAt: created(row.waitedDays), title: item.title,
                containerName: item.container.name, urlString: nil, detachedSince: nil, detachedReason: nil, detachedDetail: "",
                since: day(-row.waitedDays))
            store.restore(value)
        }
        let yesterday = today.adding(days: -1, calendar: calendar).date(wallMinutes: 9 * 60, calendar: calendar)
        // Gone from Reminders (completed or deleted there): the hint line says so.
        store.restore(WaitingMarkValue(
            taskKey: "reminders:demo-missing", personName: "Hr. Brandt", friendID: nil, note: "", followUp: day(2),
            createdAt: created(6), updatedAt: created(6), title: "Steuerbescheid abwarten", containerName: "Privat", urlString: nil,
            detachedSince: yesterday, detachedReason: nil, detachedDetail: "", since: day(-6)))
        // Handed over on GitHub; only shown while the in-memory GitHub source is registered (`-TagwerkUITestGitHubTasks`).
        store.restore(WaitingMarkValue(
            taskKey: "github:demo-handed-over", personName: "Mira", friendID: nil, note: "", followUp: day(3),
            createdAt: created(4), updatedAt: created(4), title: "Logo abstimmen", containerName: "beispiel/demo",
            urlString: "https://github.com/beispiel/demo/issues/99", detachedSince: yesterday, detachedReason: .handedOver,
            detachedDetail: "@mira", since: day(-4)))
        await environment.taskList.reload()
        await environment.planning.reload()
    }

    /// The three people that "Aus Kontakten auswählen …" hands over in the UI tests (`-TagwerkUITestFriends`; the picker of the system
    /// runs outside of the app and cannot be driven): one with a photo and a birthday, one with neither, and one that is a friend
    /// already ("demo-lea", with a new family name: the take-over replaces instead of duplicating).
    static func fixedPickedContacts() -> PickedContacts {
        let size = CGSize(width: 60, height: 60)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return PickedContacts(contacts: [
            PickedContact(identifier: "demo-mia", givenName: "Mia", familyName: "Sommer", thumbnail: photo,
                          birthday: FriendBirthday(month: 3, day: 4)),
            PickedContact(identifier: "demo-noah", givenName: "Noah", familyName: "Berg"),
            PickedContact(identifier: "demo-lea", givenName: "Lea", familyName: "Hoffmann-Berg"),
        ])
    }

    /// The tasks of the day planner day (`-TagwerkUITestPlannerDay`, design §5.11): six open tasks, planned for today, with the demand the
    /// mockups show. Local tasks are not wiped, so the tasks of an earlier run are removed first.
    private static func seedPlannerDay(_ environment: AppEnvironment) async {
        let context = environment.modelContainer.mainContext
        let titles = ["Angebot Müller prüfen", "Konzept Onboarding schreiben", "Code-Review PR 412", "E-Mails beantworten",
                      "Quartalsbericht lesen", "Reisekosten einreichen"]
        for old in (try? context.fetch(FetchDescriptor<LocalTask>())) ?? [] where titles.contains(old.title) { context.delete(old) }
        let planning = environment.planning
        let today = planning.today
        struct Sample {
            let title: String
            let minutes: Int
            let priority: Int
            let load: CognitiveLoad?
            let deadline: (hour: Int, minute: Int)?
        }
        let samples = [
            Sample(title: titles[0], minutes: 60, priority: 1, load: .high, deadline: (12, 0)),
            Sample(title: titles[1], minutes: 90, priority: 2, load: .high, deadline: nil),
            Sample(title: titles[2], minutes: 60, priority: 2, load: .high, deadline: nil),
            Sample(title: titles[3], minutes: 30, priority: 3, load: .low, deadline: nil),
            Sample(title: titles[4], minutes: 120, priority: 3, load: .high, deadline: nil),
            Sample(title: titles[5], minutes: 30, priority: 3, load: nil, deadline: nil),
        ]
        var ids: [(TaskID, CognitiveLoad?)] = []
        for (index, sample) in samples.enumerated() {
            let task = LocalTask(title: sample.title, createdAt: Date.now.addingTimeInterval(TimeInterval(index)))
            task.estimateMinutes = sample.minutes
            task.priorityRaw = sample.priority
            if let deadline = sample.deadline {
                task.due = DueDate(year: today.year, month: today.month, day: today.day, hour: deadline.hour, minute: deadline.minute)
            }
            context.insert(task)
            ids.append((TaskID(source: .local, rawValue: task.id.uuidString), sample.load))
        }
        try? context.save()
        await environment.taskList.reload()
        if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestPlannerHistory") {
            environment.settings.effortHistoryInPlanning = true
            for index in 1...3 {
                environment.focusStore.add(EffortSampleRecord(
                    taskKey: "local:history-\(index)", source: .local, labels: [], estimateMinutes: 60,
                    actualMinutes: 45, method: .blocks, completedAt: Date.now.addingTimeInterval(TimeInterval(-index * 86_400))))
            }
        }
        if UITestMode.isActive, ProcessInfo.processInfo.arguments.contains("-TagwerkUITestMeetingNamesakes") {
            environment.friendsStore.addFriend(givenName: "Jo", familyName: "Winter", circle: .close)
            environment.friendsStore.addFriend(givenName: "Jo", familyName: "Winter", circle: .friends)
        }
        if UITestMode.isActive, ProcessInfo.processInfo.arguments.contains("-TagwerkUITestMeetingPreparation"),
           let first = ids.first {
            let interval = DateInterval(start: today.startDate(in: planning.calendar),
                                        end: today.adding(days: 1, calendar: planning.calendar).startDate(in: planning.calendar))
            let events = planning.calendarStore.events(in: interval, calendarIDs: planning.readableCalendarIDs())
            if let meeting = events.first(where: { $0.title == meetingFixtureTitle }) {
                planning.blocks.links.link(eventID: meeting.id, to: first.0)
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestPlannerWaiting"), let first = ids.first {
            environment.waitingStore.restore(WaitingMarkValue(
                taskKey: first.0.key, personName: "Anna", friendID: nil, note: "", followUp: today,
                createdAt: planning.now(), updatedAt: planning.now(), title: titles[0], containerName: "Local",
                urlString: nil, detachedSince: nil, detachedReason: nil, detachedDetail: "", since: today))
            environment.taskList.refreshWaitingMarks()
        }
        for (id, load) in ids {
            planning.planStore.assign(id, to: today)
            if let load { planning.taskLoads.setManual(load, for: id) }
        }
    }

    /// A local task repeating every three days from today, to try ticking off and "Rückgängig" (plan 2026-11-18,
    /// stage 2). Local tasks are not wiped, so it is created only once.
    private static func seedRecurringLocalTask(_ environment: AppEnvironment) {
        let context = environment.modelContainer.mainContext
        let title = "Pflanzen gießen"
        let existing = FetchDescriptor<LocalTask>(predicate: #Predicate { $0.title == title })
        guard ((try? context.fetchCount(existing)) ?? 0) == 0 else { return }
        let today = PlanDay(date: .now, calendar: environment.planning.calendar)
        let task = LocalTask(title: title)
        task.due = DueDate(year: today.year, month: today.month, day: today.day)
        task.recurrence = Recurrence(rule: .daily(interval: 3), start: today, end: nil, count: nil)
        context.insert(task)
        try? context.save()
    }

    /// Recent completed tasks for the weekly review.
    private static func seedCompletedTasks(_ environment: AppEnvironment) {
        let context = environment.modelContainer.mainContext
        let samples = UITestMode.isSparseLogRequested
            ? [("Rechnung ablegen", 0)]
            : [("Bibliotheksbuch zurückgeben", 1), ("Rechnung ablegen", 2)]
        for (title, daysAgo) in samples {
            let task = LocalTask(title: title)
            task.isCompleted = true
            task.completedAt = Calendar.tagwerk.date(byAdding: .day, value: -daysAgo, to: UITestMode.now())
            context.insert(task)
        }
        try? context.save()
    }

    /// Tomorrow: "Pretest vorbereiten" with a 60-minute block at 14:00, a 30-minute block of the recurring
    /// "Training" at 07:00 and "Einkaufen" planned without time.
    /// Writes blocks and assignments directly without triggering three intermediate `planning.reload()` passes;
    /// the settled store-change echo (or `loadInitialSources`) reloads planning once afterwards.
    private static func planSamples(_ environment: AppEnvironment, weeklyTrainingID: TaskID?) {
        let planning = environment.planning
        let tomorrow = planning.today.adding(days: 1, calendar: planning.calendar)
        let items = environment.taskList.items
        if !seedPretestWithReminder, let pretest = items.first(where: { $0.title == "Pretest vorbereiten" }),
           planning.canAssign(pretest.id, to: tomorrow) {
            let start = tomorrow.startDate(in: planning.calendar).addingTimeInterval(14 * 3600)
            _ = try? planning.blocks.createBlock(for: pretest, start: start, minutes: 60)
        }
        // A block of the recurring "Training", to try the save question after changing its rule.
        if let weeklyTrainingID {
            planning.planStore.assign(weeklyTrainingID, to: tomorrow)
            planning.efforts.setForDay(45, task: weeklyTrainingID, day: tomorrow)
        } else if let training = items.first(where: { $0.title == "Training" }),
           planning.canAssign(training.id, to: tomorrow) {
            let start = tomorrow.startDate(in: planning.calendar).addingTimeInterval(7 * 3600)
            _ = try? planning.blocks.createBlock(for: training, start: start, minutes: 30)
        }
        if let shopping = items.first(where: { $0.title == "Einkaufen" }),
           planning.canAssign(shopping.id, to: tomorrow), planning.futureBlockCount(for: shopping.id) == 0 {
            planning.planStore.assign(shopping.id, to: tomorrow)
        }
    }

    /// "Erfassen": breakfast (estimated), a typed snack and water today, plus earlier meals for "Zuletzt und häufig".
    private static func seedIntake(_ environment: AppEnvironment) throws {
        let context = environment.modelContainer.mainContext
        try context.delete(model: MealRecord.self)
        try context.delete(model: DrinkRecord.self)
        try context.delete(model: WorkoutRecord.self)
        try context.delete(model: PendingHealthDeletion.self)
        try context.save()
        if UITestMode.isSparseLogRequested {
            environment.settings.drinkPresets = [330, 500, 800]
            environment.settings.bedtimeMinutes = 23 * 60 + 30
            environment.settings.siriTipWaterDone = true
            environment.routineStore.adoptSuggestion()
            return
        }
        let calendar = Calendar.tagwerk
        let now = UITestMode.now()
        let today = calendar.startOfDay(for: now)
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int) -> Date {
            today.addingTimeInterval(TimeInterval(dayOffset * 86_400 + hour * 3600 + minute * 60))
        }
        func estimated(_ name: String, _ amount: String, _ kcal: Double, protein: Double, carbs: Double, fat: Double) -> MealItem {
            MealItem(name: name, amount: amount, kcalMin: (kcal * 0.85).rounded(), kcal: kcal, kcalMax: (kcal * 1.15).rounded(),
                     protein: protein, carbs: carbs, fat: fat, isEstimated: true)
        }
        let intake = environment.intake
        if UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestPatterns") {
            UserDefaults.standard.removeObject(forKey: "tagwerk.patternLabEnabled")
            // Sixteen complete weeks ending on the pinned Sunday, split evenly around 1,500 ml.
            for index in 0..<112 {
                let date = calendar.date(byAdding: .day, value: index - 111, to: today)!.addingTimeInterval(8 * 3600)
                let item = estimated("Test", "1", Double(1400 + index), protein: 40, carbs: 200, fat: 50)
                let meal = MealValue(id: UUID(), date: date, kind: .breakfast, title: "Test", items: [item], origin: .estimated)
                context.insert(MealRecord(meal, estimatedAt: date))
                let water = (index < 56 ? 1100 : 1600) + index
                context.insert(DrinkRecord(DrinkValue(id: UUID(), date: date, milliliters: water)))
            }
            try context.save()
            return
        }
        if UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestWeightHistory") {
            environment.settings.bodyFatEnabled = true
            for offset in -5...0 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
                let measurement = WeightValue(id: UUID(), date: day.addingTimeInterval(7 * 3600),
                                              kilograms: 72 - Double(offset) * 0.1, bodyFatPercent: 18 - Double(offset) * 0.2)
                intake.addWeight(measurement)
            }
        }
        let rolls = [estimated("Brötchen", "2 Stück", 300, protein: 10, carbs: 56, fat: 2),
                     estimated("Käse", "2 Scheiben", 180, protein: 12, carbs: 0, fat: 14)]
        let oats = [estimated("Haferflocken", "60 g", 225, protein: 8, carbs: 36, fat: 4),
                    estimated("Banane", "1 Stück", 105, protein: 1, carbs: 27, fat: 0),
                    estimated("Milch", "200 ml", 130, protein: 7, carbs: 10, fat: 7)]
        let bar = [MealItem(name: "Proteinriegel", amount: "", kcalMin: 210, kcal: 210, kcalMax: 210, protein: 15, carbs: 20, fat: 7)]
        let history: [(Int, Int, Int, MealKind, String, [MealItem], MealOrigin)] = [
            (-1, 7, 30, .breakfast, "Haferflocken mit Banane", oats, .estimated),
            (-2, 7, 45, .breakfast, "Haferflocken mit Banane", oats, .estimated),
            (-3, 8, 0, .breakfast, "Haferflocken mit Banane", oats, .estimated),
            (-2, 10, 30, .snack, "Proteinriegel", bar, .manual),
            (0, 7, 40, .breakfast, "2 Brötchen mit Käse", rolls, .estimated),
            (0, 10, 45, .snack, "Proteinriegel", bar, .manual),
        ]
        for (offset, hour, minute, kind, title, items, origin) in history where at(offset, hour, minute) <= now {
            intake.addMeal(MealValue(id: UUID(), date: at(offset, hour, minute), kind: kind, title: title, items: items, origin: origin),
                           estimatedAt: origin == .estimated ? at(offset, hour, minute) : nil)
        }
        for (hour, minute, milliliters) in [(8, 0, 250), (9, 10, 500), (11, 30, 250)] where at(0, hour, minute) <= now {
            intake.addDrink(DrinkValue(id: UUID(), date: at(0, hour, minute), milliliters: milliliters))
        }
    }

    private static func wipe(_ store: EKEventStore) throws {
        for calendar in store.calendars(for: .event) + store.calendars(for: .reminder)
        where calendar.title.hasPrefix(prefix) || calendar.title == planCalendarTitle {
            try store.removeCalendar(calendar, commit: false)
        }
        try store.commit()
    }

    private struct SeededIDs {
        let reminderList: String
        let planCalendar: String
        let deadlineCalendar: String
        /// Only created for the UI tests.
        let shoppingList: String?
        let weeklyTrainingID: TaskID?
    }

    private static func seed(_ store: EKEventStore, leadTimeMinutes: Int) throws -> SeededIDs {
        let calendar = Calendar.tagwerk
        // The clock of the UI test mode (pinned time and weekday), so the events lie on the days the models call today.
        let today = calendar.startOfDay(for: UITestMode.now())
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let day = calendar.date(byAdding: .day, value: dayOffset, to: today)!
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        func dayComponents(_ dayOffset: Int) -> DateComponents {
            calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: dayOffset, to: today)!)
        }

        let source = store.sources.first { $0.sourceType == .local } ?? store.defaultCalendarForNewEvents?.source
        guard let source else { throw TaskWriteError.failed("No calendar source") }

        func makeCalendar(_ title: String, for type: EKEntityType, color: CGColor) throws -> EKCalendar {
            let item = EKCalendar(for: type, eventStore: store)
            item.title = title
            item.cgColor = color
            item.source = type == .reminder ? (store.defaultCalendarForNewReminders()?.source ?? source) : source
            try store.saveCalendar(item, commit: false)
            return item
        }
        let work = try makeCalendar("Demo Termine", for: .event, color: CGColor(srgbRed: 0.2, green: 0.5, blue: 1, alpha: 1))
        let copy = try makeCalendar("Demo Freigabe", for: .event, color: CGColor(srgbRed: 0.6, green: 0.4, blue: 1, alpha: 1))
        let uni = try makeCalendar("Demo Uni", for: .event, color: CGColor(srgbRed: 0.4, green: 0.8, blue: 0.3, alpha: 1))
        let plan = try makeCalendar(planCalendarTitle, for: .event, color: CGColor(srgbRed: 0.18, green: 0.72, blue: 0.63, alpha: 1))
        let list = try makeCalendar("Demo Aufgaben", for: .reminder, color: CGColor(srgbRed: 1, green: 0.3, blue: 0.3, alpha: 1))
        let shoppingList = UITestMode.isActive
            ? try makeCalendar("Demo Einkauf", for: .reminder, color: CGColor(srgbRed: 0.95, green: 0.6, blue: 0.1, alpha: 1))
            : nil

        func event(_ title: String, _ calendarItem: EKCalendar, _ start: Date, _ end: Date, allDay: Bool = false,
                   location: String? = nil, url: URL? = nil, notes: String? = nil) throws {
            let item = EKEvent(eventStore: store)
            item.calendar = calendarItem
            item.title = title
            item.location = location
            item.url = url
            item.notes = notes
            item.startDate = start
            item.endDate = end
            item.isAllDay = allDay
            try store.save(item, span: .thisEvent, commit: false)
        }
        let plannerDay = UITestMode.isPlannerDayRequested
        if plannerDay {
            // The day of the day planner mockups: a locked appointment (its calendar is named with `-TagwerkUITestReadOnlyCalendar`)
            // and an own one; the demo events of today are left out below.
            let locked = try makeCalendar("Demo Gesperrt", for: .event, color: CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
            let eventLinks = UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestEventLinks")
            let meetingURL = eventLinks ? URL(string: "https://meet.conference.example.com/room?id=42#join") : nil
            try event(meetingFixtureTitle, locked, at(0, 10), at(0, 10, 30), url: meetingURL)
            if eventLinks {
                try event("Termin mit internem Link", work, at(0, 10, 30), at(0, 11),
                          url: URL(string: "tagwerk://plan/today"))
                try event("Termin mit Link in Notiz", work, at(0, 11), at(0, 11, 30),
                          notes: "https://notes.example.com/room")
            }
            try event("Zahnarzt", work, at(0, 16), at(0, 17))
        }
        // The same meeting in two calendars reproduces duplicate rows.
        if !plannerDay {
            try event("Seminar", work, at(0, 10), at(0, 12, 30), location: "Universität, Unter den Linden 6, Berlin")
            try event("Seminar", copy, at(0, 10), at(0, 12, 30))
            try event("Sprechstunde", work, at(0, 15), at(0, 16), location: "Praxis Dr. Muster, Hauptstraße 5, Berlin")
        }
        if UITestMode.isFriendsCalendarRequested {
            try event("Bouldern mit Tim", work, at(-7, 15), at(-7, 17))
        }
        if DemoTravelEstimator.isRequested {
            // The trip to the seminar takes 30 minutes in the demo estimator, so it starts at 09:30, ten minutes before the
            // call ends: the capsule "10 min zu früh" (PL10b).
            try event("Team-Call", work, at(0, 8, 30), at(0, 9, 40), location: "Büro, Friedrichstraße 10, Berlin")
        }
        if ProcessInfo.processInfo.arguments.contains(overlapArgument) {
            for title in ["Projektbesprechung", "Zahnarzt Kontrolle", "Anruf Steuerberater"] {
                try event(title, work, at(0, 13, 30), at(0, 14, 30))
            }
            for title in ["Rücksprache", "Angebot prüfen", "Buchung bestätigen"] {
                try event(title, work, at(0, 14, 30), at(0, 14, 45))
            }
        }
        if !plannerDay || ProcessInfo.processInfo.arguments.contains("-TagwerkUITestPlannerAllDay") {
            try event("Projektwoche", work, at(0, 0), at(1, 0), allDay: true)
        }
        if !plannerDay {
            try event("Anmeldung Abschlussarbeit", uni, at(0, 0), at(1, 0), allDay: true)
        }
        if isBusyAgenda {
            try event("Übergabe für die nächste Schicht im Empfangsbereich", work, at(0, 16), at(0, 16, 15))
            try event("Rückruf beim Team", work, at(0, 16, 15), at(0, 16, 45))
            try event("Abstimmung zum Jahresabschluss mit dem gesamten Projektteam", uni, at(0, 17), at(0, 18))
            try event("Rückmeldung zum Entwurf", uni, at(1, 13), at(1, 14))
            try event("Gemeinsame Empfehlung für die nächsten beiden Projektphasen festlegen", uni, at(13, 9), at(13, 10))
            try event("Freier Tag", work, at(0, 0), at(1, 0), allDay: true)
            try event("Aktionstag des Teams für die Vorbereitung der Abschlussveranstaltung", work, at(0, 0), at(1, 0), allDay: true)
        }
        try event("Klausur Statistik", uni, at(3, 10), at(3, 12))
        try event("Abgabe Hausarbeit", uni, at(40, 0), at(41, 0), allDay: true)
        try event("Teamtreffen", work, at(1, 9, 30), at(1, 11), location: "Zoom")
        // A deadline whose notification fires about two minutes after the start (checks banner and tap).
        let soon = UITestMode.now().addingTimeInterval(TimeInterval((leadTimeMinutes + 3) * 60))
        let soonStart = calendar.date(bySetting: .second, value: 0, of: soon) ?? soon
        if !plannerDay { try event("Abgabe Kurzbericht", uni, soonStart, soonStart.addingTimeInterval(30 * 60)) }
        let sport = EKEvent(eventStore: store)
        sport.calendar = work
        sport.title = "Sport"
        sport.startDate = at(1, 17)
        sport.endDate = at(1, 18)
        sport.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil))
        try store.save(sport, span: .futureEvents, commit: false)

        @discardableResult
        func reminder(_ title: String, due: Int?, priority: Int = 0, recurrence: EKRecurrenceRule? = nil,
                      timedDue: Date? = nil) throws -> EKReminder {
            let item = EKReminder(eventStore: store)
            item.calendar = list
            item.title = title
            item.priority = priority
            item.dueDateComponents = timedDue.map { calendar.dateComponents([.year, .month, .day, .hour, .minute], from: $0) }
                ?? due.map(dayComponents)
            if let recurrence { item.addRecurrenceRule(recurrence) }
            try store.save(item, commit: false)
            return item
        }
        // The planner fixture has exactly six candidates. Daily repeats also qualify for planning.
        var weeklyTraining: EKReminder?
        if !plannerDay {
            let daily = EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
            let training = try reminder("Training", due: 0, recurrence: daily, timedDue: weeklySeries ? at(1, 16, 45) : nil)
            if weeklySeries { weeklyTraining = training }
            try reminder("Karteikarten", due: 0, recurrence: EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil))
        }
        // The rules added with the recurrence editor: the n-th weekday of the month and yearly.
        // Days 29 to 31 are a fifth weekday, which Tagwerk does not offer; the day of the month is used then.
        let monthlyDue = at(2, 0)
        let dayOfMonth = calendar.component(.day, from: monthlyDue)
        let weekdayOfMonth = dayOfMonth <= 28
            ? [EKRecurrenceDayOfWeek(EKWeekday(rawValue: calendar.component(.weekday, from: monthlyDue)) ?? .monday,
                                     weekNumber: (dayOfMonth - 1) / 7 + 1)]
            : nil
        try reminder("Nebenkosten ablesen", due: 2, recurrence: EKRecurrenceRule(
            recurrenceWith: .monthly, interval: 1, daysOfTheWeek: weekdayOfMonth,
            daysOfTheMonth: weekdayOfMonth == nil ? [NSNumber(value: dayOfMonth)] : nil, monthsOfTheYear: nil,
            weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: EKRecurrenceEnd(occurrenceCount: 12)))
        try reminder("Versicherung prüfen", due: 5, recurrence: EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil))
        let pretest = try reminder("Pretest vorbereiten", due: 1, priority: 1)
        if !plannerDay {
            try reminder("Bericht überarbeiten", due: -2, priority: 5)
            try reminder("Literatur sichten", due: 0)
        }
        if isBusyAgenda && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestTimedDeadline") {
            let report = try reminder("Projektbericht abgeben", due: 0, priority: 1)
            report.dueDateComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: at(0, 16, 50))
            try store.save(report, commit: false)
        }
        try reminder("Einkaufen", due: nil)
        try store.commit()
        // The first task-list reload may be superseded by an EventKit change notification.
        // Use the same committed ID for the event, assignment and occurrence effort.
        let weeklyTrainingID = weeklyTraining.map { TaskID(source: .reminders, rawValue: $0.calendarItemIdentifier) }
        if let weeklyTrainingID {
            try event("Training", plan, at(1, 7), at(1, 7, 30),
                      url: TaskLinkURL.make(weeklyTrainingID), notes: CalendarBlockRules.blockNotes)
            try store.commit()
        }
        if seedPretestWithReminder {
            // Use the committed reminder ID before the first provider reload. A concurrent reload
            // can otherwise leave the reminder out of the initial task list used by planSamples.
            let block = EKEvent(eventStore: store)
            block.calendar = plan
            block.title = pretest.title
            block.startDate = at(1, 14)
            block.endDate = at(1, 15)
            block.url = TaskLinkURL.make(TaskID(source: .reminders, rawValue: pretest.calendarItemIdentifier))
            block.notes = CalendarBlockRules.blockNotes
            try store.save(block, span: .thisEvent, commit: true)
        }
        return SeededIDs(reminderList: list.calendarIdentifier, planCalendar: plan.calendarIdentifier,
                         deadlineCalendar: uni.calendarIdentifier, shoppingList: shoppingList?.calendarIdentifier,
                         weeklyTrainingID: weeklyTrainingID)
    }
}
#endif
