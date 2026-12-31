import Foundation
import HealthBridge
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

private enum BeforeMeetingFollowUp: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        ModelContainerFactory.preSleepModelTypes + [SleepNightRecord.self, PlaybookRecord.self]
    }
}

@MainActor
struct MeetingFollowUpTests {
    private let calendar = FakeCalendarStore()
    private let reminders = InMemoryReminderStore(lists: [
        ListInfo(id: "work", title: "Work", colorHex: nil, kind: .calDAV, sourceID: "original")
    ])
    private let journal = TestTaskBatchJournal()
    private let local = ConfirmedTaskBatch.Step(id: UUID(), target: .local, title: "Budget", notes: "Review")
    private let external = ConfirmedTaskBatch.Step(id: UUID(), target: .reminders(listID: "work"), title: "Call",
                                                   notes: "Approved", sourceAccountID: "original")

    private func fixture(in existing: ModelContainer? = nil) async throws -> MeetingFollowUpModel {
        let container = try existing ?? ModelContainerFactory.make(inMemory: true)
        let environment = try AppEnvironment(modelContainer: container, notificationCenter: FakeNotificationCenter(),
                                             health: FakeHealthStore(), snapshotWriter: WidgetSnapshotWriter(directory: nil, reload: {}),
                                             reminderStore: reminders)
        let context = container.mainContext
        let plans = PlanStore(context: context)
        let blocks = BlockPlanner(store: calendar, planStore: plans, links: EventLinkStore(context: context),
                                  settings: environment.settings, calendar: testCalendar())
        let planning = PlanningModel(taskList: environment.taskList, calendarStore: calendar, reminderStore: reminders,
                                     planStore: plans, efforts: RecurringEffortStore(context: context), blocks: blocks,
                                     settings: environment.settings, marks: EventMarkStore(context: context),
                                     now: testNow, calendar: testCalendar())
        await environment.taskList.reload(only: [.local, .reminders])
        let start = testNow().addingTimeInterval(-3600)
        var event = CalendarEvent(id: "private-event", externalID: nil, calendarID: "office", title: "Private subject",
                                  start: start, end: testNow(), isAllDay: false, url: nil, isBusy: true, version: "1")
        event.isInvitation = true
        event.isEditable = false
        event.notes = "Raw minutes"
        event.attendeeNames = ["person@example.invalid"]
        calendar.storedEvents = [event]
        let store = MeetingFollowUpStore(environment: environment, model: planning, event: event)
        let model = MeetingFollowUpModel(store: store, journal: journal)
        model.open()
        #expect(model.loaded && model.receipt == nil)
        return model
    }

    @Test func previousStoreReopensTwiceWithoutInferringCompletionFromExistingNotes() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "fixture.store")
        let run = UUID()
        try autoreleasepool {
            let schema = Schema(versionedSchema: BeforeMeetingFollowUp.self)
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let old = try ModelContainer(for: schema, configurations: config)
            let locked = NoteRecord(text: "Old note")
            locked.isLocked = true
            old.mainContext.insert(locked)
            try old.mainContext.save()
        }
        try autoreleasepool {
            let upgraded = try ModelContainerFactory.make(url: url)
            let context = upgraded.mainContext
            #expect(try context.fetchCount(FetchDescriptor<MeetingFollowUpRecord>()) == 0)
            let receipt = MeetingFollowUpRecord(occurrence: "test", runID: run, hasBatch: false)
            receipt.completedAt = testNow()
            receipt.localLinks = try JSONEncoder().encode([UUID: TaskID]())
            context.insert(receipt)
            try context.save()
        }
        try autoreleasepool {
            let reopened = try ModelContainerFactory.make(url: url)
            let context = reopened.mainContext
            #expect(try context.fetch(FetchDescriptor<MeetingFollowUpRecord>()).map(\.runID) == [run])
            #expect(try context.fetch(FetchDescriptor<NoteRecord>()).map(\.isLocked) == [true])
        }
    }

    @Test(arguments: [false, true])
    func meetingCommitInvalidatesThePrivateSnapshotBeforeTheNextSync(withTask: Bool) async throws {
        let database = CloudSyncTests.Database()
        let device = try CloudSyncTests.Device(database)
        defer { device.sync.setEnabled(false); device.cleanUp() }
        let model = try await fixture(in: device.container)
        device.context.insert(LocalTask(title: "Baseline"))
        try device.context.save()
        device.sync.observe(device.context)
        await device.sync.sync()
        let baseline = try #require(database.snapshot)
        model.plan.local.decisions = "Option B"
        if withTask { model.plan.steps = [local] }
        let start = try #require(model.confirm())
        await start.value
        let receipt = try #require(try model.store.receipt())
        let noteID = try #require(receipt.noteID)
        #expect(device.store.hasPendingLocalChanges)
        await device.sync.sync()
        #expect(device.sync.failure == nil)
        let result = try #require(database.snapshot)
        #expect(result.rows["NoteRecord/" + noteID.uuidString] != nil)
        #expect(!result.rows.keys.contains { $0.hasPrefix("MeetingFollowUpRecord/") })
        let tasks = result.rows.keys.filter { $0.hasPrefix("LocalTask/") }
        let previous = baseline.rows.keys.filter { $0.hasPrefix("LocalTask/") }
        #expect(tasks.count == previous.count + (withTask ? 1 : 0))
    }

    @Test func noteOnlyIsAtomicAcrossWindowsAndDoesNotNeedAKeychainOrProvider() async throws {
        let model = try await fixture()
        let other = MeetingFollowUpModel(store: model.store, journal: journal)
        other.open()
        reminders.accessState = .denied
        model.plan.local.decisions = "Option B"
        other.plan.local.decisions = "Duplicate"
        let first = try #require(model.confirm())
        #expect(model.confirm() == nil)
        await first.value
        await other.confirm()?.value
        #expect(other.receipt?.runID == model.receipt?.runID && other.confirm() == nil)
        let receipt = try #require(try model.store.receipt())
        #expect(receipt.completedAt == testNow() && receipt.pending == nil && !receipt.hasBatch)
        #expect(journal.saves == 0 && reminders.createCount == 0 && calendar.writes.isEmpty)
        let reader = ModelContext(model.store.environment.modelContainer)
        let notes = try reader.fetch(FetchDescriptor<NoteRecord>())
        #expect(notes.count == 1 && notes.first?.id == receipt.noteID)
        let text = try #require(notes.first?.text)
        #expect(text.hasSuffix("Option B") && !text.contains("Private subject") && !text.contains("@"))
        #expect(!text.contains("Raw minutes"))
    }

    @Test func localCommitAndContactSurviveRestartAndAccountChangeWithoutResending() async throws {
        let model = try await fixture()
        let environment = model.store.environment
        let person = try #require(environment.friendsStore.addFriend(givenName: "Jo", familyName: "Winter", circle: .friends))
        let follow = model.store.day.adding(days: 3, calendar: testCalendar())
        model.plan.steps = [external, local]
        model.plan.local = .init(decisions: "Internal", friendID: person.id, waiting: [local.id: .init(person: "Jo", day: follow)])
        await model.confirm()?.value
        let receipt = try #require(try model.store.receipt())
        #expect(receipt.pending == nil && receipt.completedAt != nil)
        let task = try #require(receipt.links[local.id])
        #expect(environment.waitingStore.mark(for: task)?.followUp == follow)
        #expect(environment.friendsStore.contacts(of: person.id).count == 1)
        #expect(model.record?.pendingIDs == [external.id] && reminders.createCount == 0)
        let noteID = try #require(receipt.noteID)
        let note = try #require(environment.notes.note(id: noteID))
        note.isLocked = true
        note.text = "Locked secret"
        try environment.modelContainer.mainContext.save()
        let reopened = MeetingFollowUpModel(store: model.store, journal: journal)
        reopened.open()
        #expect(reopened.confirm() == nil && reopened.retryLocal() == nil)
        #expect(reminders.createCount == 0 && reopened.plan.local.decisions.isEmpty)
        let original = reminders.listInfos
        reminders.listInfos = [ListInfo(id: "work", title: "Work", colorHex: nil, kind: .calDAV, sourceID: "replacement")]
        await reopened.send(external)?.value
        #expect(reopened.failed && reminders.createCount == 0)
        reminders.listInfos = original
        let sending = try #require(reopened.send(external))
        #expect(reopened.send(external) == nil)
        await sending.value
        #expect(reopened.send(external) == nil && reminders.createCount == 1)
        #expect(reminders.records.values.first?.notes == "Approved")
        #expect(environment.friendsStore.contacts(of: person.id).count == 1)
        let reader = ModelContext(environment.modelContainer)
        #expect(try reader.fetchCount(FetchDescriptor<LocalTask>()) == 1)
        #expect(try reader.fetchCount(FetchDescriptor<NoteRecord>()) == 1)
        let bytes = try #require(journal.data)
        let encoded = String(decoding: bytes, as: UTF8.self)
        for secret in ["Internal", "private-event", "Locked secret", "Raw minutes", "person@example.invalid"] {
            #expect(!encoded.contains(secret))
        }
        #expect(calendar.writes.isEmpty)
    }

    @Test func failedStageRollsBackEverythingAndRetriesOnlyLocalGroup() async throws {
        let model = try await fixture()
        let environment = model.store.environment
        let person = try #require(environment.friendsStore.addFriend(givenName: "Jo", circle: .friends))
        model.plan.local = .init(decisions: "Internal", friendID: person.id,
                                 waiting: [local.id: .init(person: "Jo", day: model.store.day)])
        model.plan.steps = [local, external]
        person.isPaused = true
        try environment.modelContainer.mainContext.save()
        await model.confirm()?.value
        let reader = ModelContext(environment.modelContainer)
        #expect(try reader.fetchCount(FetchDescriptor<NoteRecord>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<WaitingMark>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<LocalTask>()) == 0)
        #expect(model.receipt?.completedAt == nil && model.receipt?.pending?.decisions == "Internal")
        #expect(model.record?.retryableIDs == [local.id] && model.send(external) == nil)
        person.isPaused = false
        try environment.modelContainer.mainContext.save()
        let retry = MeetingFollowUpModel(store: model.store, journal: journal)
        retry.open()
        await retry.retryLocal()?.value
        #expect(retry.receipt?.completedAt != nil && retry.retryLocal() == nil)
        #expect(environment.friendsStore.contacts(of: person.id).count == 1)
        #expect(retry.record?.pendingIDs == [external.id] && reminders.createCount == 0)
        #expect(try ModelContext(environment.modelContainer).fetchCount(FetchDescriptor<WaitingMark>()) == 1)
    }

    @Test func externalOnlyLostCheckpointRequiresManualMatchAndMissingJournalBlocksRestart() async throws {
        let model = try await fixture()
        model.plan.steps = [external]
        model.plan.local.decisions = "One note"
        await model.confirm()?.value
        #expect(model.receipt?.completedAt != nil && reminders.createCount == 0)
        journal.failAt = journal.saves + 2
        await model.send(external)?.value
        #expect(!model.loaded && model.failed && reminders.createCount == 1)
        model.open()
        #expect(model.record?.outcomes[external.id] == .unconfirmed && model.send(external) == nil)
        await model.refresh(external)?.value
        let candidate = try #require(model.matches.first)
        await model.match(candidate, to: external)?.value
        #expect(model.progress?.needsMatch(external) == false && model.send(external) == nil)
        #expect(reminders.createCount == 1 && reminders.saveCount == 0 && calendar.writes.isEmpty)
        journal.data = nil
        model.open()
        #expect(!model.loaded && model.failed && model.confirm() == nil)
        #expect(try ModelContext(model.store.environment.modelContainer).fetchCount(FetchDescriptor<NoteRecord>()) == 1)
    }

    @Test func lostCalendarAccessOrFailedJournalPreventsCommit() async throws {
        let model = try await fixture()
        model.plan.steps = [external]
        model.plan.local.decisions = "Internal"
        journal.failAt = 1
        await model.confirm()?.value
        #expect(model.failed && model.receipt == nil)
        calendar.calendarAccessState = .denied
        await model.confirm()?.value
        let reader = ModelContext(model.store.environment.modelContainer)
        #expect(try reader.fetchCount(FetchDescriptor<MeetingFollowUpRecord>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<NoteRecord>()) == 0)
        #expect(reminders.createCount == 0 && calendar.writes.isEmpty)
    }
}
