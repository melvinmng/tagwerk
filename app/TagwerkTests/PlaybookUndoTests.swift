import Foundation
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct PlaybookUndoTests {
    private let journal = TestTaskBatchJournal()
    private let calendar = testCalendar()
    private let calendarStore = FakeCalendarStore()
    private let day = PlanDay(year: 2026, month: 11, day: 25)

    private func create(_ steps: [PlaybookStep], in container: ModelContainer) async throws
        -> (storage: LocalTaskBatchStorage, record: TaskBatchRecord) {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let template = PlaybookTemplate(title: "Release", steps: steps)
        let review = try PlaybookReview(template: template, target: day, calendar: calendar, excluded: [],
                                        destinations: [:], previous: [])
        let saved = try PlaybookHistory(directory: directory).confirm(review, released: [], at: testNow(), journal: journal)
        let tasks = TaskListModel(providers: [LocalTaskProvider(context: container.mainContext)], now: testNow, calendar: calendar)
        let activity = TaskActivityStore(context: container.mainContext)
        tasks.onActivity = { activity.record($0) }
        await tasks.reload()
        let writer = TaskBatchAppWriter(model: tasks, container: container, remoteAllowed: { _ in false },
                                        reminderAllowed: { _ in false })
        let record = try await tasks.confirmedBatches.run(saved.batch, request: .resume(saved.pendingIDs),
                                                         journal: journal, writer: writer, calendar: calendar)
        #expect(record.playbookCreatedCount == steps.count)
        return (LocalTaskBatchStorage(model: tasks, container: container, calendarStore: calendarStore), record)
    }

    @Test func retainedBlockAfterWaitingProtectsTaskAndInvalidatesEarlierPreview() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        settings.planCalendarID = "plan"
        try context.save()
        let planned = PlaybookStep(title: "Prepare")
        let unplanned = PlaybookStep(title: "Prepare")
        let (storage, record) = try await create([planned, unplanned], in: container)
        let tasks = storage.model
        let service = tasks.confirmedBatches
        let id = try #require(record.reservations[planned.id]?.taskID)
        let item = try #require(tasks.items.first { $0.id == id })
        let before = try service.previewUndo(record.batch.id, journal: journal, local: storage)
        #expect(before.steps.count == 2)

        let plans = PlanStore(context: context)
        let blocks = BlockPlanner(store: calendarStore, planStore: plans, links: EventLinkStore(context: context),
                                  settings: settings, calendar: calendar)
        let marks = WaitingStore(context: context, now: testNow, calendar: calendar)
        WaitingWiring.connect(store: marks, taskList: tasks)
        let planning = PlanningModel(taskList: tasks, calendarStore: calendarStore, reminderStore: FakeAccessStore(),
                                     planStore: plans, efforts: RecurringEffortStore(context: context), blocks: blocks,
                                     settings: settings, marks: EventMarkStore(context: context), now: testNow, calendar: calendar)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let waiting = WaitingModel(store: marks, taskList: tasks, planning: planning, undo: undo, defaultDays: { 3 })
        let start = testNow().addingTimeInterval(86_400)
        #expect(await planning.createBlock(for: item, start: start, minutes: 30) == .created)
        #expect(plans.assignment(for: id) != nil)
        await waiting.save(WaitingDraft(note: "Reply"), for: [item], deleteFutureBlocks: false)
        #expect(marks.mark(for: id) != nil && plans.assignment(for: id) == nil)
        await waiting.backToFlow(item)
        #expect(marks.mark(for: id) == nil && plans.assignment(for: id) == nil)
        #expect(calendarStore.storedEvents.first?.url == TaskLinkURL.make(id))
        settings.planCalendarID = "other"
        try context.save()

        #expect(throws: TaskBatchError.staleUndo) { try service.undoConfirmed(before, journal: journal, local: storage) }
        #expect(try journal.load(record.batch.id) == record)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<LocalTask>()) == 2)
        let preview = try service.previewUndo(record.batch.id, journal: journal, local: storage)
        #expect(preview.steps.map(\.id) == [unplanned.id])
        calendarStore.calendarAccessState = .denied
        #expect(throws: TaskBatchError.staleUndo) { try service.undoConfirmed(preview, journal: journal, local: storage) }
        calendarStore.calendarAccessState = .fullAccess
        let result = try service.undoConfirmed(preview, journal: journal, local: storage)
        #expect(result.outcomes[unplanned.id] == .undone && result.outcomes[planned.id] == record.outcomes[planned.id])
        #expect(tasks.items.map(\.id) == [id])
        #expect(calendarStore.writes == [.createBlock])
    }

    @Test(arguments: [true, false], [true, false])
    func offlineUndoAndConcurrentStudyLinkRequireOneChoice(linkUploadsFirst: Bool, keepLink: Bool) async throws {
        let database = CloudSyncTests.Database()
        let a = try CloudSyncTests.Device(database)
        let b = try CloudSyncTests.Device(database)
        defer {
            a.sync.setEnabled(false)
            b.sync.setEnabled(false)
            a.cleanUp()
            b.cleanUp()
        }
        a.sync.observe(a.context)
        b.sync.observe(b.context)
        a.settings.studyGoalsModuleEnabled = true
        let unit = StudyUnit(title: "Private unit", initialMinutes: 30, reviewMinutes: 5)
        let goal = StudyGoal(title: "Private exam", exam: .manual(day), units: [unit])
        try StudyGoalStore(context: a.context, settings: a.settings).save(goal, replacing: nil)
        let step = PlaybookStep(title: "Exercise", load: .high)
        let (storage, record) = try await create([step], in: a.container)
        let reservation = try #require(record.reservations[step.id])
        let taskKey = LocalTaskBackup.modelName + "/" + reservation.id.uuidString
        let goalKey = StudyGoalBackup.modelName + "/" + goal.id.uuidString
        await a.sync.sync()
        await b.sync.sync()
        #expect(a.sync.failure == nil && b.sync.failure == nil)
        let initial = try #require(database.snapshot)
        b.settings.studyGoalsModuleEnabled = true
        let goals = StudyGoalStore(context: b.context, settings: b.settings)
        let original = try #require(try goals.load().first)
        let fetched = try await LocalTaskProvider(context: b.context).task(id: reservation.taskID)
        let item = try #require(fetched)
        try goals.link(.task(item.id), to: unit.id, in: original, taskAvailable: { $0 == item.id })
        if linkUploadsFirst { await b.sync.sync() }

        let service = storage.model.confirmedBatches
        let preview = try service.previewUndo(record.batch.id, journal: journal, local: storage)
        let undone = try service.undoConfirmed(preview, journal: journal, local: storage)
        #expect(undone.outcomes[step.id] == .undone)
        if !linkUploadsFirst { await a.sync.sync() }
        let first = linkUploadsFirst ? b : a
        let second = linkUploadsFirst ? a : b
        let prior = try #require(database.snapshot)
        #expect(first.sync.failure == nil)
        #expect((prior.rows[taskKey] != nil) == linkUploadsFirst)
        #expect((prior.rows[goalKey] != initial.rows[goalKey]) == linkUploadsFirst)
        let writes = database.writes
        await second.sync.sync()
        #expect(second.sync.failure == .conflict && database.writes == writes)
        let review = try #require(second.sync.review)
        let keys = Set(review.items.map(\.key))
        #expect(keys.contains(taskKey) && keys.contains(goalKey))
        #expect(review.items.allSatisfy { !$0.title.contains("Private") })
        #expect(database.snapshot == prior)

        let choice: CloudChoice = linkUploadsFirst == keepLink ? .remote : .local
        await second.sync.sync(resolution: CloudResolution(review: review, choice: choice))
        await first.sync.sync()
        let expected: Set<UUID> = keepLink ? [reservation.id] : []
        for device in [a, b] {
            #expect(device.sync.failure == nil && device.sync.review == nil)
            let reader = ModelContext(device.container)
            let retained = try await LocalTaskProvider(context: reader).task(id: item.id)
            #expect((retained != nil) == keepLink)
            let saved = try #require(try StudyGoalBackup.collect(in: reader).first)
            #expect(try saved.linkedLocalTaskIDs() == expected)
            #expect((TaskLoadStore(context: reader).stored(for: item.id)?.level == .high) == keepLink)
            #expect(TaskActivityStore(context: reader).entries().map(\.taskKey) == (keepLink ? [item.id.key] : []))
        }
    }
}
