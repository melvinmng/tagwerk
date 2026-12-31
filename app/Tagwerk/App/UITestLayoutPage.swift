import GitHubKit
import SwiftUI
import enum TagwerkFinance.Loan
import struct TagwerkFinance.LoanInput
import TagwerkCore

/// Secondary sheets and pushed pages reached after picking a record or starting a multi-step flow.
enum UITestLayoutPage: String, CaseIterable {
    case proposalTask, proposalEvent, proposalHours, proposalLunch, proposalShopping, proposalGoals, proposalComment, proposalAssignment
    case planningHistory, gitHubLogin, restoreComparison, leftovers, waterEdit, bibleTime, ingredient
    case workingHours, moveBlock, prepare, linkEvent, linkDeadline, linkTask, recurringEffort, recurrence, taskConflict, orphanedMark
    case linkDeadlineWithoutTargets
    case planResult, planDiscussion, issueTarget, gitHubContacts, loanSchedule, wakeConfirmation
    case dueDate, planDate, bulkDate, monthTasks, morningRecord, morningGratitude
    case journalReview, bookReview, importSummary, shareText, shareFiles, shareFailure, pendingAttachments
    case experimentResults, experimentMarkedResults
    case noteChange, moveNotes, recipeLanguage, mealItem, checklist, backupPassword, changePassword
    case foodPortion, workout, externalIntake, additionalGoals, mealConsent, labelConsent, lookupConsent, goalConsent
    case shoppingChanges, table, collection, focusWeek, focusSearchWeeks, filters, calculator, recurring, suggestions, categories, recipeNotes, bibleBook, voiceDiagnostics
    case financeIntro, noteLock, noteConsent, assistantNotes, sortConsent, translateConsent, mailConsent, parked, parkedRetention
}

#if DEBUG && targetEnvironment(simulator)
/// Keep a draft open behind a silent alarm. Nothing is scheduled on the test device.
private struct WakeConfirmationFixture: View {
    @State private var draft = ""
    @State private var failure: String?

    private func start(muted: Bool, typing: Bool = false) {
        Task {
            do { try await UITestWakeSystem.shared.handOff(muted: muted, typing: typing) }
            catch { failure = error.localizedDescription }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(form: "Titel", text: $draft)
                Button("Ablauf testen") { start(muted: false) }
                Button("Ohne Medienlautstärke testen") { start(muted: true) }
                Button("Abtippen") { start(muted: false, typing: true) }
                if UITestWakeSystem.shared.recoveryCleared { Text("Ersatzalarm aufgehoben") }
                if let failure { Text(failure) }
            }
            .navigationTitle("Wecker")
        }
        // The first keystroke synchronizes the volume drop with the actual challenge window.
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)) { event in
            guard let field = event.object as? UITextField, field.isFirstResponder, field.text?.isEmpty == false else { return }
            UITestWakeSystem.shared.reduceVolumeDuringTyping()
        }
    }
}

/// Exercise the real views with a fixed, in-memory item and no automatic confirmations.
struct UITestLayoutSheet: View {
    @Environment(AppEnvironment.self) private var environment
    let page: UITestLayoutPage

    private static let batchID = UUID()

    static func seedSuggestions(_ planning: PlanningModel, withUnscheduled: Bool) {
        let block = PlanSuggestion(id: UUID(), kind: .block, taskKey: "local:example-report",
                                   title: "Complete the quarterly progress report for the entire project",
                                   day: planning.today, startMinutes: 13 * 60, minutes: 60,
                                   reason: "The next open hour before the review.")
        let remaining = UnscheduledTask(taskKey: "local:example-review", title: "Prepare slides for the review",
                                        reason: "No time left before the meeting.", code: "takenByHigherRank")
        let batch = SuggestionBatch(id: batchID, scope: .day, days: [planning.today], createdAt: planning.now(),
                                    suggestions: [block], unscheduled: withUnscheduled ? [remaining] : [],
                                    risks: [], estimates: [:], origin: .ai)
        planning.suggestionStore?.replace(with: batch)
    }

    private var planning: PlanningModel { environment.planning }
    private var taskID: TaskID { TaskID(source: .local, rawValue: "example-report") }

    private var deadline: ImportantDeadline {
        ImportantDeadline(id: "task:\(taskID.key)", title: "Complete the quarterly progress report for the entire project",
                          day: planning.today.adding(days: 3, calendar: planning.calendar),
                          time: nil, kind: .priorityOne, taskID: taskID, eventID: nil)
    }

    private var event: CalendarEvent {
        let day = page == .linkDeadlineWithoutTargets ? planning.today.adding(days: 121, calendar: planning.calendar) : planning.today
        let start = day.startDate(in: planning.calendar).addingTimeInterval(10 * 3600)
        return CalendarEvent(id: "report-review", externalID: nil, calendarID: "demo", title: "Review project milestones",
                             start: start, end: start.addingTimeInterval(3600), isAllDay: false, url: nil, isBusy: true, version: "1")
    }

    private var importModel: NotionImportModel {
        let books = page == .bookReview
        let day = planning.today
        let conflict = NotionImportConflict(id: "example", day: day, existingExcerpt: "Finish the reading notes after the workshop.",
                                           importedExcerpt: "Add the notes about the second chapter and the discussion.")
        let review = NotionImportModel.Preview(
            payload: books ? .bibleStudy([]) : .journal(NotionJournalPlan(entries: [], skipped: [])),
            counts: NotionImportPreview(newCount: 2, conflictCount: 1, alreadyImportedCount: 1), foundCount: 5,
            firstDay: books ? nil : day.adding(days: -5, calendar: planning.calendar), lastDay: books ? nil : day,
            leftOutTitles: ["An entry without a date or book association"], conflicts: books ? [] : [conflict],
            fileIssues: .init(tooLarge: 1, unreadable: 2, invalidEncoding: 3))
        let summary = NotionImportModel.Summary(created: 2, appended: 1, skipped: 2, leftOutTitles: review.leftOutTitles,
                                                fileIssues: review.fileIssues)
        return NotionImportModel(store: environment.notes, calendar: planning.calendar, target: books ? .bibleStudy : .journal,
                                 layoutPhase: page == .importSummary ? .done(summary) : .preview(review))
    }

    private var restoreComparison: some View {
        let header = BackupService.Header(format: "tagwerk", schemaVersion: 1, appVersion: "1.0",
                                          createdAt: "2026-10-12T07:10:00Z", includesPrivateNotes: false, includesFinance: true)
        let inspection = BackupService.Inspection(header: header, entities: BackupEntities())
        let device = BackupService.Counts(tasks: 42, notes: 128, habits: 8, meals: 401, friends: 12, privateNotes: 75, finance: 3)
        return RestoreComparisonSheet(inspection: inspection, device: device, encryptionEnabled: false,
                                      onReplace: {}, onCancel: {}, onProtect: {})
    }

    private var pendingAttachments: ShareInboxItem {
        let files = [
            ShareInboxFile(name: "Discussion and follow-up – December.pdf", relativePath: "minutes.pdf",
                           typeIdentifier: "com.adobe.pdf", byteCount: 342_000),
            ShareInboxFile(name: "Whiteboard.jpg", relativePath: "board.jpg", typeIdentifier: "public.jpeg", byteCount: 2_500_000)
        ]
        var item = ShareInboxItem(createdAt: planning.now(), target: .note, title: "Meeting notes", files: files)
        item.importedNoteID = UUID()
        return item
    }

    private var history: some View {
        let run = PlanningRunLog(date: planning.now(), scope: "week", tasksSent: 42, omitted: 8, freeMinutes: 330,
                                 inputCharacters: 12345, model: "Sample · Extended planning", seconds: 4.3, retried: true,
                                 blocks: 0, assignments: 8, moves: 3, dayChanges: 1, addedP1: 2,
                                 violations: ["outsideWorkHours": 1, "overlapsEvent": 2], overbookedBefore: 30)
        return NavigationStack { PlanningDiagnosticsView(loadRuns: { [run] }, clearRuns: {}) }
    }

    var body: some View {
        switch page {
        case .proposalTask:
            ProposalAdjustSheet.layoutDraft(assistant: environment.assistant, name: "create_task",
                arguments: #"{"title":"Send the revised meeting notes to the project group","due":"2027-01-08T10:30","priority":"P2","minutes":45,"source":"local"}"#)
        case .proposalEvent:
            ProposalAdjustSheet.layoutDraft(assistant: environment.assistant, name: "create_event",
                arguments: #"{"title":"Review project goals for the spring workshop","start":"2027-01-08T10:00","end":"2027-01-08T11:00","all_day":false,"location":"Room 2, Community Centre"}"#)
        case .proposalHours:
            ProposalAdjustSheet.layoutDraft(assistant: environment.assistant, name: "set_day_hours",
                arguments: #"{"day":"2027-01-08","start":"08:00","end":"16:00","off":false}"#)
        case .proposalLunch:
            ProposalAdjustSheet.layoutDraft(assistant: environment.assistant, name: "set_lunch",
                arguments: #"{"day":"2027-01-08","start":"12:30","minutes":45}"#)
        case .proposalShopping:
            ProposalAdjustSheet.layoutDraft(assistant: environment.assistant, name: "update_shopping",
                arguments: #"{"add":[{"name":"Wholegrain bread with pumpkin and sunflower seeds","quantity":"500 g"}],"check_off":["sample-rice"]}"#)
        case .proposalGoals:
            ProposalAdjustSheet.layoutDraft(assistant: environment.assistant, name: "propose_nutrition_goals",
                arguments: #"{"kcal":2000,"protein_g":120,"water_ml":2000,"reason":"Example"}"#)
        case .proposalComment:
            ProposalAdjustSheet.layoutDraft(assistant: environment.assistant, name: "add_comment",
                arguments: #"{"id":"github:example","body":"Please review the adjusted dates before our next planning meeting."}"#)
        case .proposalAssignment:
            ProposalAdjustSheet.layoutDraft(assistant: environment.assistant, name: "assign_task",
                arguments: #"{"id":"github:example","add":["project-review-coordinator"],"remove":["reviewer"]}"#)
        case .planningHistory:
            history
        case .restoreComparison:
            restoreComparison
        case .gitHubLogin:
            NavigationStack {
                Form { GitHubLoginView(model: environment.makeGitHubLoginModel()) }
                    .navigationTitle("GitHub")
            }
        case .leftovers:
            LeftoverSheet(planning: planning, taskList: environment.taskList) { _ in }
        case .waterEdit:
            let now = planning.now()
            DrinkEditSheet(drink: DrinkValue(id: UUID(), date: now, milliliters: 750), calendar: planning.calendar, now: now) { _, _ in
                .unchanged
            }
        case .bibleTime:
            BibleStudyTimeSheet(time: BibleStudyReminderTime(minutes: 420, weekdays: [2, 4, 6]), isNew: false)
        case .ingredient:
            let item = RecipeImporter.Candidate(name: "Tomatoes", quantity: "500 g", line: IngredientLine.parse("500 g Tomatoes"),
                                                category: "Produce", alreadyOnList: false)
            RecipeRowEditor(row: RecipeRow(candidate: item), categories: ["Produce", "Dairy", "Frozen foods"]) { _ in }
        case .workingHours:
            DayOverrideSheet(day: planning.today, model: planning) { _ in }
        case .moveBlock:
            BlockDaySheet(block: event, model: planning)
        case .prepare:
            PreparationSheet(deadline: deadline, model: planning)
        case .linkEvent:
            NavigationStack { EventLinkPicker(deadline: deadline, model: planning) }
        case .linkDeadline, .linkDeadlineWithoutTargets:
            DeadlinePickerSheet(event: event, model: planning)
        case .linkTask:
            NavigationStack { TaskLinkPicker(model: planning, eventID: event.id) {} }
        case .recurringEffort:
            let item = RecurringItem(taskID: taskID, title: deadline.title, minutes: 45)
            RecurringEffortSheet(item: item, day: planning.today, model: planning)
        case .orphanedMark:
            let orphan = OrphanedMark(eventKey: event.id, title: deadline.title, calendarID: event.calendarID,
                                      start: event.start, isAllDay: false, candidate: nil)
            NavigationStack {
                List {
                    OrphanedMarkRow(orphan: orphan, model: planning)
                }
                .navigationTitle("Deadlines")
                .navigationBarTitleDisplayMode(.inline)
            }
        case .taskConflict:
            NavigationStack {
                Form {
                    ConflictBanner(sourceName: "GitHub", changes: [
                        ConflictChange(field: "Titel", before: "Kapitel besprechen", after: "Kapitel mit dem Team besprechen",
                                       mine: "Termin zur gemeinsamen Korrektur des Kapitels vereinbaren"),
                        ConflictChange(field: "Priorität", before: "P3", after: "P1", mine: nil)
                    ], onReload: {}, onSaveAnyway: {})
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                .navigationTitle("Aufgabe")
                .navigationBarTitleDisplayMode(.inline)
                .opaqueNavigationBar()
            }
        case .recurrence:
            NavigationStack {
                RecurrenceEditorView(original: nil, start: planning.today, dueDay: deadline.day,
                                     calendar: planning.calendar, onChange: { _ in }, onMoveDue: { _ in })
            }
        case .wakeConfirmation:
            WakeConfirmationFixture()
        case .planResult:
            PlanResultSheet(scope: .day)
        case .planDiscussion:
            PlanBatchConversationSheet(batchID: Self.batchID)
        case .issueTarget:
            let catalog = GitHubCatalog(repositories: ["beispiel/app"], projects: [], fetchedAt: planning.now())
            let model = IssueTargetSheetModel(catalog: catalog, me: "example", repository: "beispiel/app",
                                              projectIDs: [], loadAssignable: { _ in ["example", "reviewer"] })
            IssueTargetSheet(model: model) { _, _, _ in }
        case .gitHubContacts:
            NavigationStack { RemoteContactLinksPage() }
        case .loanSchedule:
            let input = LoanInput(principal: 30_000, yearlyRate: 0.045, term: .months(24))
            let loan = try? Loan.result(input)
            NavigationStack { LoanScheduleView(rows: loan?.rows ?? []) }
        case .dueDate, .planDate:
            let due = DueDate(date: deadline.day.startDate(in: planning.calendar), includeTime: false, calendar: planning.calendar)
            let task = TaskItem(id: taskID, title: deadline.title, notes: nil, due: due, priority: nil, estimateMinutes: 45,
                                isCompleted: false, container: TaskContainer(id: "work", name: "Work", colorHex: nil),
                                url: nil, version: "1", editableFields: [])
            RescheduleDateSheet(item: task, planning: page == .planDate, calendar: planning.calendar, now: planning.now()) { _ in }
        case .bulkDate:
            BulkDateSheet(title: "Datum wählen", calendar: planning.calendar) { _ in }
        case .journalReview, .bookReview, .importSummary:
            NotionImportView(layoutModel: importModel)
        case .experimentResults, .experimentMarkedResults:
            ExperimentResultsFixture(markEveryPair: page == .experimentMarkedResults)
        case .monthTasks:
            PlanTaskPicker(model: planning, day: planning.today)
        case .morningRecord, .morningGratitude:
            NavigationStack { MorningDayView(day: planning.today) }
        case .noteChange:
            let detail = AssistantModel.NoteCardDetail.update(title: "Reading list",
                before: "Reading list\nReview the first two chapters\nPrepare questions for class",
                after: "Reading list\nReview chapters one through four and record the main findings\nPrepare questions for class")
            let card = AssistantModel.ActionCard(title: "Reading list", change: "Update the chapter range", detail: detail)
            NoteChangeSheet(card: card, detail: detail, onDecline: {}, onConfirm: {})
        case .moveNotes:
            NoteFolderPickerSheet(store: environment.notes, title: "Bewegen nach") { _ in }
        case .recipeLanguage:
            let store = environment.notes
            if let recipe = store.notes().first(where: { RecipeTranslationModel.isOffered($0, store: store) }) {
                let model = RecipeTranslationModel(noteID: recipe.id, store: store, translator: environment.recipeTranslator,
                                                   recipeLanguage: environment.settings.resolvedRecipeLanguage)
                RecipeTranslationSheet(model: model, store: store) { _ in }
            }
        case .mealItem:
            let item = MealItem(name: "Muesli", amount: "1 portion", kcalMin: 310, kcal: 345, kcalMax: 380,
                                protein: 12, carbs: 44, fat: 12, isEstimated: true)
            MealItemEditor(item: item, onSave: { _ in }, visibleNutrients: Nutrient.allCases)
        case .checklist:
            let item = ChecklistItem(title: "", order: 0, offsetMinutes: 30)
            ChecklistItemSheet(store: environment.routineStore, bedtimeMinutes: environment.settings.bedtimeMinutes,
                               item: item, isNew: true)
        case .backupPassword, .changePassword:
            PasswordSheet(purpose: page == .changePassword ? .change : .enable, onDerived: { _ in false })
        case .foodPortion:
            let food = FoodValue(name: "Whole grain bread with sunflower seeds", reference: .per100g,
                                 kcal: 240, protein: 8, carbs: 42, fat: 4)
            FoodAmountSheet(food: food) { _ in }
        case .workout:
            WorkoutSheet(model: environment.capture, existing: nil, initialActivity: .strength, initialMinutes: 45)
        case .externalIntake:
            ForeignIntakeSheet(foreign: ForeignIntake(kcal: 850, protein: 32, carbs: 112, fat: 30,
                                                      waterMilliliters: 750, sources: ["Demo Journal", "Training"]))
        case .additionalGoals:
            NavigationStack { GoalPlanView(editor: GoalPlanEditor(goals: environment.goals)) }
        case .mealConsent:
            MealConsentSheet(onAgree: {}, onDecline: {})
        case .labelConsent:
            MealConsentSheet(purpose: .label, onAgree: {}, onDecline: {})
        case .lookupConsent:
            FoodLookupConsentSheet(onAgree: {}, onDecline: {})
        case .goalConsent:
            GoalConsentSheet(onAgree: {}, onDecline: {})
        case .shoppingChanges:
            let change = ShoppingSorter.Change(itemName: "Whole grain bread with sunflower seeds",
                                               fromCategory: "Other", toCategory: "Bakery")
            let draft = ShoppingSortDraft(proposal: .init(newCategories: ["Bakery"], changes: [change]),
                                          request: .init(itemNames: [change.itemName], categoryNames: ["Other"]),
                                          current: [change.id: change.fromCategory], reviser: nil)
            ShoppingSortResultSheet(draft: draft, onApply: { _ in }, onDiscard: {})
        case .table:
            let table = MarkdownTable(header: ["Long column title for a narrow screen", "Price", "Date"], rows: [["Train", "25", "Monday"]])
            TableEditorSheet(table: table, onCancel: {}, onDone: { _ in })
        case .collection:
            NavigationStack { FocusCollectionView() }
        case .focusWeek:
            let calendar = Calendar.tagwerk
            let monday = calendar.dateInterval(of: .weekOfYear, for: planning.now())?.start ?? planning.now()
            let sessions: [FocusCollection.Session] = [
                (monday.addingTimeInterval(10 * 3600 - 1500), monday.addingTimeInterval(10 * 3600), "Notes", .completed(.three), 1500),
                (monday.addingTimeInterval(11 * 3600 - 600), monday.addingTimeInterval(11 * 3600), "", .endedEarly(.two), 600),
                (monday.addingTimeInterval(33 * 3600), monday.addingTimeInterval(34 * 3600),
                 "Complete the quarterly progress report for the entire project", .completed(.four), 50 * 60),
                (monday.addingTimeInterval(83 * 3600 - 5400), monday.addingTimeInterval(83 * 3600), "Reading", .completed(.five), 5400)
            ]
            NavigationStack {
                FocusCollectionList(weeks: FocusCollection.weeks(sessionDetails: sessions, calendar: calendar), now: planning.now)
            }
        case .focusSearchWeeks:
            let calendar = Calendar.tagwerk
            let reference = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12))!
            let sessions: [FocusCollection.Session] = [
                (nil, reference, "Notes January", .completed(.two), 15 * 60),
                (nil, calendar.date(byAdding: .day, value: -5, to: reference)!, "Notes December", .completed(.one), 8 * 60),
                (nil, calendar.date(byAdding: .day, value: -12, to: reference)!, "Notes archive", .completed(.one), 4 * 60)
            ]
            NavigationStack {
                FocusCollectionList(weeks: FocusCollection.weeks(sessionDetails: sessions, calendar: calendar), now: { reference })
            }
        case .filters:
            NavigationStack { FocusFilterGuideView() }
        case .calculator:
            NavigationStack { FinanceCalculatorsPage() }
        case .recurring:
            NavigationStack { FinanceRecurringPage() }
        case .suggestions:
            HabitSuggestionSheet(model: environment.habits)
        case .categories:
            NavigationStack { ShoppingCategoriesView(store: environment.shoppingCategories, model: environment.shopping) }
        case .recipeNotes:
            RecipeOtherNotesSheet(store: environment.notes, selectedID: .constant(nil))
        case .bibleBook:
            NavigationStack { BibleBookPicker(selected: BibleBooks.all[0]) { _ in } }
        case .voiceDiagnostics:
            NavigationStack { VoiceDiagnosticsView(client: environment.ai.client) }
        case .financeIntro:
            FinanceIntroSheet(onDone: {}, onCancel: {})
        case .noteLock:
            NoteLockIntroSheet(onLock: {}, onCancel: {})
        case .noteConsent:
            NoteConsentSheet(onAgree: {}, onDecline: {})
        case .assistantNotes:
            NoteAssistantConsentSheet(privateFolderNames: ["Tagebuch", "Privat"], onAgree: {}, onDecline: {})
        case .sortConsent:
            ShoppingSortConsentSheet(onAgree: {}, onDecline: {})
        case .translateConsent:
            ShoppingSortConsentSheet(purpose: .translate, onAgree: {}, onDecline: {})
        case .mailConsent:
            MailSummaryConsentSheet(onAgree: {}, onDecline: {})
        case .parked:
            ParkedShareSheet()
        case .parkedRetention:
            let createdAt = planning.now().addingTimeInterval(-ShareInbox.maximumAge + 24 * 60 * 60)
            let item = ShareInboxItem(createdAt: createdAt, target: .note,
                                      title: "Meeting notes and follow-up for the project group",
                                      offeredCount: ShareInbox.maximumOffers)
            ParkedShareList(items: [item], onAccept: { _ in }, onDiscard: { _ in })
        case .pendingAttachments:
            ShareNoteSheet(item: pendingAttachments, onFinished: {})
        case .shareText, .shareFiles, .shareFailure:
            ShareLayoutPreview(page: page)
        }
    }
}
#endif
