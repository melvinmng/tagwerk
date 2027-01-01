import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

private enum PrePlaybookSchema: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        ModelContainerFactory.modelTypes.filter { $0 != PlaybookRecord.self }
    }
}

@MainActor
struct PlaybookStoreTests {
    @Test func storeBeforePlaybooksOpensWithAnEmptyLibraryAndPreservesExistingTasks() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "migration.store")
        try autoreleasepool {
            let schema = Schema(versionedSchema: PrePlaybookSchema.self)
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let old = try ModelContainer(for: schema, configurations: config)
            old.mainContext.insert(LocalTask(title: "Migration sample"))
            try old.mainContext.save()
        }
        let upgraded = try ModelContainerFactory.make(url: url)
        #expect(try PlaybookStore(container: upgraded).templates().isEmpty)
        #expect(try upgraded.mainContext.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Migration sample"])
    }

    @Test func persistsEditsAcrossReopeningWithoutCreatingTasks() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "playbooks.store")
        let holiday = PlanDay(year: 2027, month: 1, day: 1)
        let original = PlaybookTemplate(title: "Release", steps: [
            PlaybookStep(title: "Review", offsetDays: -2, movesToPreviousWorkday: true, estimateMinutes: 45,
                         load: .high, priority: .p2, source: .jira, checklist: ["A", "B"], note: "Note")
        ], holidays: [holiday])
        var edited = original
        edited.title = "Updated"
        edited.steps[0].offsetDays = 1
        edited.steps.append(PlaybookStep(title: "Review", source: .github))
        do {
            let store = PlaybookStore(container: try ModelContainerFactory.make(url: url))
            try store.save(original)
            #expect(try store.templates() == [original])
            try store.save(edited, replacing: original)
        }
        let store = PlaybookStore(container: try ModelContainerFactory.make(url: url))
        #expect(try store.templates() == [edited])
        _ = try edited.preview(target: holiday, calendar: testCalendar())
        #expect(try store.container.mainContext.fetchCount(FetchDescriptor<LocalTask>()) == 0)
        try store.delete(edited)
        #expect(try store.templates().isEmpty)
    }

    @Test func invalidOrStaleDraftCannotReplaceSavedVersionOrCommitOtherChanges() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = PlaybookStore(container: container)
        let context = container.mainContext
        context.autosaveEnabled = false
        context.insert(LocalTask(title: "Unsaved", createdAt: testNow()))
        let original = PlaybookTemplate(title: "A", steps: [PlaybookStep(title: "Review")])
        try store.save(original)
        var draft = original
        draft.steps = []
        #expect(throws: PlaybookTemplate.Failure.invalidTemplate) { try store.save(draft, replacing: original) }
        draft.steps = [PlaybookStep(title: "B")]
        #expect(throws: PlaybookStore.Failure.changed) { try store.save(draft) }
        #expect(throws: PlaybookStore.Failure.changed) { try store.delete(draft) }
        #expect(try store.templates() == [original])
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<LocalTask>()) == 0)
    }
}

extension PlaybookStoreTests {
    @Test func reopenedRunRestoresOnlyTheApprovedStepsAndUndoesWithoutItsTemplate() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let links = directory.appending(path: "Links")
        var key: String?
        func journal() -> DeviceTaskBatchJournal {
            DeviceTaskBatchJournal(directory: directory.appending(path: "Journal"), readKey: { key }, storeKey: { key = $0 })
        }
        let calendar = testCalendar()
        let day = PlanDay(date: testNow(), calendar: calendar)
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = PlaybookStore(container: container)
        let template = PlaybookTemplate(title: "Release", steps: [
            PlaybookStep(title: "Review", load: .low, checklist: ["One"]),
            PlaybookStep(title: "Skip", source: .github),
            PlaybookStep(title: "Publish", load: .high)
        ])
        try store.save(template)
        let proposal = try PlaybookReview(template: template, target: day, calendar: calendar,
                                          excluded: [template.steps[1].id], destinations: [:], previous: [])
        let saved = try PlaybookHistory(directory: links).confirm(proposal, released: [], at: testNow(), journal: journal())
        let model = TaskListModel(providers: [LocalTaskProvider(context: container.mainContext)], calendar: calendar)
        await model.reload()
        let writer = TaskBatchAppWriter(model: model, container: container, remoteAllowed: { _ in false },
                                        reminderAllowed: { _ in false })
        let created = try await model.confirmedBatches.run(saved.batch, request: .resume(saved.pendingIDs), journal: journal(),
                                                          writer: writer, calendar: calendar)
        #expect(created.playbookCreatedCount == 2)
        try store.delete(template)

        let restarted = TaskListModel(providers: [LocalTaskProvider(context: container.mainContext)], calendar: calendar)
        await restarted.reload()
        let history = PlaybookHistory(directory: links)
        let previous = try history.previous(templateID: template.id, target: day)
        #expect(previous.map(\.id) == [proposal.id])
        let id = try #require(previous.first?.id)
        let storage = LocalTaskBatchStorage(model: restarted, container: container, calendarStore: FakeCalendarStore())
        let service = restarted.confirmedBatches
        #expect(try service.restore(id, journal: journal(), local: storage) == created)
        #expect(restarted.items.count == 2)
        let preview = try service.previewUndo(id, journal: journal(), local: storage)
        #expect(preview.steps.map(\.title) == ["Publish", "Review"])
        let undone = try service.undoConfirmed(preview, journal: journal(), local: storage)
        #expect(undone.playbookCreatedCount == 0)
        #expect(try journal().load(id) == undone)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<LocalTask>()) == 0)
    }
}
