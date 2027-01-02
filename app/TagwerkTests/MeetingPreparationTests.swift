import Foundation
import HealthBridge
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct MeetingPreparationTests {
    private let calendar = FakeCalendarStore()
    private let suite = "MeetingPreparationTests." + UUID().uuidString

    private func preparation(tasks: FakeTaskProvider) async throws -> MeetingPreparation {
        let container = try ModelContainerFactory.make(inMemory: true)
        let access = FakeAccessStore()
        access.accessState = .fullAccess
        let environment = try AppEnvironment(modelContainer: container, notificationCenter: FakeNotificationCenter(),
                                             health: FakeHealthStore(), snapshotWriter: WidgetSnapshotWriter(directory: nil, reload: {}),
                                             reminderStore: access)
        let context = container.mainContext
        let list = TaskListModel(providers: [tasks], now: testNow, calendar: testCalendar())
        await list.reload()
        let plans = PlanStore(context: context)
        let blocks = BlockPlanner(store: calendar, planStore: plans, links: EventLinkStore(context: context),
                                  settings: environment.settings, calendar: testCalendar())
        let model = PlanningModel(taskList: list, calendarStore: calendar, reminderStore: access, planStore: plans,
                                  efforts: RecurringEffortStore(context: context), blocks: blocks, settings: environment.settings,
                                  marks: EventMarkStore(context: context), now: testNow, calendar: testCalendar())
        let defaults = try #require(UserDefaults(suiteName: suite))
        return MeetingPreparation(environment: environment, model: model, defaults: defaults)
    }

    private func meeting(_ offset: TimeInterval = 0, in calendarID: String = "office") -> CalendarEvent {
        let start = testNow().addingTimeInterval(offset)
        let id = CalendarBlockRules.occurrenceID(eventIdentifier: "series", occurrence: start, isRecurring: true)
        var event = CalendarEvent(id: id, externalID: nil, calendarID: calendarID, title: "Review jo@example.invalid",
                                  start: start, end: start.addingTimeInterval(1800), isAllDay: false, url: nil, isBusy: true, version: "1")
        event.isInvitation = true
        event.isEditable = false
        event.isRecurring = true
        event.attendeeNames = ["Jo Winter", "jo@example.invalid"]
        calendar.storedEvents.append(event)
        return event
    }

    @Test func invitationUsesLocalLinksAndOnlyDueConfirmedContactsWithoutProviderWrites() async throws {
        let linked = makeTask("Minutes", source: .local)
        let waiting = makeTask("Order", source: .local)
        let tasks = FakeTaskProvider(source: .local, tasks: [linked, waiting])
        let preparation = try await preparation(tasks: tasks)
        let calls = tasks.openTasksCalls
        let environment = preparation.environment
        let event = meeting()
        #expect(preparation.model.blocks.links.link(eventID: event.id, to: linked.id))
        let friends = environment.friendsStore
        let person = try #require(friends.addFriend(givenName: "Jo", familyName: "Winter", circle: .friends))
        let today = preparation.model.today
        let past = PlanDay(year: 2020, month: 1, day: 1)
        _ = try #require(friends.logContact(friendID: person.id, day: past, kind: .met, note: "First"))
        _ = try #require(friends.logContact(friendID: person.id, day: past.adding(days: 1, calendar: testCalendar()),
                                           kind: .met, note: "Latest"))
        _ = try environment.waitingStore.setMarks(for: [waiting]) { task, _ in
            let draft = WaitingDraft(personName: "Jo Winter", friendID: person.id, note: "Ask", followUp: today)
            return .init(task: task, draft: draft, isGitHubFollowUp: false)
        }
        let result = try #require(preparation.briefing(for: event))
        #expect(result.linked?.id == linked.id)
        #expect(result.waiting.map(\.note) == ["Ask"])
        #expect(result.contacts.map(\.note) == ["Latest"])
        environment.settings.friendCalendarSuggestionsEnabled = false
        #expect(preparation.briefing(for: event)?.contacts.isEmpty == true)
        environment.settings.friendCalendarSuggestionsEnabled = true
        environment.settings.friendsModuleEnabled = false
        #expect(preparation.briefing(for: event)?.waiting.isEmpty == true)
        environment.settings.friendsModuleEnabled = true
        calendar.storedEvents[0].attendeeNames = ["Jo"]
        #expect(preparation.briefing(for: event)?.contacts.isEmpty == true)
        #expect(tasks.openTasksCalls == calls && tasks.createdDrafts.isEmpty && tasks.appliedEdits.isEmpty && tasks.deleted.isEmpty)
        #expect(calendar.writes.isEmpty)
    }

    @Test func offlineProjectUsesOnlyOpenSelectedPlacements() async throws {
        func task(_ title: String, _ projects: [String]) -> TaskItem {
            var item = makeTask(title, source: .github)
            item.statuses = projects.map {
                SubContainerStatus(subContainerID: $0, subContainerName: $0, current: "Open", options: [], isWritable: false)
            }
            return item
        }
        let linked = task("Linked", ["a"])
        let related = task("Related", ["a"])
        let unrelated = task("Other", ["b"])
        let provider = FakeTaskProvider(source: .github, tasks: [linked, related, unrelated])
        provider.offlineSince = testNow()
        let preparation = try await preparation(tasks: provider)
        let calls = provider.openTasksCalls
        let environment = preparation.environment
        environment.settings.remoteModuleEnabled = true
        environment.settings.selectedProjectIDs = ["a"]
        let event = meeting()
        #expect(preparation.model.blocks.links.link(eventID: event.id, to: linked.id))
        _ = try environment.waitingStore.setMarks(for: [related, unrelated]) { item, _ in
            .init(task: item, draft: WaitingDraft(followUp: preparation.model.today), isGitHubFollowUp: false)
        }
        #expect(preparation.briefing(for: event)?.waiting.map(\.id) == [related.id])
        environment.settings.selectedProjectIDs = ["b"]
        #expect(preparation.briefing(for: event)?.linked == nil)
        environment.settings.selectedProjectIDs = ["a"]
        environment.settings.remoteModuleEnabled = false
        #expect(preparation.briefing(for: event)?.waiting.isEmpty == true)
        #expect(provider.openTasksCalls == calls && provider.appliedEdits.isEmpty && provider.createdDrafts.isEmpty)
        #expect(provider.deleted.isEmpty && calendar.writes.isEmpty)
    }

    @Test func regularPlanCalendarEventsResolveScopedIDsButExcludeWorkAndMovementBlocks() async throws {
        let preparation = try await preparation(tasks: FakeTaskProvider(source: .local))
        defer { preparation.defaults.removePersistentDomain(forName: suite) }
        let settings = preparation.environment.settings
        settings.planCalendarID = "plan"
        settings.selectedCalendarIDs = []
        let hit = meeting(in: "plan")
        var live = hit
        live.id = hit.id.replacingOccurrences(of: "series|", with: "series#plan|")
        calendar.storedEvents = [live]
        let note = try #require(preparation.openNote(for: hit))
        #expect(preparation.openNote(for: live)?.id == note.id)
        live.url = TaskLinkURL.make(TaskID(source: .local, rawValue: "work"))
        calendar.storedEvents = [live]
        #expect(preparation.briefing(for: hit) == nil)
        live.url = URL(string: "tagwerk://recovery/walk")
        #expect(!preparation.canPrepare(live))
        #expect(calendar.writes.isEmpty)
    }

    @Test func detachedOccurrenceUsesItsOriginalDateAndStableSeriesOnlyWithinItsCalendar() async throws {
        let preparation = try await preparation(tasks: FakeTaskProvider(source: .local))
        defer { preparation.defaults.removePersistentDomain(forName: suite) }
        func occurrence(_ base: String, _ original: TimeInterval, _ start: TimeInterval, _ calendarID: String) -> CalendarEvent {
            let id = CalendarBlockRules.occurrenceID(eventIdentifier: base, occurrence: testNow().addingTimeInterval(original),
                                                     isRecurring: true)
            var event = CalendarEvent(id: id, externalID: "stable", calendarID: calendarID, title: "Test",
                                      start: testNow().addingTimeInterval(start), end: testNow().addingTimeInterval(start + 600),
                                      isAllDay: false, url: nil, isBusy: true, version: "1")
            event.isDetached = base != "series"
            event.isRecurring = !event.isDetached
            return event
        }
        let original = occurrence("series", -7200, -7200, "office")
        let detached = occurrence("exception", -7200, -3600, "office")
        let next = occurrence("series", 0, 0, "office")
        let copy = occurrence("series", 0, 0, "other")
        calendar.storedEvents = [original, next, copy]
        let first = try #require(preparation.openNote(for: original))
        calendar.storedEvents = [detached, next, copy]
        #expect(preparation.openNote(for: detached)?.id == first.id)
        #expect(preparation.briefing(for: next)?.previous?.id == first.id)
        #expect(preparation.briefing(for: copy)?.previous == nil)
        calendar.storedEvents = [occurrence("exception", -1800, -3600, "office")]
        #expect(preparation.openNote(for: detached) == nil)
    }

    @Test func folderReadFailuresMissingParentsAndStalePrivacyCachesNeverRevealNotes() async throws {
        let preparation = try await preparation(tasks: FakeTaskProvider(source: .local))
        defer { preparation.defaults.removePersistentDomain(forName: suite) }
        let earlier = meeting(-3600)
        let current = meeting()
        let environment = preparation.environment
        let store = environment.notes
        let editor = try #require(preparation.openNote(for: earlier))
        let note = try #require(store.note(id: editor.id))
        var index = MeetingNotes(event: current, store: store, lock: environment.noteLock, defaults: preparation.defaults)
        index.fetchFolders = { _ in throw CocoaError(.fileReadUnknown) }
        #expect(index.previous(before: testNow()) == nil)
        let folder = NoteFolderRecord(name: "Child")
        store.context.insert(folder)
        note.folderID = folder.id
        #expect(store.save())
        #expect(!store.privateFolderIDs().contains(folder.id))
        #expect(preparation.briefing(for: current)?.previous?.id == note.id)
        folder.parentID = UUID()
        #expect(preparation.openNote(for: earlier) == nil)
        let parent = NoteFolderRecord(name: "Private", role: .journal)
        store.context.insert(parent)
        folder.parentID = parent.id
        #expect(preparation.briefing(for: current)?.previous == nil)
        #expect(preparation.openNote(for: earlier) == nil)
    }

    @Test func noteIsReusedAndPreviousNotesRespectScopeTrashAndLocks() async throws {
        let preparation = try await preparation(tasks: FakeTaskProvider(source: .local, tasks: []))
        defer { preparation.defaults.removePersistentDomain(forName: suite) }
        let environment = preparation.environment
        let earlier = meeting(-7200)
        let last = meeting(-3600)
        let current = meeting()
        let other = meeting(3600, in: "other")
        let first = try #require(preparation.openNote(for: earlier))
        let second = try #require(preparation.openNote(for: last))
        let note = try #require(environment.notes.note(id: second.id))
        #expect(first.id != second.id && preparation.openNote(for: last)?.id == second.id)
        #expect(!note.text.contains("@") && !note.text.contains("Jo Winter"))
        #expect(note.text.components(separatedBy: "## ").count == 4)
        #expect(preparation.briefing(for: other)?.previous == nil)
        #expect(preparation.briefing(for: current)?.previous?.id == second.id)
        note.isLocked = true
        #expect(preparation.openNote(for: last) == nil)
        #expect(preparation.briefing(for: current)?.previous?.id == first.id)
        note.isLocked = false
        environment.notes.trash(second.id)
        #expect(preparation.briefing(for: current)?.previous?.id == first.id)
        environment.settings.notesModuleEnabled = false
        #expect(preparation.briefing(for: current)?.previous == nil)
        #expect(preparation.openNote(for: current) == nil)
        environment.settings.notesModuleEnabled = true
        environment.settings.selectedCalendarIDs = []
        #expect(preparation.briefing(for: current) == nil)
        environment.settings.selectedCalendarIDs = nil
        calendar.calendarAccessState = .denied
        #expect(preparation.openNote(for: current) == nil)
        #expect(calendar.writes.isEmpty)
    }
}
