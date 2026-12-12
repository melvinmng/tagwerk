import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The waiting marks follow the task list: completing and reopening, deleting, handing over, tasks that vanish at the source, and the
/// rule that nothing is detached unless a source answered completely and live. The wiring is the one `AppEnvironment` uses.
@MainActor
struct WaitingLifecycleTests {
    final class Clock { var now = testNow() }
    let container: ModelContainer
    let clock = Clock()
    let store: WaitingStore
    let local = FakeTaskProvider(source: .local, tasks: [makeTask("Logo", source: .local), makeTask("Rückruf", source: .local)])
    let reminders = FakeTaskProvider(source: .reminders, tasks: [makeTask("Steuer", source: .reminders)])
    let github: FakeTaskProvider
    let model: TaskListModel
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    static func issue() -> TaskItem {
        var issue = makeTask("Export", source: .github)
        issue.assignees = ["octo"]
        issue.url = URL(string: "https://github.com/beispiel/app/issues/42")
        return issue
    }

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let clock = self.clock
        store = WaitingStore(context: container.mainContext, now: { clock.now }, calendar: testCalendar())
        github = FakeTaskProvider(source: .github, tasks: [Self.issue()])
        github.viewerLogin = "octo"
        model = TaskListModel(providers: [local, reminders, github], now: { clock.now }, calendar: testCalendar())
        WaitingWiring.connect(store: store, taskList: model)
    }

    private func id(_ title: String, _ source: TaskSource) -> TaskID { TaskID(source: source, rawValue: title) }

    private func task(_ title: String, _ source: TaskSource) throws -> TaskItem {
        try #require(model.items.first { $0.id == id(title, source) })
    }

    private func followUp(_ days: Int) -> PlanDay { today.adding(days: days, calendar: testCalendar()) }

    @discardableResult
    private func mark(_ title: String, _ source: TaskSource, person: String = "Anna Weber", followUp days: Int? = 3) throws -> WaitingMarkValue {
        store.set(WaitingDraft(personName: person, note: "Angebot", followUp: days.map(followUp)), for: try task(title, source))
    }

    // MARK: Criterion 2: the source is never written

    @Test func setChangeRemove_neverTouchTheProvider() async throws {
        await model.reload()
        for (title, source) in [("Logo", TaskSource.local), ("Steuer", .reminders), ("Export", .github)] {
            let item = try task(title, source)
            store.set(WaitingDraft(personName: "Anna", followUp: followUp(2)), for: item)
            store.set(WaitingDraft(personName: "Lea", note: "geändert", followUp: followUp(9)), for: item)
            store.setFollowUp(nil, for: item.id)
            store.remove(item.id)
        }
        await model.reload()
        for provider in [local, reminders, github] {
            #expect(provider.appliedEdits.isEmpty && provider.createdDrafts.isEmpty)
            #expect(provider.deleted.isEmpty && provider.comments.isEmpty)
        }
    }

    @Test func set_onOfflineGitHub_succeedsWithoutError() async throws {
        github.offlineSince = testNow()
        await model.reload()
        #expect(model.sourceStates[.github]?.isOffline == true)
        let value = try mark("Export", .github)
        #expect(model.lastError == nil)
        #expect(store.mark(for: id("Export", .github)) == value)
        #expect(model.waitingMarks[id("Export", .github).key]?.personName == "Anna Weber")
        #expect(github.appliedEdits.isEmpty)
    }

    // MARK: Completing

    @Test func complete_removesMark_undoRestoresIt() async throws {
        await model.reload()
        let original = try mark("Logo", .local)
        await model.complete(id("Logo", .local))
        #expect(store.mark(for: id("Logo", .local)) == nil)
        #expect(model.waitingMarks.isEmpty && model.detachedWaitingMarks.isEmpty)
        await model.undoComplete()
        #expect(store.mark(for: id("Logo", .local)) == original)
        #expect(model.waitingMarks[id("Logo", .local).key]?.personName == "Anna Weber")
    }

    @Test func complete_failedWrite_keepsMark() async throws {
        await model.reload()
        let original = try mark("Logo", .local)
        local.applyError = .failed("Nein")
        await model.complete(id("Logo", .local))
        #expect(store.mark(for: id("Logo", .local)) == original)
        #expect(model.items.contains { $0.id == id("Logo", .local) })
        #expect(model.waitingMarks[id("Logo", .local).key] != nil)
    }

    @Test func complete_reloadBetweenWriteAndHook_doesNotLeaveADetachedMark() async throws {
        await model.reload()
        let original = try mark("Logo", .local)
        let gate = Gate()
        model.onCompletedItem = { _, _ in await gate.wait() }
        let completing = Task { await model.complete(id("Logo", .local)) }
        // The write is done, the hooks wait: a live load without the task runs now and detaches the mark.
        await gate.waitUntilEntered()
        await model.reload(only: [.local])
        #expect(store.mark(for: id("Logo", .local))?.isDetached == true)
        gate.open()
        await completing.value
        // The completion hook removes it for good, detached or not.
        #expect(store.mark(for: id("Logo", .local)) == nil)
        #expect(model.detachedWaitingMarks.isEmpty)
        // "Rückgängig" brings back the mark as it was, not detached.
        await model.undoComplete()
        let restored = try #require(store.mark(for: id("Logo", .local)))
        #expect(restored == original && restored.isDetached == false)
        #expect(model.detachedWaitingMarks.isEmpty)
    }

    @Test func delete_removesMark() async throws {
        await model.reload()
        try mark("Rückruf", .local)
        await model.delete(id("Rückruf", .local))
        #expect(store.mark(for: id("Rückruf", .local)) == nil)
        #expect(model.waitingMarks.isEmpty)
        #expect(store.taskReopened(id("Rückruf", .local)) == false)
    }

    // MARK: Criteria 24 and 25 (model part)

    @Test func completedOutside_isDetachedAfterLiveLoad() async throws {
        await model.reload()
        try mark("Steuer", .reminders, person: "Hr. Brandt")
        // Completed in the Reminders app: the next complete, live load no longer lists it.
        reminders.tasks.removeAll()
        #expect(store.mark(for: id("Steuer", .reminders))?.isDetached == false)
        await model.reload()
        let detached = try #require(model.detachedWaitingMarks.first)
        #expect(model.detachedWaitingMarks.count == 1)
        #expect(detached.taskKey == id("Steuer", .reminders).key && detached.title == "Steuer")
        #expect(detached.personName == "Hr. Brandt" && detached.detachedReason == nil)
        #expect(model.waitingMarks.isEmpty)
    }

    @Test func handedOverInTagwerk_keepsMarkWithReason() async throws {
        await model.reload()
        try mark("Export", .github, person: "Mira")
        var saved = try task("Export", .github)
        saved.assignees = ["mira"]
        model.didSave(saved)
        #expect(!model.items.contains { $0.id == id("Export", .github) })
        let value = try #require(store.mark(for: id("Export", .github)))
        #expect(value.isDetached && value.detachedReason == .handedOver && value.detachedDetail == "@mira")
        #expect(value.urlString == "https://github.com/beispiel/app/issues/42")
        #expect(model.detachedWaitingMarks.map(\.taskKey) == [id("Export", .github).key])
        // The next live load still does not list it (the fake source drops it): the reason stays.
        github.tasks.removeAll()
        await model.reload(only: [.github])
        #expect(store.mark(for: id("Export", .github))?.detachedReason == .handedOver)
    }

    @Test func reassigned_clearsDetached() async throws {
        await model.reload()
        try mark("Export", .github)
        var saved = try task("Export", .github)
        saved.assignees = ["mira"]
        model.didSave(saved)
        #expect(store.mark(for: id("Export", .github))?.isDetached == true)
        // The issue is assigned to the user again and comes back with the next load.
        github.tasks = [Self.issue()]
        await model.reload(only: [.github])
        let value = try #require(store.mark(for: id("Export", .github)))
        #expect(value.isDetached == false && value.detachedReason == nil && value.detachedDetail.isEmpty)
        #expect(model.detachedWaitingMarks.isEmpty)
        #expect(model.waitingMarks[id("Export", .github).key] != nil)
    }

    // MARK: Criterion 26: nothing is detached without a complete, live answer

    @Test func offlineCache_failure_noAccess_signOut_detachNothing() async throws {
        await model.reload()
        let marks = [
            try mark("Export", .github), try mark("Steuer", .reminders), try mark("Logo", .local),
        ]
        let githubTask = id("Export", .github), reminderTask = id("Steuer", .reminders), localTask = id("Logo", .local)

        // Only the offline cache answers (the cache does not hold the task).
        github.tasks.removeAll()
        github.offlineSince = testNow()
        await model.reload(only: [.github])
        #expect(model.sourceStates[.github]?.isOffline == true)
        #expect(store.mark(for: githubTask) == marks[0])

        // An error.
        reminders.readError = .failed("Nicht erreichbar")
        await model.reload(only: [.reminders])
        #expect(store.mark(for: reminderTask) == marks[1])

        // No access.
        reminders.readError = .accessDenied
        await model.reload(only: [.reminders])
        #expect(model.sourceStates[.reminders] == .noAccess)
        #expect(store.mark(for: reminderTask) == marks[1])

        // Signed out.
        local.readError = .signedOut
        await model.reload(only: [.local])
        #expect(model.sourceStates[.local] == .signedOut)
        #expect(store.mark(for: localTask) == marks[2])

        // Nothing is shown for a source that is not shown, and nothing was lost.
        #expect(model.detachedWaitingMarks.isEmpty)
        #expect(store.marks().count == 3)

        // The access comes back with a task that is still there: the mark is whole and listed again.
        reminders.readError = nil
        reminders.tasks = [makeTask("Steuer", source: .reminders)]
        await model.reload(only: [.reminders])
        #expect(store.mark(for: reminderTask) == marks[1])
        #expect(model.waitingMarks[reminderTask.key] != nil)
    }

    @Test func sourceNeverLoaded_detachesNothing() async throws {
        await model.reload()
        let marks = [try mark("Steuer", .reminders), try mark("Export", .github)]
        // A new model that has not loaded anything yet, over the same store.
        let clock = self.clock
        let fresh = TaskListModel(providers: [reminders, github], now: { clock.now }, calendar: testCalendar())
        WaitingWiring.connect(store: store, taskList: fresh)
        #expect(fresh.detachedWaitingMarks.isEmpty && fresh.waitingMarks.isEmpty)
        #expect(store.marks().allSatisfy { !$0.isDetached })
        // A load that has not answered yet detaches nothing either.
        let gate = Gate()
        github.gate = gate
        let loading = Task { await fresh.reload(only: [.github]) }
        await waitUntil { github.openTasksCalls >= 2 }
        #expect(store.mark(for: id("Export", .github)) == marks[1])
        gate.open()
        await loading.value
        #expect(store.mark(for: id("Export", .github)) == marks[1])
    }

    @Test func staleLoadAfterCompletion_detachesNothing() async throws {
        await model.reload()
        let original = try mark("Logo", .local)
        let gate = Gate()
        local.gate = gate
        let running = Task { await model.reload(only: [.local]) }
        await waitUntil { local.openTasksCalls == 2 }
        // The completion starts after the load took its snapshot: that snapshot is stale and must not decide anything.
        await model.complete(id("Logo", .local))
        gate.open()
        await running.value
        #expect(store.mark(for: id("Logo", .local)) == nil)
        await model.undoComplete()
        #expect(store.mark(for: id("Logo", .local)) == original)
    }
}
