import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The derived view of the task list that leaves out resting tasks, and the hooks the waiting marks follow the list with.
@MainActor
struct TaskListModelWaitingTests {
    final class Clock { var now = testNow() }
    let clock = Clock()
    let calendar = testCalendar()
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    private func later(_ days: Int) -> PlanDay { today.adding(days: days, calendar: calendar) }

    private func due(_ days: Int) -> DueDate {
        let day = later(days)
        return DueDate(year: day.year, month: day.month, day: day.day)
    }

    private func mark(_ task: TaskItem, followUp: PlanDay? = nil, person: String = "Anna Weber", detachedSince: Date? = nil,
                      reason: WaitingDetachedReason? = nil) -> WaitingMarkValue {
        WaitingMarkValue(taskKey: task.id.key, personName: person, friendID: nil, note: "Geheime Notiz", followUp: followUp,
                         createdAt: testNow(), updatedAt: testNow(), title: task.title, containerName: "Liste", urlString: nil,
                         detachedSince: detachedSince, detachedReason: reason, detachedDetail: "", since: today)
    }

    private func makeModel(_ providers: [FakeTaskProvider]) -> TaskListModel {
        let clock = self.clock
        return TaskListModel(providers: providers, now: { clock.now }, calendar: testCalendar())
    }

    @Test func githubWaitingBadgeUsesOnlyBlockersAndFollowsLocalLinks() throws {
        var item = makeTask("A", source: .github)
        item.assignees = ["owner"]
        item.blockerLogins = ["alex", "other", "sam"]
        let model = makeModel([])
        let id = UUID().uuidString
        model.blockerContact = { $0 == "sam" ? nil : (id, "Alex Weber") }
        let badge = try #require(model.waitingBadge(for: item))
        #expect(badge.text == WaitingText.waitingLabel(person: "Alex Weber, @sam"))
        #expect(badge.spoken == badge.text)
        model.blockerContact = { _ in nil }
        #expect(model.waitingBadge(for: item)?.text.contains("@alex") == true)
        item.blockerLogins = []
        #expect(model.waitingBadge(for: item)?.text == WaitingText.waitingLabel(person: ""))
        item.blockerLogins = nil
        #expect(model.waitingBadge(for: item) == nil)
        #expect(!model.waitsForDayPlan(item))
        item.statuses = [SubContainerStatus(subContainerID: "board", subContainerName: "Board", current: "Blocked",
                                            options: ["Blocked"], isWritable: false)]
        #expect(model.waitsForDayPlan(item))
        #expect(item.hasBlockedProjectStatus && item.blockerLogins == nil)
        #expect(model.waitingMarks.isEmpty)
    }

    // MARK: Active items

    @Test func activeItems_withoutInputs_equalsItems() async {
        let local = FakeTaskProvider(source: .local, tasks: [makeTask("A", source: .local), makeTask("B", source: .local)])
        let model = makeModel([local])
        await model.reload()
        #expect(model.activeItems == model.items && model.dormantItems.isEmpty)
        #expect(model.waitingMarks.isEmpty && model.detachedWaitingMarks.isEmpty)
        #expect(model.waitingState(of: model.items[0]) == .none)
    }

    @Test func activeItems_excludesDormant_keepsFollowUpDueAndDueReached() async {
        let dormant = makeTask("Ruhend", source: .local)
        let dormantWithFutureDue = makeTask("Ruhend mit Frist", source: .local, due: due(5))
        let followUpDue = makeTask("Nachfassen", source: .local)
        let dueReached = makeTask("Frist heute", source: .local, due: due(0))
        let plain = makeTask("Ohne Vermerk", source: .local)
        let local = FakeTaskProvider(source: .local, tasks: [dormant, dormantWithFutureDue, followUpDue, dueReached, plain])
        let model = makeModel([local])
        let marks = [
            mark(dormant, followUp: later(3)), mark(dormantWithFutureDue), mark(followUpDue, followUp: today),
            mark(dueReached, followUp: later(7)),
        ]
        model.waitingInputs = { marks }
        await model.reload()

        #expect(Set(model.dormantItems.map(\.title)) == ["Ruhend", "Ruhend mit Frist"])
        #expect(Set(model.activeItems.map(\.title)) == ["Nachfassen", "Frist heute", "Ohne Vermerk"])
        #expect(model.waitingState(of: dormant) == .dormant)
        #expect(model.waitingState(of: followUpDue) == .followUpDue)
        #expect(model.waitingState(of: dueReached) == .dueReached)
        #expect(model.waitingState(of: plain) == .none)
        // The full list stays the full list.
        #expect(model.items.count == 5)
    }

    @Test func activeItems_followsTheClock() async {
        let task = makeTask("Ruhend", source: .local)
        let local = FakeTaskProvider(source: .local, tasks: [task])
        let model = makeModel([local])
        let marks = [mark(task, followUp: later(1))]
        model.waitingInputs = { marks }
        await model.reload()
        #expect(model.activeItems.isEmpty && model.dormantItems.map(\.title) == ["Ruhend"])
        // The day changes while the app stays open: no reload, the rule reads the clock on every access.
        clock.now = clock.now.addingTimeInterval(86_400)
        #expect(model.activeItems.map(\.title) == ["Ruhend"] && model.dormantItems.isEmpty)
        #expect(model.waitingState(of: task) == .followUpDue)
    }

    @Test func waitingMarks_holdOnlyListedTasks() async {
        let listed = makeTask("Gelistet", source: .local)
        let ghost = makeTask("Nicht gelistet", source: .local)
        let local = FakeTaskProvider(source: .local, tasks: [listed])
        let model = makeModel([local])
        let marks = [mark(listed, followUp: later(2)), mark(ghost, followUp: later(2))]
        model.waitingInputs = { marks }
        await model.reload()
        #expect(Set(model.waitingMarks.keys) == [listed.id.key])
        #expect(model.waitingMarks[listed.id.key] == WaitingInfo(personName: "Anna Weber", note: "Geheime Notiz", followUp: later(2), since: today))
        // A task without detached state that is not listed yet is not a hint line either.
        #expect(model.detachedWaitingMarks.isEmpty)
    }

    @Test func waitingMarks_followTheInputsOnRefresh() async {
        let task = makeTask("Aufgabe", source: .local)
        let local = FakeTaskProvider(source: .local, tasks: [task])
        let model = makeModel([local])
        var marks: [WaitingMarkValue] = []
        model.waitingInputs = { marks }
        await model.reload()
        #expect(model.waitingMarks.isEmpty)
        marks = [mark(task, followUp: later(4))]
        model.refreshWaitingMarks()
        #expect(model.waitingMarks[task.id.key]?.followUp == later(4))
        marks = []
        model.refreshWaitingMarks()
        #expect(model.waitingMarks.isEmpty)
    }

    @Test func items_unchangedByMarks() async {
        let tasks = (1...4).map { makeTask("Aufgabe \($0)", source: .local) }
        let local = FakeTaskProvider(source: .local, tasks: tasks)
        let model = makeModel([local])
        await model.reload()
        let before = model.items
        let marks = tasks.map { mark($0, followUp: later(9)) }
        model.waitingInputs = { marks }
        model.refreshWaitingMarks()
        #expect(model.items == before)
        #expect(model.activeItems.isEmpty && model.dormantItems.count == 4)
    }

    // MARK: Detached marks and the state of the source

    @Test func detachedMarks_onlyOfShownSources() async {
        let local = FakeTaskProvider(source: .local, tasks: [makeTask("Lokal", source: .local)])
        let github = FakeTaskProvider(source: .github, tasks: [makeTask("Issue", source: .github)])
        let reminders = FakeTaskProvider(source: .reminders, tasks: [makeTask("Erinnerung", source: .reminders)])
        let model = makeModel([local, github, reminders])
        let detached = [TaskSource.local, .github, .reminders].map { source in
            mark(makeTask("Weg \(source.rawValue)", source: source), detachedSince: testNow())
        }
        model.waitingInputs = { detached }

        // Loaded: shown.
        await model.reload()
        #expect(model.detachedWaitingMarks.count == 3)

        // Offline cache: still shown.
        github.offlineSince = testNow()
        await model.reload(only: [.github])
        #expect(model.sourceStates[.github]?.isOffline == true)
        #expect(Set(model.detachedWaitingMarks.compactMap { $0.taskID?.source }) == [.local, .github, .reminders])

        // Failed, no access and signed out: hidden, nothing is lost.
        github.offlineSince = nil
        github.readError = .failed("Server nicht erreichbar")
        reminders.readError = .accessDenied
        await model.reload(only: [.github, .reminders])
        #expect(Set(model.detachedWaitingMarks.compactMap { $0.taskID?.source }) == [.local])
        github.readError = .signedOut
        await model.reload(only: [.github])
        #expect(model.sourceStates[.github] == .signedOut)
        #expect(Set(model.detachedWaitingMarks.compactMap { $0.taskID?.source }) == [.local])

        // Not registered at all: hidden.
        await model.unregister(.local)
        #expect(model.detachedWaitingMarks.isEmpty)
    }

    @Test func detachedMarks_ofAListedTask_areNotHintLines() async {
        let task = makeTask("Wieder da", source: .local)
        let local = FakeTaskProvider(source: .local, tasks: [task])
        let model = makeModel([local])
        let marks = [mark(task, followUp: later(3), detachedSince: testNow())]
        model.waitingInputs = { marks }
        await model.reload()
        #expect(model.detachedWaitingMarks.isEmpty)
        #expect(model.waitingMarks[task.id.key] != nil)
    }

    // MARK: Hooks

    @Test func onSourceLoadedLive_firesForLoaded_notForOfflineFailedOrDenied() async {
        let local = FakeTaskProvider(source: .local, tasks: [makeTask("Lokal", source: .local)])
        let github = FakeTaskProvider(source: .github, tasks: [makeTask("Issue", source: .github)])
        let reminders = FakeTaskProvider(source: .reminders, tasks: [makeTask("Erinnerung", source: .reminders)])
        let model = makeModel([local, github, reminders])
        var calls: [(TaskSource, [String])] = []
        model.onSourceLoadedLive = { source, items in calls.append((source, items.map(\.title))) }

        github.offlineSince = testNow()
        await model.reload()
        #expect(calls.count == 2)
        #expect(calls.contains { $0.0 == .local && $0.1 == ["Lokal"] })
        #expect(calls.contains { $0.0 == .reminders && $0.1 == ["Erinnerung"] })

        calls = []
        github.offlineSince = nil
        local.readError = .failed("Fehler")
        reminders.readError = .accessDenied
        github.readError = .signedOut
        await model.reload()
        #expect(calls.isEmpty)
    }

    @Test func onSourceLoadedLive_notForAStaleGeneration() async {
        let local = FakeTaskProvider(source: .local, tasks: [makeTask("Fahrrad", source: .local), makeTask("Buch", source: .local)])
        let model = makeModel([local])
        await model.reload()
        var calls = 0
        model.onSourceLoadedLive = { _, _ in calls += 1 }
        let gate = Gate()
        local.gate = gate
        let running = Task { await model.reload(only: [.local]) }
        await waitUntil { local.openTasksCalls == 2 }

        await model.complete(TaskID(source: .local, rawValue: "Fahrrad"))
        gate.open()
        await running.value

        #expect(calls == 0)
    }

    @Test func onDeleted_firesAfterSuccessfulDelete_notAfterConflict() async {
        let local = FakeTaskProvider(source: .local, tasks: [makeTask("Fahrrad", source: .local)])
        let model = makeModel([local])
        await model.reload()
        var deleted: [TaskID] = []
        model.onDeleted = { deleted.append($0) }
        let id = TaskID(source: .local, rawValue: "Fahrrad")

        local.conflictOnNextApply = makeTask("Fahrrad", source: .local, version: "9")
        await model.delete(id)
        #expect(deleted.isEmpty)

        await model.delete(id)
        #expect(deleted == [id])
    }

    @Test func onDeleted_notAfterAFailedWrite() async {
        let local = FakeTaskProvider(source: .local, tasks: [makeTask("Fahrrad", source: .local)])
        let model = makeModel([local])
        await model.reload()
        var deleted: [TaskID] = []
        model.onDeleted = { deleted.append($0) }
        local.applyError = .failed("Nein")
        await model.delete(TaskID(source: .local, rawValue: "Fahrrad"))
        #expect(deleted.isEmpty)
    }

    private func makeIssue() -> TaskItem {
        var issue = makeTask("Login", source: .github, due: DueDate(year: 2026, month: 11, day: 20))
        issue.assignees = ["octo"]
        issue.url = URL(string: "https://github.com/beispiel/app/issues/42")
        issue.statuses = [
            SubContainerStatus(subContainerID: "PVT_1", subContainerName: "App", current: "Ready",
                               options: ["Backlog", "Ready", "In progress", "Done"], isWritable: true),
            SubContainerStatus(subContainerID: "PVT_2", subContainerName: "Studium", current: "Ready",
                               options: ["Backlog", "Ready", "In progress", "Done"], isWritable: true),
        ]
        return issue
    }

    private func makeGitHubModel() -> (TaskListModel, FakeTaskProvider) {
        let github = FakeTaskProvider(source: .github, tasks: [makeIssue()])
        github.viewerLogin = "octo"
        return (makeModel([github]), github)
    }

    @Test func onUnlisted_firesForEveryPath() async throws {
        let issueID = TaskID(source: .github, rawValue: "Login")

        // didSave: assigned to somebody else in the editor.
        do {
            let (model, github) = makeGitHubModel()
            await model.reload()
            var calls: [(TaskID, UnlistedReason)] = []
            model.onUnlisted = { calls.append(($0.id, $1)) }
            var saved = github.tasks[0]
            saved.assignees = ["lea-m"]
            model.didSave(saved)
            #expect(calls.count == 1 && calls[0].0 == issueID && calls[0].1 == .handedOver)
        }

        // applyReturning: the assistant hands the issue over.
        do {
            let (model, _) = makeGitHubModel()
            await model.reload()
            var calls: [(TaskItem, UnlistedReason)] = []
            model.onUnlisted = { calls.append(($0, $1)) }
            var edit = TaskEdit()
            edit.assignees = .set(AssigneeChange(add: ["lea-m"], remove: ["octo"]))
            _ = try await model.applyReturning(edit, to: issueID)
            #expect(calls.count == 1 && calls[0].1 == .handedOver)
            // The item the hook gets carries the new assignees, so the detail can name them.
            #expect(calls[0].0.assignees == ["lea-m"])
        }

        // setStatus: done in the only selected project.
        do {
            let (model, github) = makeGitHubModel()
            github.selectedSubContainerIDs = ["PVT_1"]
            await model.reload()
            var calls: [UnlistedReason] = []
            model.onUnlisted = { _, reason in calls.append(reason) }
            await model.setStatus(issueID, subContainerID: "PVT_1", to: "Done")
            #expect(calls == [.doneInSelection(doneIn: ["App"], openIn: ["Studium"])])
        }

        // create: an issue for somebody else in no project.
        do {
            let (model, github) = makeGitHubModel()
            // Like GitHub: an issue that sits in no project is not listed.
            github.requiresPlacementToBeListed = true
            await model.reload()
            var calls: [UnlistedReason] = []
            model.onUnlisted = { _, reason in calls.append(reason) }
            let draft = TaskDraft(title: "Export", containerID: "beispiel/app", subContainerIDs: [], assignees: ["lea-m"])
            _ = await model.create(draft, in: .github)
            #expect(calls == [.noProject(others: ["lea-m"])])
        }
    }

    @Test func onUnlisted_notForAnItemThatStaysListed() async {
        let (model, github) = makeGitHubModel()
        await model.reload()
        var calls = 0
        model.onUnlisted = { _, _ in calls += 1 }
        var saved = github.tasks[0]
        saved.title = "Login neu"
        model.didSave(saved)
        #expect(calls == 0)
    }
}
