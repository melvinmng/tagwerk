import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The waiting store (set, change, remove, life cycle, reconcile) on an in-memory container. All names are invented.
@MainActor
struct WaitingStoreTests {
    final class Clock { var now = testNow() }
    let container: ModelContainer
    let clock = Clock()
    let store: WaitingStore
    let calendar = testCalendar()
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let clock = self.clock
        store = WaitingStore(context: container.mainContext, now: { clock.now }, calendar: testCalendar())
    }

    private func later(_ days: Int) -> PlanDay { today.adding(days: days, calendar: calendar) }

    private func task(_ title: String, source: TaskSource = .local, container name: String = "Lokal", url: URL? = nil,
                      assignees: [String]? = nil) -> TaskItem {
        var item = makeTask(title, source: source)
        item.container = TaskContainer(id: name, name: name, colorHex: nil)
        item.url = url
        item.assignees = assignees
        return item
    }

    private func recordCount() throws -> Int {
        try container.mainContext.fetchCount(FetchDescriptor<WaitingMark>())
    }

    // MARK: Setting

    @Test func jiraDependencyDisplaysNamesWithoutStoringThemOrReplacingAManualMark() throws {
        var item = task("Freigabe", source: .jira, assignees: ["opaque-id"])
        item.assigneeNames = ["opaque-id": "Kim"]
        item.blockerLogins = ["Alex"]
        item.openBlockerReferences = ["APP-17"]
        let model = TaskListModel(providers: [], now: testNow, calendar: calendar)
        store.syncRemoteFollowUps([item], defaultDays: 2, people: model.blockerPeople(for:))
        let followUp = try #require(store.mark(for: item.id))
        #expect(followUp.isGitHubFollowUp && followUp.personName == "APP-17")
        #expect(model.blockerPeople(for: item) == "Alex")
        store.taskUnlisted(item, reason: .handedOver)
        #expect(store.mark(for: item.id)?.detachedDetail.isEmpty == true)
        store.set(WaitingDraft(personName: "Chris", note: "Nachfragen"), for: item)
        item.blockerLogins = nil
        store.syncRemoteFollowUps([item], defaultDays: 2, people: model.blockerPeople(for:))
        #expect(store.mark(for: item.id)?.personName == "Chris")
        #expect(try recordCount() == 1)
    }

    @Test func set_createsMarkWithSnapshot() throws {
        let item = task("Angebot prüfen", source: .github, container: "beispiel/app",
                        url: URL(string: "https://github.com/beispiel/app/issues/7"))
        let friendID = UUID()
        let value = store.set(WaitingDraft(personName: "Anna Weber", friendID: friendID, note: "Neues Angebot",
                                           followUp: later(3)), for: item)
        #expect(value.taskKey == item.id.key)
        #expect(value.personName == "Anna Weber" && value.friendID == friendID && value.note == "Neues Angebot")
        #expect(value.followUp == later(3))
        #expect(value.title == "Angebot prüfen" && value.containerName == "beispiel/app")
        #expect(value.urlString == "https://github.com/beispiel/app/issues/7")
        #expect(value.createdAt == clock.now && value.updatedAt == clock.now)
        #expect(value.detachedSince == nil && value.isDetached == false)
        #expect(value.info == WaitingInfo(personName: "Anna Weber", note: "Neues Angebot", followUp: later(3), since: today))
        #expect(store.mark(for: item.id) == value)
    }

    @Test func set_twice_updatesTheSameRecord() throws {
        let item = task("Rückruf")
        let first = store.set(WaitingDraft(personName: "Hr. Brandt", followUp: later(2)), for: item)
        clock.now = clock.now.addingTimeInterval(3600)
        let second = store.set(WaitingDraft(personName: "Lea", note: "Zusage", followUp: later(7)), for: item)
        #expect(try recordCount() == 1)
        #expect(store.marks().count == 1)
        #expect(second.createdAt == first.createdAt)
        #expect(second.updatedAt == clock.now && second.updatedAt > first.updatedAt)
        #expect(second.personName == "Lea" && second.note == "Zusage" && second.followUp == later(7))
    }

    @Test func set_trimsPersonAndNote() {
        let value = store.set(WaitingDraft(personName: "  Anna Weber \n", note: "\n Angebot  "), for: task("Aufgabe"))
        #expect(value.personName == "Anna Weber" && value.note == "Angebot")
    }

    @Test func set_withoutPersonDateAndNote_isAllowed() throws {
        let value = store.set(WaitingDraft(), for: task("Aufgabe"))
        #expect(value.personName.isEmpty && value.note.isEmpty && value.followUp == nil && value.friendID == nil)
        #expect(try recordCount() == 1)
    }

    @Test func set_clearsADetachedState() {
        let item = task("Aufgabe", source: .github)
        store.set(WaitingDraft(), for: item)
        store.taskUnlisted(item, reason: .handedOver)
        #expect(store.mark(for: item.id)?.isDetached == true)
        let value = store.set(WaitingDraft(personName: "Mira"), for: item)
        #expect(value.detachedSince == nil && value.detachedReason == nil && value.detachedDetail.isEmpty)
    }

    @Test func setFollowUp_changesOnlyTheDay() throws {
        let item = task("Aufgabe")
        let original = store.set(WaitingDraft(personName: "Lea", friendID: UUID(), note: "Antwort", followUp: later(3)), for: item)
        clock.now = clock.now.addingTimeInterval(60)
        store.setFollowUp(later(10), for: item.id)
        let changed = try #require(store.mark(for: item.id))
        #expect(changed.followUp == later(10))
        #expect(changed.personName == original.personName && changed.friendID == original.friendID && changed.note == original.note)
        #expect(changed.createdAt == original.createdAt && changed.updatedAt == clock.now)
        store.setFollowUp(nil, for: item.id)
        #expect(store.mark(for: item.id)?.followUp == nil)
        // An unknown task is ignored.
        store.setFollowUp(later(1), for: TaskID(source: .local, rawValue: "unknown"))
        #expect(try recordCount() == 1)
    }

    // MARK: Removing and restoring

    @Test func remove_returnsValue_andRestoreBringsEveryFieldBack() throws {
        let item = task("Aufgabe", source: .github, url: URL(string: "https://github.com/beispiel/app/issues/9"))
        let friendID = UUID()
        let original = store.set(WaitingDraft(personName: "Mira", friendID: friendID, note: "Entwurf", followUp: later(4)), for: item)
        clock.now = clock.now.addingTimeInterval(86_400 * 2)
        let removed = try #require(store.remove(item.id))
        #expect(removed == original)
        #expect(store.mark(for: item.id) == nil)
        #expect(try recordCount() == 0)
        #expect(store.remove(item.id) == nil)
        store.restore(removed)
        let restored = try #require(store.mark(for: item.id))
        #expect(restored == original)
        #expect(restored.createdAt == original.createdAt && restored.friendID == friendID)
        #expect(try recordCount() == 1)
    }

    @Test func restore_overAnExistingMark_replacesItsFields() throws {
        let item = task("Aufgabe")
        let original = store.set(WaitingDraft(personName: "Mira", followUp: later(4)), for: item)
        store.set(WaitingDraft(personName: "Lea", note: "neu"), for: item)
        store.restore(original)
        #expect(store.mark(for: item.id) == original)
        #expect(try recordCount() == 1)
    }

    // MARK: Life cycle

    @Test func taskCompleted_thenReopened_restoresMark() throws {
        let item = task("Aufgabe")
        let original = store.set(WaitingDraft(personName: "Lea", note: "Zusage", followUp: later(2)), for: item)
        store.taskCompleted(item.id)
        #expect(store.mark(for: item.id) == nil)
        clock.now = clock.now.addingTimeInterval(600)
        #expect(store.taskReopened(item.id))
        #expect(store.mark(for: item.id) == original)
    }

    @Test func taskReopened_afterLifetime_restoresNothing() {
        let item = task("Aufgabe")
        store.set(WaitingDraft(personName: "Lea"), for: item)
        store.taskCompleted(item.id)
        clock.now = clock.now.addingTimeInterval(3601)
        #expect(store.taskReopened(item.id) == false)
        #expect(store.mark(for: item.id) == nil)
    }

    @Test func taskReopened_withoutADroppedMark_restoresNothing() {
        #expect(store.taskReopened(TaskID(source: .local, rawValue: "never-marked")) == false)
    }

    @Test func taskReopened_doesNotOverwriteANewerMark() {
        let item = task("Aufgabe")
        store.set(WaitingDraft(personName: "Lea"), for: item)
        store.taskCompleted(item.id)
        let newer = store.set(WaitingDraft(personName: "Mira"), for: item)
        #expect(store.taskReopened(item.id) == false)
        #expect(store.mark(for: item.id) == newer)
    }

    @Test func taskReopened_usesTheValueOnlyOnce() {
        let item = task("Aufgabe")
        store.set(WaitingDraft(personName: "Lea"), for: item)
        store.taskCompleted(item.id)
        #expect(store.taskReopened(item.id))
        store.remove(item.id)
        #expect(store.taskReopened(item.id) == false)
    }

    @Test func taskCompleted_keepsAtMostFiftyDroppedMarks() {
        var items: [TaskItem] = []
        for index in 0..<51 {
            let item = task("Aufgabe \(index)")
            items.append(item)
            store.set(WaitingDraft(), for: item)
            store.taskCompleted(item.id)
        }
        #expect(store.taskReopened(items[0].id) == false)
        #expect(store.taskReopened(items[1].id))
        #expect(store.taskReopened(items[50].id))
    }

    @Test func taskDeleted_removesWithoutDropped() throws {
        let item = task("Aufgabe")
        store.set(WaitingDraft(personName: "Lea"), for: item)
        store.taskDeleted(item.id)
        #expect(try recordCount() == 0)
        #expect(store.taskReopened(item.id) == false)
    }

    @Test func taskUnlisted_storesReasonDetailAndSnapshot() throws {
        var item = task("Logo abstimmen", source: .github, container: "beispiel/app",
                        url: URL(string: "https://github.com/beispiel/app/issues/12"), assignees: ["mira"])
        store.set(WaitingDraft(personName: "Mira", followUp: later(3)), for: item)
        item.title = "Logo abstimmen (final)"
        store.taskUnlisted(item, reason: .handedOver)
        let value = try #require(store.mark(for: item.id))
        #expect(value.detachedSince == clock.now)
        #expect(value.detachedReason == .handedOver && value.detachedDetail == "@mira")
        #expect(value.title == "Logo abstimmen (final)" && value.urlString == "https://github.com/beispiel/app/issues/12")
        #expect(value.followUp == later(3) && value.personName == "Mira")
    }

    @Test func taskUnlisted_noProjectAndDoneInSelection_storeTheirReason() throws {
        let first = task("Ohne Projekt", source: .github, assignees: ["me", "jonas-k"])
        let second = task("In Auswahl erledigt", source: .github)
        store.set(WaitingDraft(), for: first)
        store.set(WaitingDraft(), for: second)
        store.taskUnlisted(first, reason: .noProject(others: ["jonas-k"]))
        store.taskUnlisted(second, reason: .doneInSelection(doneIn: ["Board A"], openIn: ["Board B"]))
        #expect(store.mark(for: first.id)?.detachedReason == .noProject && store.mark(for: first.id)?.detachedDetail == "@jonas-k")
        #expect(store.mark(for: second.id)?.detachedReason == .doneInSelection && store.mark(for: second.id)?.detachedDetail.isEmpty == true)
    }

    @Test func taskUnlisted_withoutAMark_doesNothing() throws {
        store.taskUnlisted(task("Aufgabe", source: .github), reason: .handedOver)
        #expect(try recordCount() == 0)
    }

    // MARK: Reconcile

    @Test func reconcile_missingTask_setsDetachedSinceOnce() throws {
        let item = task("Verschwunden", source: .reminders, container: "Privat")
        store.set(WaitingDraft(personName: "Hr. Brandt"), for: item)
        store.reconcile(source: .reminders, liveItems: [])
        let first = try #require(store.mark(for: item.id))
        #expect(first.detachedSince == clock.now && first.detachedReason == nil && first.detachedDetail.isEmpty)
        clock.now = clock.now.addingTimeInterval(86_400)
        store.reconcile(source: .reminders, liveItems: [])
        #expect(store.mark(for: item.id)?.detachedSince == first.detachedSince)
    }

    @Test func reconcile_keepsAKnownReason() throws {
        let item = task("Vergeben", source: .github, assignees: ["mira"])
        store.set(WaitingDraft(), for: item)
        store.taskUnlisted(item, reason: .handedOver)
        clock.now = clock.now.addingTimeInterval(86_400)
        store.reconcile(source: .github, liveItems: [])
        let value = try #require(store.mark(for: item.id))
        #expect(value.detachedReason == .handedOver && value.detachedDetail == "@mira")
        #expect(value.detachedSince == testNow())
    }

    @Test func reconcile_presentTask_clearsDetachedAndRefreshesSnapshot() throws {
        let item = task("Alt", source: .github, container: "alt/liste")
        store.set(WaitingDraft(personName: "Mira"), for: item)
        store.taskUnlisted(item, reason: .handedOver)
        var live = task("Neu", source: .github, container: "neu/liste", url: URL(string: "https://github.com/neu/liste/issues/1"))
        live = TaskItem(id: item.id, title: live.title, notes: nil, due: nil, priority: nil, estimateMinutes: nil, isCompleted: false,
                        container: live.container, url: live.url, version: "2", editableFields: [])
        let updatedAt = try #require(store.mark(for: item.id)).updatedAt
        store.reconcile(source: .github, liveItems: [live])
        let value = try #require(store.mark(for: item.id))
        #expect(value.detachedSince == nil && value.detachedReason == nil && value.detachedDetail.isEmpty)
        #expect(value.title == "Neu" && value.containerName == "neu/liste" && value.urlString == "https://github.com/neu/liste/issues/1")
        #expect(value.personName == "Mira" && value.updatedAt == updatedAt)
    }

    @Test func reconcile_unchangedSnapshot_doesNotBumpTheRevision() {
        let item = task("Aufgabe", source: .reminders)
        store.set(WaitingDraft(), for: item)
        let revision = store.revision
        store.reconcile(source: .reminders, liveItems: [item])
        #expect(store.revision == revision)
    }

    @Test func reconcile_leavesOtherSourcesAlone() throws {
        let reminder = task("Erinnerung", source: .reminders)
        let issue = task("Issue", source: .github)
        let local = task("Lokal", source: .local)
        for item in [reminder, issue, local] { store.set(WaitingDraft(), for: item) }
        store.reconcile(source: .reminders, liveItems: [])
        #expect(store.mark(for: reminder.id)?.isDetached == true)
        #expect(store.mark(for: issue.id)?.isDetached == false)
        #expect(store.mark(for: local.id)?.isDetached == false)
    }

    // MARK: Names

    @Test func recentPersonNames_newestFirstWithoutDuplicates() {
        func mark(_ name: String, _ title: String, minutes: Int) {
            clock.now = testNow().addingTimeInterval(TimeInterval(minutes * 60))
            store.set(WaitingDraft(personName: name), for: task(title))
        }
        mark("Anna Weber", "A", minutes: 1)
        mark("Hr. Brandt", "B", minutes: 2)
        mark("", "C", minutes: 3)
        mark("anna weber", "D", minutes: 4)
        mark("Lea", "E", minutes: 5)
        #expect(store.recentPersonNames(limit: 10) == ["Lea", "anna weber", "Hr. Brandt"])
        #expect(store.recentPersonNames(limit: 2) == ["Lea", "anna weber"])
    }

    @Test func deleteAll_removesEveryMark() throws {
        store.set(WaitingDraft(), for: task("A"))
        store.set(WaitingDraft(), for: task("B"))
        store.deleteAll()
        #expect(try recordCount() == 0 && store.marks().isEmpty)
    }

    // MARK: Schema and settings

    @Test func schema_containsWaitingMark() {
        #expect(Set(ModelContainerFactory.schema.entities.map(\.name)).contains("WaitingMark"))
    }

    @Test func settings_defaults_collapsed_notificationOn_threeDays() throws {
        let settings = try AppSettings.current(in: container.mainContext)
        #expect(settings.waitingSectionExpanded == false)
        #expect(settings.waitingFollowUpNotifications)
        #expect(settings.waitingDefaultFollowUpDays == 3 && settings.waitingDefaultDays == 3)
    }

    @Test func settings_defaultDays_areClamped() throws {
        let settings = try AppSettings.current(in: container.mainContext)
        settings.waitingDefaultFollowUpDays = 99
        #expect(settings.waitingDefaultDays == 30)
        settings.waitingDefaultFollowUpDays = -4
        #expect(settings.waitingDefaultDays == 0)
        settings.waitingDefaultFollowUpDays = 14
        #expect(settings.waitingDefaultDays == 14)
    }
}

extension WaitingStore {
    /// Seed a single fixture through the same transaction used for a selection.
    @discardableResult
    func set(_ draft: WaitingDraft, for task: TaskItem, isGitHubFollowUp: Bool = false) -> WaitingMarkValue {
        do {
            let saved = try setMarks(for: [task]) { item, _ in
                Update(task: item, draft: draft, isGitHubFollowUp: isGitHubFollowUp)
            }
            return saved[0].written
        } catch {
            preconditionFailure("Could not seed waiting mark: \(error)")
        }
    }
}
