import CryptoKit
import Foundation
import GitHubKit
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

private enum BeforeSeriesAlias: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        ModelContainerFactory.modelTypes.filter { $0 != Tagwerk.MeetingFollowUpRecord.self } + [MeetingFollowUpRecord.self]
    }

    @Model
    final class MeetingFollowUpRecord {
        @Attribute(.unique) var occurrence: String
        var runID: UUID
        var hasBatch: Bool
        var pending: Data?
        var completedAt: Date?
        var noteID: UUID?
        var localLinks: Data?

        init(occurrence: String, runID: UUID, pending: Data) {
            self.occurrence = occurrence
            self.runID = runID
            self.hasBatch = true
            self.pending = pending
        }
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

    @Test func addingSeriesAliasPreservesPendingReceiptFromPreviousSchema() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "fixture.store")
        let runID = UUID()
        let pending = try JSONEncoder().encode(MeetingFollowUpPlan.LocalDetails(decisions: "Option B", friendID: UUID()))
        try autoreleasepool {
            let schema = Schema(versionedSchema: BeforeSeriesAlias.self)
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let old = try ModelContainer(for: schema, configurations: config)
            old.mainContext.insert(BeforeSeriesAlias.MeetingFollowUpRecord(occurrence: "test", runID: runID, pending: pending))
            try old.mainContext.save()
        }
        let upgraded = try ModelContainerFactory.make(url: url)
        let row = try #require(try upgraded.mainContext.fetch(FetchDescriptor<MeetingFollowUpRecord>()).first)
        #expect(row.occurrence == "test" && row.seriesOccurrence == nil && row.runID == runID)
        #expect(row.hasBatch && row.pending == pending && row.completedAt == nil)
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

    @Test(arguments: [false, true])
    func movedOccurrenceReopensTheOnlyReceipt(upgradeLegacyKey: Bool) async throws {
        let initial = try await fixture()
        let environment = initial.store.environment
        let originalStart = testNow().addingTimeInterval(-7200)
        func open(_ base: String, start: Date) -> MeetingFollowUpModel {
            let id = CalendarBlockRules.occurrenceID(eventIdentifier: base, occurrence: originalStart, isRecurring: true)
            var event = CalendarEvent(id: id, externalID: "stable", calendarID: "office", title: "Test",
                                      start: start, end: start.addingTimeInterval(600), isAllDay: false,
                                      url: nil, isBusy: true, version: "1")
            event.isRecurring = base == "series"
            calendar.storedEvents = [event]
            let store = MeetingFollowUpStore(environment: environment, model: initial.store.model, event: event)
            let model = MeetingFollowUpModel(store: store, journal: journal)
            model.open()
            return model
        }
        let original = open("series", start: originalStart)
        original.plan.local.decisions = "Option B"
        await original.confirm()?.value
        let receipt = try #require(original.receipt)
        #expect(receipt.completedAt != nil)
        if upgradeLegacyKey {
            let context = ModelContext(environment.modelContainer)
            let row = try #require(try context.fetch(FetchDescriptor<MeetingFollowUpRecord>()).first)
            let key = "6:office" + original.store.eventID
            row.occurrence = Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
            try context.save()
        }
        let moved = open("exception", start: testNow().addingTimeInterval(-3600))
        #expect(moved.loaded && moved.receipt?.runID == receipt.runID)
        #expect(moved.receipt?.noteID == receipt.noteID && moved.confirm() == nil && moved.retryLocal() == nil)
        let reader = ModelContext(environment.modelContainer)
        #expect(try reader.fetchCount(FetchDescriptor<MeetingFollowUpRecord>()) == 1)
        #expect(try reader.fetchCount(FetchDescriptor<NoteRecord>()) == 1)
        #expect(calendar.writes.isEmpty)
    }

    @Test(arguments: ["series", "series#office"])
    func detachedOccurrenceMigratesHashOnlyReceiptUsingRegularSibling(base: String) async throws {
        let initial = try await fixture()
        let environment = initial.store.environment
        let date = testNow().addingTimeInterval(-7200)
        func event(_ identifier: String, date: Date, detached: Bool = false) -> CalendarEvent {
            let id = CalendarBlockRules.occurrenceID(eventIdentifier: identifier, occurrence: date, isRecurring: true)
            let start = detached ? date.addingTimeInterval(3600) : date
            var event = CalendarEvent(id: id, externalID: "stable", calendarID: "office", title: "Test", start: start,
                                      end: start.addingTimeInterval(600), isAllDay: false, url: nil, isBusy: true, version: "1")
            event.isRecurring = !detached
            event.isDetached = detached
            return event
        }
        let context = ModelContext(environment.modelContainer)
        let key = "6:office" + event(base, date: date).id
        let digest = Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
        let runID = UUID()
        let row = MeetingFollowUpRecord(occurrence: digest, runID: runID, hasBatch: false)
        row.completedAt = testNow()
        row.localLinks = try JSONEncoder().encode([UUID: TaskID]())
        context.insert(row)
        try context.save()

        let moved = event("exception", date: date, detached: true)
        let store = MeetingFollowUpStore(environment: environment, model: initial.store.model, event: moved)
        let model = MeetingFollowUpModel(store: store, journal: journal)
        let next = date.addingTimeInterval(7 * 86_400)
        let sibling = event("series", date: next)
        var copy = sibling
        copy.calendarID = "elsewhere"
        calendar.storedEvents = [moved, copy]
        model.open()
        #expect(!model.loaded && model.failed && model.receipt == nil && model.confirm() == nil)
        calendar.storedEvents = [moved, event("series", date: date)]
        model.open()
        #expect(!model.loaded && model.receipt == nil && model.confirm() == nil)
        calendar.storedEvents = [moved, sibling, event("different", date: next)]
        model.open()
        #expect(!model.loaded && model.receipt == nil && model.confirm() == nil)
        calendar.storedEvents = [moved, sibling]
        model.open()
        #expect(model.loaded && model.receipt?.runID == runID && model.confirm() == nil)
        calendar.storedEvents = [moved]
        model.open()
        #expect(model.loaded && model.receipt?.runID == runID)
        #expect(try ModelContext(environment.modelContainer).fetchCount(FetchDescriptor<MeetingFollowUpRecord>()) == 1)
        #expect(calendar.writes.isEmpty)

        // A second receipt under the previous external key makes even a cached result unsafe.
        let conflict = MeetingFollowUpRecord(occurrence: store.occurrence, runID: UUID(), hasBatch: false)
        conflict.completedAt = testNow()
        conflict.localLinks = row.localLinks
        context.insert(conflict)
        try context.save()
        model.open()
        #expect(model.failed && !model.loaded && model.receipt == nil && model.confirm() == nil)
    }

    @Test(arguments: [false, true])
    func lateSeriesIdentifierUpgradesLocalReceiptAndSurvivesAnotherMove(legacyLocal: Bool) async throws {
        let initial = try await fixture()
        let environment = initial.store.environment
        func open(_ id: String, externalID: String?) -> MeetingFollowUpModel {
            let start = testNow().addingTimeInterval(-3600)
            let event = CalendarEvent(id: id, externalID: externalID, calendarID: "office", title: "Test",
                                      start: start, end: testNow(), isAllDay: false, url: nil, isBusy: true, version: "1")
            calendar.storedEvents = [event]
            let store = MeetingFollowUpStore(environment: environment, model: initial.store.model, event: event)
            let model = MeetingFollowUpModel(store: store, journal: journal)
            model.open()
            return model
        }
        let original = open("series|100", externalID: nil)
        original.plan.local.decisions = "Option B"
        await original.confirm()?.value
        let receipt = try #require(original.receipt)
        if legacyLocal {
            let context = ModelContext(environment.modelContainer)
            let row = try #require(try context.fetch(FetchDescriptor<MeetingFollowUpRecord>()).first)
            row.seriesOccurrence = nil
            try context.save()
        }
        let updated = open("series#office|100", externalID: "stable")
        #expect(updated.loaded && updated.receipt?.runID == receipt.runID && updated.confirm() == nil)
        let conflicting = open("series|100", externalID: "different")
        #expect(!conflicting.loaded && conflicting.receipt == nil && conflicting.confirm() == nil)
        let moved = open("exception|100", externalID: "stable")
        #expect(moved.receipt?.noteID == receipt.noteID && moved.confirm() == nil)
        let offline = open("exception|100", externalID: nil)
        #expect(offline.receipt?.runID == receipt.runID && offline.confirm() == nil)
        let context = ModelContext(environment.modelContainer)
        #expect(try context.fetchCount(FetchDescriptor<MeetingFollowUpRecord>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<NoteRecord>()) == 1)
    }

    @Test func unsupportedGitHubDueDateDoesNotClaimTheMeeting() async throws {
        let model = try await fixture()
        let catalog = GitHubCatalog(repositories: ["team/demo"], projects: [
            ProjectInfo(id: "board", number: 1, title: "Board", fields: [])
        ], fetchedAt: .now)
        SwiftDataGitHubCatalogStore(context: model.store.environment.modelContainer.mainContext).store(catalog)
        #expect(model.store.environment.gitHub.storedCatalog == catalog)
        let step = ConfirmedTaskBatch.Step(id: UUID(), target: .github(login: "demo", repository: "team/demo", projectIDs: ["board"]),
                                           title: "Review", due: DueDate(year: 2027, month: 3, day: 1), sourceAccountID: "node-1")
        model.plan.steps = [step]
        model.plan.local.decisions = "Option B"
        await model.confirm()?.value
        #expect(model.failed && model.receipt == nil && journal.saves == 0)
        let reader = ModelContext(model.store.environment.modelContainer)
        #expect(try reader.fetchCount(FetchDescriptor<MeetingFollowUpRecord>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<NoteRecord>()) == 0)
        model.plan.steps[0].due = nil
        await model.confirm()?.value
        #expect(model.receipt?.completedAt != nil && model.record?.pendingIDs == [step.id])
    }

    @Test func namesakesUseTheirCircleAndOnlyTheChosenIDReceivesTheMeeting() async throws {
        let model = try await fixture()
        let store = model.store.environment.friendsStore
        let first = try #require(store.addFriend(givenName: "Jo", familyName: "Winter", circle: .close))
        let second = try #require(store.addFriend(givenName: "Jo", familyName: "Winter", circle: .friends))
        let contacts = model.store.contacts
        #expect(contacts.label(for: first.id) == "Jo Winter · " + FriendText.circleName(.close))
        #expect(contacts.label(for: second.id) == "Jo Winter · " + FriendText.circleName(.friends))
        model.plan.local.friendID = second.id
        await model.confirm()?.value
        #expect(model.receipt?.completedAt != nil && model.confirm() == nil)
        #expect(store.contacts(of: first.id).isEmpty && store.contacts(of: second.id).count == 1)
        #expect(journal.saves == 0 && calendar.writes.isEmpty)
    }

    @Test func newlyAmbiguousContactPreventsAStaleApproval() async throws {
        let model = try await fixture()
        let store = model.store.environment.friendsStore
        let first = try #require(store.addFriend(givenName: "Jo", familyName: "Winter", circle: .friends))
        model.plan.local.friendID = first.id
        let second = try #require(store.addFriend(givenName: "Jo", familyName: "Winter", circle: .friends))
        #expect(model.store.contacts.hasAmbiguity && model.store.contacts.choices.isEmpty)
        await model.confirm()?.value
        #expect(model.failed && model.receipt == nil)
        #expect(store.contacts(of: first.id).isEmpty && store.contacts(of: second.id).isEmpty)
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

    @Test(arguments: [false, true])
    func failedStageRollsBackEverythingAndRetriesOnlyLocalGroup(lostCheckpoint: Bool) async throws {
        let model = try await fixture()
        let environment = model.store.environment
        let person = try #require(environment.friendsStore.addFriend(givenName: "Jo", circle: .friends))
        model.plan.local = .init(decisions: "Internal", friendID: person.id,
                                 waiting: [local.id: .init(person: "Jo", day: model.store.day)])
        model.plan.steps = [local, external]
        person.isPaused = true
        try environment.modelContainer.mainContext.save()
        let runID = model.plan.id
        if lostCheckpoint { journal.failAt = 3 }
        await model.confirm()?.value
        let reader = ModelContext(environment.modelContainer)
        #expect(try reader.fetchCount(FetchDescriptor<NoteRecord>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<WaitingMark>()) == 0)
        #expect(try reader.fetchCount(FetchDescriptor<LocalTask>()) == 0)
        #expect(model.receipt?.completedAt == nil && model.receipt?.pending?.decisions == "Internal")
        if lostCheckpoint {
            #expect(!model.loaded && model.failed && model.retryLocal() == nil)
            #expect(try journal.load(runID)?.outcomes[local.id] == .unconfirmed)
        }
        #expect(model.send(external) == nil)
        #expect(!model.store.isMissingContact(person.id) && model.clearMissingContact(person.id) == nil)
        person.isPaused = false
        try environment.modelContainer.mainContext.save()
        let retry = MeetingFollowUpModel(store: model.store, journal: journal)
        retry.open()
        #expect(retry.loaded && retry.confirm() == nil && retry.send(external) == nil)
        #expect(retry.record?.retryableIDs == [local.id])
        #expect(try reader.fetchCount(FetchDescriptor<LocalTask>()) == 0)
        let operation = try #require(retry.retryLocal())
        #expect(retry.retryLocal() == nil)
        await operation.value
        #expect(retry.receipt?.completedAt != nil && retry.retryLocal() == nil)
        #expect(environment.friendsStore.contacts(of: person.id).count == 1)
        #expect(retry.record?.pendingIDs == [external.id] && reminders.createCount == 0)
        let saved = ModelContext(environment.modelContainer)
        #expect(try saved.fetchCount(FetchDescriptor<WaitingMark>()) == 1)
        #expect(try saved.fetchCount(FetchDescriptor<NoteRecord>()) == 1)
        #expect(try saved.fetchCount(FetchDescriptor<LocalTask>()) == 1)
    }

    @Test(arguments: [false, true])
    func deletedContactRequiresReviewBeforeRetry(interruptedWithReservation: Bool) async throws {
        let model = try await fixture()
        let environment = model.store.environment
        let people = environment.friendsStore
        let id = try #require(people.addFriend(givenName: "Jo", circle: .friends)?.id)
        model.plan.steps = [local, external]
        model.plan.local = .init(decisions: "Internal", friendID: id,
                                 waiting: [local.id: .init(person: "Jo", day: model.store.day)])
        let runID = model.plan.id
        let approved = try #require(try model.store.confirm(model.plan, journal: journal))
        if interruptedWithReservation {
            var intent = approved
            intent.reservations[local.id] = .init(id: UUID(), date: testNow())
            intent.outcomes[local.id] = .unconfirmed
            try journal.replace(intent, expecting: approved)
        }
        people.deleteFriend(id)
        let replacement = try #require(people.addFriend(givenName: "Jo", circle: .friends))
        let retry = MeetingFollowUpModel(store: model.store, journal: journal)
        retry.open()
        #expect(retry.receipt?.pending?.friendID == id)
        #expect(retry.retryLocal() == nil && retry.send(external) == nil)
        #expect(retry.receipt?.runID == runID && retry.confirm() == nil)
        #expect(retry.clearMissingContact(replacement.id) == nil)
        let stale = MeetingFollowUpModel(store: model.store, journal: journal)
        stale.open()
        let saves = journal.saves
        let clear = try #require(retry.clearMissingContact(id))
        #expect(retry.clearMissingContact(id) == nil && retry.retryLocal() == nil)
        await clear.value
        let pending = try #require(retry.receipt?.pending)
        #expect(pending.friendID == nil && pending.decisions == "Internal" && pending.waiting == model.plan.local.waiting)
        #expect(retry.receipt?.runID == runID && retry.send(external) == nil && journal.saves == saves)
        let reader = ModelContext(environment.modelContainer)
        #expect(try reader.fetchCount(FetchDescriptor<LocalTask>()) == 0)
        let reopened = MeetingFollowUpModel(store: model.store, journal: journal)
        reopened.open()
        let finish = try #require(reopened.retryLocal())
        #expect(reopened.retryLocal() == nil)
        await finish.value
        await stale.clearMissingContact(id)?.value
        #expect(stale.failed && stale.receipt?.completedAt != nil)
        #expect(reopened.receipt?.runID == runID && reopened.receipt?.links.count == 1)
        #expect(reopened.confirm() == nil && reopened.retryLocal() == nil && reopened.clearMissingContact(id) == nil)
        #expect(reopened.record?.pendingIDs == [external.id] && reminders.createCount == 0)
        #expect(people.contacts(of: replacement.id).isEmpty)
        let saved = ModelContext(environment.modelContainer)
        #expect(try saved.fetchCount(FetchDescriptor<MeetingFollowUpRecord>()) == 1)
        #expect(try saved.fetchCount(FetchDescriptor<LocalTask>()) == 1)
        #expect(try saved.fetchCount(FetchDescriptor<NoteRecord>()) == 1)
        #expect(try saved.fetchCount(FetchDescriptor<WaitingMark>()) == 1)
        #expect(try saved.fetchCount(FetchDescriptor<FriendContactRecord>()) == 0)
        await reopened.send(external)?.value
        #expect(reminders.createCount == 1 && reopened.send(external) == nil && calendar.writes.isEmpty)
    }

    @Test func completedReceiptPreventsRecreationAfterLostCheckpointAndIndependentDeletion() async throws {
        let model = try await fixture()
        model.plan.steps = [local, external]
        model.plan.local.decisions = "Option B"
        journal.failAt = 3
        await model.confirm()?.value
        #expect(!model.loaded && model.failed)
        let context = ModelContext(model.store.environment.modelContainer)
        let task = try #require(try context.fetch(FetchDescriptor<LocalTask>()).first)
        context.delete(task)
        try context.save()
        let reopened = MeetingFollowUpModel(store: model.store, journal: journal)
        reopened.open()
        #expect(reopened.loaded && reopened.receipt?.completedAt != nil)
        #expect(reopened.record?.outcomes[local.id] == .unconfirmed)
        #expect(reopened.retryLocal() == nil && reopened.confirm() == nil && reopened.send(external) == nil)
        #expect(try context.fetchCount(FetchDescriptor<NoteRecord>()) == 1)
        #expect(reminders.createCount == 0)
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
