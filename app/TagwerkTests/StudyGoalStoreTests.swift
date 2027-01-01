import Foundation
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct StudyGoalStoreTests {
    private let container: ModelContainer
    private let store: StudyGoalStore
    private let modules: ModuleController

    init() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        self.container = container
        store = StudyGoalStore(context: context, settings: settings)
        modules = ModuleController(settings: settings, context: context)
    }

    private func create() throws -> StudyGoalArchive {
        modules.setEnabled(true, for: .studyGoals)
        let unit = StudyUnit(title: "Unit", initialMinutes: 45, reviewMinutes: 5)
        let goal = StudyGoal(title: "Exam", exam: .manual(.init(year: 2028, month: 5, day: 1)), units: [unit])
        try store.save(goal, replacing: nil)
        return try #require(store.load().first)
    }

    @Test func optInRetainsProgressAndStaleEditorsCannotUndoRatingsOrDeletion() throws {
        #expect(!modules.isEnabled(.studyGoals))
        #expect(throws: StudyGoalStore.Failure.disabled) { try store.load() }
        let original = try create()
        let today = PlanDay(year: 2028, month: 4, day: 30)
        let answer = StudyGoalArchive.Answer(unitID: original.goal.units[0].id, day: today, rating: .again)
        var draft = original.goal
        draft.title = "Renamed"
        try store.record(answer, in: original)
        try store.record(answer, in: original)
        #expect(throws: StudyGoalStore.Failure.changed) { try store.save(draft, replacing: original) }
        #expect(throws: StudyGoalStore.Failure.changed) { try store.delete(original) }
        modules.setEnabled(false, for: .studyGoals)
        #expect(modules.hasData(for: .studyGoals))
        #expect(throws: StudyGoalStore.Failure.disabled) { try store.record(answer, in: original) }
        modules.setEnabled(true, for: .studyGoals)
        let latest = try #require(store.load().first)
        #expect(latest.answers == [answer])
        let preview = try store.preview(today: today, capacities: [], calendar: .tagwerk)
        #expect(preview.goals.first?.units.first?.nextDueDay == PlanDay(year: 2028, month: 5, day: 1))
        try store.delete(latest)
        #expect(throws: StudyGoalStore.Failure.changed) { try store.save(draft, replacing: original) }
        #expect(try store.load().isEmpty)
    }

    @Test func noteChecksRejectLockedDeletedPrivateAndBrokenReferencesAndNeverCopyText() throws {
        let original = try create()
        let id = original.goal.units[0].id
        let note = NoteRecord(text: "Excluded note body")
        let folder = NoteFolderRecord(name: "Private", role: .journal)
        let child = NoteFolderRecord(name: "Child", parentID: folder.id)
        let context = container.mainContext
        context.insert(note)
        context.insert(folder)
        context.insert(child)
        note.isLocked = true
        try context.save()
        let source = StudySource.note(note.id)
        var bypass = original.goal
        bypass.units[0].sources.append(source)
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.save(bypass, replacing: original) }
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.link(source, to: id, in: original) }
        note.isLocked = false
        note.folderID = child.id
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.link(source, to: id, in: original) }
        child.parentID = UUID()
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.link(source, to: id, in: original) }
        child.parentID = child.id
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.link(source, to: id, in: original) }
        note.folderID = nil
        note.deletedAt = .now
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.link(source, to: id, in: original) }
        note.deletedAt = nil
        try store.link(source, to: id, in: original)
        let stored = try #require(StudyGoalBackup.collect(in: context).first)
        #expect(try stored.archive().goal.units[0].sources == [source])
        #expect(!String(decoding: stored.payload, as: UTF8.self).contains(note.text))
    }

    @Test func sourceAdditionsRecheckLocksAndCanBeRemovedWithoutReadingTheSource() throws {
        let original = try create()
        let note = NoteRecord(text: "Only visible while available")
        container.mainContext.insert(note)
        try container.mainContext.save()
        let source = StudySource.note(note.id)
        #expect(try store.noteTitle(note.id) == note.text)
        note.isLocked = true
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.add(source, in: original) }
        #expect(try store.noteTitle(note.id) == nil)
        note.isLocked = false
        note.text = "Public title\nPassword: example"
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.add(source, in: original) }
        note.text = "Only visible while available"
        try store.add(source, in: original)
        let latest = try #require(store.load().first)
        let unit = try #require(latest.goal.units.last)
        #expect(unit.sources == [source] && unit.prompt == nil)
        #expect(!String(decoding: try JSONEncoder().encode(latest), as: UTF8.self).contains(note.text))
        note.isLocked = true
        #expect(try store.noteTitle(note.id) == nil)
        try store.unlink(source, from: unit.id, in: latest)
        #expect(try store.load().first?.goal.units.last?.sources.isEmpty == true)
    }

    @Test func ambiguousOrUnknownNoteMetadataNeverGrantsAccess() throws {
        let original = try create()
        let folder = NoteFolderRecord(name: "Folder")
        let note = NoteRecord(text: "Example")
        note.folderID = folder.id
        #expect(store.visibleTitle(note, folders: { _ in [folder, folder] }) == nil)
        folder.roleRaw = "unknown"
        #expect(store.visibleTitle(note, folders: { _ in [folder] }) == nil)
        note.folderID = nil
        note.kindRaw = "unknown"
        #expect(store.visibleTitle(note, folders: { _ in [] }) == nil)
        note.kindRaw = NoteKind.free.rawValue
        let other = NoteRecord(text: "Other")
        other.id = note.id
        container.mainContext.insert(note)
        container.mainContext.insert(other)
        try container.mainContext.save()
        #expect(try store.noteTitle(note.id) == nil)
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.add(.note(note.id), in: original) }
        #expect(try store.load() == [original])
    }

    @Test(arguments: [false, true])
    func recipeNotesRequireShoppingForSelectionDisplayAndLinking(nested: Bool) throws {
        let original = try create()
        modules.setEnabled(true, for: .notes)
        modules.setEnabled(true, for: .shopping)
        let recipes = NoteFolderRecord(name: "Recipes", role: .recipes)
        let child = NoteFolderRecord(name: "Child", parentID: recipes.id)
        let note = NoteRecord(text: "Example recipe")
        let ordinary = NoteRecord(text: "Ordinary note")
        note.folderID = nested ? child.id : recipes.id
        let context = container.mainContext
        context.insert(recipes)
        context.insert(child)
        context.insert(note)
        context.insert(ordinary)
        try context.save()
        let source = StudySource.note(note.id)
        let folders = [recipes, child]
        func pickerTitle() -> String? {
            store.visibleTitle(note) { id in folders.filter { $0.id == id } }
        }
        #expect(pickerTitle() == note.text)
        try store.add(source, in: original)
        let linked = try #require(store.load().first)
        #expect(try store.noteTitle(note.id) == note.text)
        modules.setEnabled(false, for: .shopping)
        #expect(modules.isEnabled(.notes) && modules.isEnabled(.studyGoals))
        #expect(pickerTitle() == nil)
        #expect(try store.noteTitle(note.id) == nil)
        #expect(try store.noteTitle(ordinary.id) == ordinary.text)
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.add(source, in: linked) }
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) {
            try store.link(source, to: linked.goal.units[0].id, in: linked)
        }
        #expect(try store.load() == [linked])
        modules.setEnabled(true, for: .shopping)
        #expect(try store.noteTitle(note.id) == note.text)
    }

    @Test func exerciseSelectionAndLinkingRecheckTheReminderWhileItsOldListStillExists() async throws {
        let list = ListInfo(id: "work", title: "Work", colorHex: nil, kind: .local)
        let shop = ListInfo(id: "shop", title: "Shopping", colorHex: nil, kind: .local)
        let record = ReminderRecord(id: "exercise", title: "Exercise", notes: nil, due: nil, ekPriority: 0,
                                    isCompleted: false, listID: list.id, lastModified: nil)
        let reminders = InMemoryReminderStore(lists: [list, shop], records: [record])
        let environment = try AppEnvironment(modelContainer: container, notificationCenter: FakeNotificationCenter(),
                                             health: FakeHealthStore(), reminderStore: reminders)
        let original = try create()
        environment.settings.shoppingListID = shop.id
        await environment.taskList.reload(only: [.reminders])
        let sources = StudySources(environment: environment)
        let item = try #require(sources.availableTasks.first { $0.id.source == .reminders })
        let source = StudySource.task(item.id)
        let available: (TaskID) -> Bool = { sources.task($0) != nil }
        let reads = reminders.openReminderCalls
        var moved = record
        moved.listID = shop.id
        var completed = record
        completed.isCompleted = true
        var sensitive = record
        sensitive.title = "Password"
        for changed in [moved, completed, sensitive, nil] {
            reminders.records[record.id] = changed
            #expect(environment.taskList.items.contains(item))
            #expect(!sources.availableTasks.contains { $0.id == item.id })
            #expect(sources.task(item.id) == nil && sources.title(source) == nil)
            #expect(throws: StudyGoalStore.Failure.sourceUnavailable) {
                try store.add(source, in: original, taskAvailable: available)
            }
            #expect(throws: StudyGoalStore.Failure.sourceUnavailable) {
                try store.link(source, to: original.goal.units[0].id, in: original, taskAvailable: available)
            }
            #expect(try store.load() == [original])
        }
        reminders.records[record.id] = record
        reminders.records[record.id]?.title = "Updated exercise"
        #expect(sources.title(source) == "Updated exercise")
        #expect(sources.availableTasks.first { $0.id == item.id }?.title == "Updated exercise")
        #expect(reminders.openReminderCalls == reads && reminders.saveCount == 0)
    }

    @Test func removedReminderListHidesLoadedTaskAndBlocksStaleSelections() async throws {
        let list = ListInfo(id: "practice", title: "Practice", colorHex: nil, kind: .local)
        let record = ReminderRecord(id: "exercise", title: "Exercise", notes: nil, due: nil, ekPriority: 0,
                                    isCompleted: false, listID: list.id, lastModified: nil)
        let reminders = InMemoryReminderStore(lists: [list], records: [record])
        let environment = try AppEnvironment(modelContainer: container, notificationCenter: FakeNotificationCenter(),
                                             health: FakeHealthStore(), reminderStore: reminders)
        let original = try create()
        environment.settings.selectedReminderListIDs = [list.id]
        await environment.taskList.reload(only: [.reminders])
        let sources = StudySources(environment: environment)
        let item = try #require(sources.availableTasks.first { $0.id.source == .reminders })
        let source = StudySource.task(item.id)
        let available: (TaskID) -> Bool = { sources.task($0) != nil }
        try store.add(source, in: original, taskAvailable: available)
        let linked = try #require(store.load().first)
        #expect(sources.title(source) == record.title)
        let loads = reminders.openReminderCalls
        reminders.listInfos = []
        #expect(environment.taskList.items.contains(item))
        #expect(!sources.availableTasks.contains(item))
        #expect(sources.title(source) == nil)
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) {
            try store.add(source, in: linked, taskAvailable: available)
        }
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) {
            try store.link(source, to: linked.goal.units[0].id, in: linked, taskAvailable: available)
        }
        #expect(try store.load() == [linked])
        environment.settings.selectedReminderListIDs = nil
        #expect(sources.title(source) == nil)
        reminders.listInfos = [list]
        #expect(sources.title(source) == record.title)
        environment.settings.selectedReminderListIDs = []
        #expect(sources.title(source) == nil)
        environment.settings.selectedReminderListIDs = [list.id]
        environment.settings.shoppingListID = list.id
        #expect(sources.title(source) == nil)
        environment.settings.shoppingListID = nil
        reminders.accessState = .denied
        #expect(sources.title(source) == nil)
        #expect(reminders.openReminderCalls == loads)
    }

    @Test func repeatedPracticeUnitsKeepDistinctIDsAndRejectStaleOrUnavailableTasks() throws {
        let original = try create()
        let id = TaskID(source: .local, rawValue: "example")
        let source = StudySource.task(id)
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.add(source, in: original) }
        try store.add(source, in: original, taskAvailable: { $0 == id })
        #expect(throws: StudyGoalStore.Failure.changed) { try store.add(source, in: original, taskAvailable: { _ in true }) }
        let latest = try #require(store.load().first)
        try store.add(source, in: latest, taskAvailable: { $0 == id })
        let units = try #require(store.load().first).goal.units
        #expect(units.count == 3 && units[1].id != units[2].id)
        #expect(units[1].sources == [source] && units[2].sources == [source])
    }

    @Test func editingAnExamIsAtomicAndNeverCopiesEventDetails() throws {
        let original = try create()
        let day = PlanDay(year: 2028, month: 5, day: 2)
        let start = day.startDate(in: .tagwerk)
        let event = CalendarEvent(id: "occurrence", externalID: "external", calendarID: "selected", title: "Hidden event",
                                  start: start, end: start.addingTimeInterval(60), isAllDay: false, url: nil, isBusy: true, version: "1")
        var draft = original.goal
        draft.title = "Updated exam"
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) {
            try store.save(draft, replacing: original, deadline: event) { _ in false }
        }
        #expect(try store.load() == [original])
        try store.save(draft, replacing: original, deadline: event) { $0 == event }
        let linked = try #require(store.load().first)
        #expect(linked.goal.title == draft.title)
        guard case .event(let reference) = linked.goal.exam else {
            Issue.record("The deadline was not linked.")
            return
        }
        #expect(reference.title.isEmpty && reference.eventKey == event.id && reference.start == start)
        draft.exam = .manual(day)
        try store.save(draft, replacing: linked)
        #expect(try store.load().first?.goal.exam == .manual(day))
    }

    @Test func linksRequireCurrentAccessAndOnlyConfirmedEventsFeedThePlan() throws {
        let original = try create()
        let id = original.goal.units[0].id
        let task = StudySource.task(TaskID(source: .local, rawValue: "example"))
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.link(task, to: id, in: original) }
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) {
            try store.link(.book(id: "unavailable", chapterID: UUID()), to: id, in: original)
        }
        try store.link(task, to: id, in: original, taskAvailable: { $0.source == .local })
        let latest = try #require(store.load().first)
        let today = PlanDay(year: 2028, month: 4, day: 30)
        let start = today.adding(days: 1, calendar: .tagwerk).startDate(in: .tagwerk)
        var event = CalendarEvent(id: "occurrence", externalID: nil, calendarID: "calendar", title: "Not copied",
                                  start: start, end: start.addingTimeInterval(60), isAllDay: false, url: nil, isBusy: true, version: "1")
        event.isCancelled = true
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) {
            try store.linkDeadline(event, in: latest, isAvailableDeadline: { _ in true })
        }
        event.isCancelled = false
        try store.linkDeadline(event, in: latest, isAvailableDeadline: { _ in true })
        let unknown = try store.preview(today: today, capacities: [], calendar: .tagwerk)
        #expect(unknown.unresolvedGoalIDs == [latest.id])
        let hours = WorkHours(startMinutes: 540, endMinutes: 570)
        let week = WeekSchedule(hoursByWeekday: [today.weekday(in: .tagwerk): hours])
        let capacity = DeadlineDayInput(day: today, calendar: .tagwerk, schedule: week)
            .netCapacity(asOf: today.startDate(in: .tagwerk), calendar: .tagwerk)
        let plan = try store.preview(today: today, capacities: [capacity], calendar: .tagwerk) { reference in
            #expect(reference.title.isEmpty)
            return .exact(event)
        }
        #expect(plan.shortfallMinutes == 15)
        #expect(plan.days.first?.allocations.first?.unitID == id)
        #expect(try store.load().first?.answers.isEmpty == true)
    }
}
