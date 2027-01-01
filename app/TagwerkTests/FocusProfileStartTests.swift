import Foundation
import Observation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct FocusProfileStartTests {
    private let container: ModelContainer
    private let clock = FocusTestClock()
    private let activity = FakeFocusActivity()
    private let library = FocusProfileStore()
    private let task = makeTask("Test", source: .local)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
    }

    private func timer(asksDuration: Bool = true) -> FocusTimerModel {
        FocusTimerModel(store: FocusStore(context: container.mainContext), settings: { .init() }, activity: activity,
                        notifications: FakeFocusNotifications(), now: { [clock] in clock.now }, wakesAtPhaseEnd: false,
                        profiles: library, taskLoad: { $0.id.source == .reminders ? .low : nil },
                        asksDurationAtStart: { asksDuration })
    }

    @Test func controlAndSystemChangesOnlyAffectNewSessionsEvenAfterRestore() async throws {
        let model = timer()
        let key = UUID()
        var study = FocusProfile(name: "Study", timer: .init(workMinutes: 45, isPomodoro: false))
        study.defaultLoad = .high
        try library.save(study, selectionID: key)
        let rest = try library.save(FocusProfile(name: "Rest"), selectionID: nil)
        try model.setFocusProfile(id: study.id, enabled: true)
        #expect(!model.isRunning && !model.shield.usesProfile && model.pendingStart == nil)
        #expect(await model.setRunning(true))
        let session = try #require(model.session)
        #expect(session.state.settings == study.timer)
        #expect(session.profile == FocusProfileRun(name: study.name, load: .high, selectionID: key))
        #expect(!model.isPresented && model.shield.usesProfile)
        try library.select(.focusFilter(rest.id))
        #expect(model.session == session && activity.started.count == 1)
        let restored = timer()
        #expect(await restored.setRunning(true) == false)
        #expect(restored.session == session && restored.shield.usesProfile)
        #expect(await restored.setRunning(false))
        #expect(await restored.setRunning(true))
        #expect(restored.session?.profile == FocusProfileRun(name: rest.name, load: nil, selectionID: nil))
        #expect(restored.session?.state.settings == rest.timer && restored.shield.usesProfile)
        try restored.setFocusProfile(id: rest.id, enabled: false)
        #expect(restored.session?.profile?.name == rest.name && library.preferred == nil)
    }

    @Test func aChangeDuringActivityStartKeepsTheCapturedSessionAndNewerPresentation() async throws {
        let model = timer()
        let first = try library.save(FocusProfile(name: "Read"), selectionID: nil)
        let second = try library.save(FocusProfile(name: "Write"), selectionID: nil)
        try model.setFocusProfile(id: first.id, enabled: true)
        activity.onStart = { [weak model] in
            guard let model else { return }
            #expect(!model.isPresented)
            #expect(throws: Never.self) { try model.setFocusProfile(id: second.id, enabled: true) }
            model.isPresented = true
        }
        #expect(await model.setRunning(true))
        #expect(model.session?.profile?.name == first.name && model.isPresented)
        #expect(library.preferred == second && activity.started.count == 1)
    }

    @Test func pendingAndSubmittedDraftsKeepTheirChoiceWhenTheDefaultChanges() async throws {
        let model = timer()
        let first = try library.save(FocusProfile(name: "First"), selectionID: nil)
        let second = try library.save(FocusProfile(name: "Second"), selectionID: nil)
        try model.setFocusProfile(id: first.id, enabled: true)
        await model.requestStart(task: task, block: nil)
        try library.select(.focusFilter(second.id))
        let request = try #require(model.pendingStart)
        #expect(request.initialProfile == first)
        model.submit(request, task: task, choice: .minutes(42), profile: nil)
        try library.select(.focusFilter(nil))
        await model.startSubmitted()
        #expect(model.session?.profile == nil && model.session?.state.settings.workMinutes == 42)
        #expect(library.preferred == first)
    }

    @Test func quickStartUsesTheDefaultAndRequestsConfirmationForAnExcludedTask() async throws {
        let model = timer(asksDuration: false)
        var profile = FocusProfile(name: "Work", timer: .init(workMinutes: 40, isPomodoro: false))
        profile.sources = [.reminders]
        try library.save(profile, selectionID: nil)
        try model.setFocusProfile(id: profile.id, enabled: true)
        await model.requestStart(task: task, block: nil)
        #expect(model.pendingStart?.initialProfile == profile && !model.isRunning)
        let block = CalendarEvent(id: "block", externalID: nil, calendarID: "test", title: "Test", start: clock.now,
                                  end: clock.now.addingTimeInterval(600), isAllDay: false, url: nil, isBusy: true, version: "1")
        await model.requestStart(task: task, block: block, quickChoice: .untilBlockEnd)
        #expect(model.pendingStart?.block == block && !model.isRunning)
        let other = makeTask("Other", source: .reminders)
        await model.requestStart(task: other, block: block, quickChoice: .untilBlockEnd)
        #expect(model.pendingStart == nil && model.session?.state.settings == profile.timer)
        #expect(model.session?.taskKey == other.id.key && model.session?.profile?.load == .low)
    }

    @Test func switchingProfilesReplacesAllDraftChoicesDespiteAnExperiment() {
        let request = FocusTimerModel.StartRequest(task: task, block: nil)
        let base = FocusTimerSettings(workMinutes: 30)
        var profile = FocusProfile(name: "Read", timer: .init(workMinutes: 42, isPomodoro: false))
        profile.sources = [.github]
        profile.defaultLoad = .high
        var draft = FocusStartSheet.Draft(request: request, base: base, lastMinutes: 15, suggestion: .b)
        #expect(draft.choice == .minutes(50))
        draft = .init(request: request, base: base, lastMinutes: 15, suggestion: .b, profile: profile)
        #expect(draft.choice == .minutes(42) && draft.taskID == nil)
        #expect(draft.profile?.defaultLoad == .high && draft.profile?.sources == [.github])
        draft.selection = .preset(60)
        #expect(draft.choice == .minutes(60))
        let second = FocusProfile(name: "Write", timer: .init(workMinutes: 35, rounds: 2))
        draft = .init(request: request, base: base, lastMinutes: 15, suggestion: .b, profile: second)
        #expect(draft.choice == .pomodoro && draft.customMinutes == 35 && draft.taskID == task.id)
        #expect(draft.profile?.defaultLoad == nil && draft.profile?.sources.isEmpty == true)
    }

    @Test func submissionUsesProfileAndTaskTogetherAndKeepsThemAcrossRestoreAndFollowUp() async throws {
        let focus = timer()
        let block = CalendarEvent(id: "block", externalID: nil, calendarID: "test", title: "Test", start: clock.now,
                                  end: clock.now.addingTimeInterval(600), isAllDay: false, url: nil, isBusy: true, version: "1")
        var profile = FocusProfile(name: "Work", timer: .init(workMinutes: 35, shortBreakMinutes: 3, rounds: 2))
        profile.defaultLoad = .high
        try library.save(profile, selectionID: nil)
        #expect(focus.load(for: task, profile: profile) == .high)
        let replacement = makeTask("Other", source: .reminders)
        await focus.requestStart(task: task, block: block)
        let request = try #require(focus.pendingStart)
        focus.submit(request, task: replacement, choice: .pomodoro, profile: profile)
        #expect(focus.session == nil && focus.pendingStart == nil)
        await focus.startSubmitted()
        await focus.startSubmitted()
        let first = try #require(focus.session)
        #expect(first.state.settings == profile.timer)
        #expect(first.taskKey == replacement.id.key && first.blockEventID == nil)
        #expect(first.profile?.load == .low && first.profile?.name == "Work")
        #expect(activity.started.count == 1)
        let restored = timer()
        await restored.restore()
        #expect(restored.session == first && restored.shield.usesProfile)
        await restored.pause()
        await restored.resume()
        clock.advance(minutes: 100)
        await restored.finish(.keepGoing)
        #expect(restored.session?.id != first.id && restored.session?.profile == first.profile)
        #expect(restored.session?.state.settings == profile.timer)
        await restored.stop()
        await restored.start(task: nil, block: nil)
        #expect(restored.session?.profile == nil && !restored.shield.usesProfile)
        #expect(restored.session?.state.settings == FocusTimerSettings())
    }

    @Test func catalogImportAndDeletionLeaveTheRunningProfileIntactAcrossRelaunch() async throws {
        let focus = timer()
        var profile = try library.save(FocusProfile(name: "Study"), selectionID: nil)
        await focus.start(task: nil, block: nil, profile: profile)
        let session = try #require(focus.session)
        profile.name = "Other device"
        profile.timer.workMinutes = 90
        try library.replaceCatalog(.init(profiles: [profile]))
        #expect(focus.session == session && activity.started.count == 1)
        try library.replaceCatalog(.init())
        let restored = timer()
        await restored.restore()
        #expect(restored.session == session && restored.shield.usesProfile && !restored.shield.isConfigured)
        await restored.stop()
    }

    @Test func oldSheetCannotSupersedeANewerRequestOrRestartAfterAnotherSessionEnded() async throws {
        let focus = timer()
        var profile = FocusProfile(name: "Read")
        profile.sources = [.github]
        await focus.start(task: task, block: nil, profile: profile)
        #expect(!focus.isRunning)
        await focus.requestStart(task: task, block: nil)
        let first = try #require(focus.pendingStart)
        await focus.requestStart(task: nil, block: nil)
        let second = try #require(focus.pendingStart)
        focus.submit(first, task: nil, choice: .minutes(60), profile: profile)
        #expect(focus.pendingStart == second)
        focus.submit(second, task: nil, choice: .minutes(60), profile: profile)
        await focus.start(task: task, block: nil)
        await focus.stop()
        await focus.startSubmitted()
        #expect(!focus.isRunning && !focus.shield.usesProfile && activity.started.count == 1)
    }
}

extension FocusProfileStartTests {
    @Test func onlyAConfirmedStartReplacesTheManualSourceAndServiceUntilTheSessionEnds() async throws {
        let focus = timer()
        let ticket = makeTask("Ticket", source: .jira)
        var match = makeTask("Read", source: .github)
        match.labels = ["Docs"]
        match.subContainers = ["first", "board"].map { TaskContainer(id: $0, name: $0, colorHex: nil) }
        var wrongBoard = makeTask("Other board", source: .github)
        wrongBoard.labels = match.labels
        var wrongLabel = makeTask("Other label", source: .github)
        wrongLabel.subContainers = match.subContainers
        let github = FakeTaskProvider(source: .github, tasks: [match, wrongBoard, wrongLabel])
        let jira = FakeTaskProvider(source: .jira, tasks: [ticket])
        let list = TaskListModel(providers: [github, jira])
        list.focusTimer = focus
        list.filter = .remote
        list.remoteFilter = .jira
        await list.reload()
        let original = list.items
        let changed = ChangeFlag()
        withObservationTracking { _ = list.sections } onChange: { changed.fire() }
        var profile = FocusProfile(name: "Review", timer: .init(workMinutes: 45, isPomodoro: false))
        profile.sources = [.github]
        profile.labels = ["docs", "writing"]
        profile.projectKeys = ["gitHubProject:board"]
        try library.save(profile, selectionID: nil)
        try library.select(.manual(profile.id))
        await focus.requestStart(task: ticket, block: nil)
        let request = try #require(focus.pendingStart)
        #expect(list.listItems == [ticket] && list.activeTaskProfile == nil)
        focus.submit(request, task: match, choice: profile.choice, profile: request.initialProfile)
        try library.replaceCatalog(.init())
        #expect(list.listItems == [ticket] && !focus.isRunning && !changed.fired)
        activity.onStart = {
            #expect(list.activeTaskProfile?.name == "Review")
            #expect(list.sections.flatMap(\.1) == [match])
        }
        await focus.startSubmitted()
        activity.onStart = nil
        #expect(changed.fired)
        #expect(focus.session?.state.settings == profile.timer && focus.session?.taskKey == match.id.key)
        #expect(list.shownSources == [.github] && list.manualSources == [.jira])
        #expect(list.creationTarget(available: [.github, .jira]) == .jira)
        #expect(list.items == original && list.activeItems == original)
        #expect(list.focusProjectNames(for: profile.projectKeys) == ["board"])
        #expect(github.openTasksCalls == 1 && jira.openTasksCalls == 1)
        #expect(github.appliedEdits.isEmpty && jira.appliedEdits.isEmpty)
        let navigation = NotificationNavigator()
        navigation.receive(NotificationPayload.userInfo(for: .task(wrongLabel.id)))
        #expect(navigation.takeRoute(taskList: list) == .tasksTab)
        navigation.receive(NotificationPayload.userInfo(for: .task(match.id)))
        #expect(navigation.takeRoute(taskList: list) == .task(match.id))
        list.revealAllSources()
        let record = try #require(FocusStore(context: container.mainContext).runningSession())
        #expect(record.profile?.taskFilter == profile.taskFilter)
        await focus.pause()
        let restored = timer()
        list.focusTimer = restored
        await restored.restore()
        #expect(list.activeTaskProfile?.filter == profile.taskFilter && list.listItems == [match])
        await restored.resume()
        clock.advance(minutes: 50)
        await restored.finish(.keepGoing)
        #expect(record.profile?.taskFilter == nil && record.profile?.name == profile.name)
        #expect(list.listItems == [match] && restored.session?.id != focus.session?.id)
        let ended = ChangeFlag()
        withObservationTracking { _ = list.sections } onChange: { ended.fire() }
        await restored.didComplete(taskKey: match.id.key)
        #expect(ended.fired)
        #expect(list.activeTaskProfile == nil && list.filter == .remote && list.remoteFilter == .jira)
        #expect(list.sections.flatMap(\.1) == [ticket])
    }

    @Test func waitingRowsAndBulkCommandsUseTheConfirmedFilterWithoutChangingReminders() async throws {
        let focus = timer()
        var due = makeTask("Due", source: .local)
        due.labels = ["Read"]
        var later = makeTask("Later", source: .local)
        later.labels = ["Read"]
        var hidden = makeTask("Hidden", source: .local)
        hidden.labels = ["other"]
        let missing = makeTask("Missing", source: .local)
        let today = PlanDay(date: testNow(), calendar: testCalendar())
        func mark(_ item: TaskItem, day: PlanDay?, detached: Bool = false) -> WaitingMarkValue {
            WaitingMarkValue(taskKey: item.id.key, personName: "", friendID: nil, note: "", followUp: day,
                             createdAt: testNow(), updatedAt: testNow(), title: item.title, containerName: "", urlString: nil,
                             detachedSince: detached ? testNow() : nil, detachedReason: nil, detachedDetail: "", since: today)
        }
        let local = FakeTaskProvider(source: .local, tasks: [due, later, hidden])
        let list = TaskListModel(providers: [local], now: testNow, calendar: testCalendar())
        list.focusTimer = focus
        let marks = [mark(due, day: today), mark(later, day: nil), mark(hidden, day: today), mark(missing, day: today, detached: true)]
        list.waitingInputs = { marks }
        await list.reload()
        let reminders = list.followUpReminders
        var profile = FocusProfile(name: "Reading")
        profile.labels = ["read"]
        try library.save(profile, selectionID: nil)
        try focus.setFocusProfile(id: profile.id, enabled: true)
        #expect(await focus.setRunning(true))
        #expect(list.sections.isEmpty && list.followUpItems.map(\.id) == [due.id])
        #expect(list.waitingItems.map(\.id) == [later.id] && list.followUpDetached.isEmpty)
        #expect(list.visibleTaskIDs(waitingExpanded: false) == [due.id])
        let all = Set(list.items.map(\.id))
        #expect(list.selectedTaskTitles(in: all, waitingExpanded: true) == "Due\nLater")
        #expect(list.bulkTaskIDs(in: all, waitingExpanded: false, for: .completeOrDelete) == [due.id])
        #expect(list.followUpReminders == reminders && list.detachedWaitingMarks.count == 1)
        try library.select(.manual(nil))
        #expect(list.visibleTaskIDs(waitingExpanded: true) == [due.id, later.id])
        #expect(await focus.setRunning(false))
        #expect(list.visibleTaskIDs(waitingExpanded: true) == all && list.followUpDetached.count == 1)
        profile.labels = []
        profile.sources = [.local]
        await focus.start(task: nil, block: nil, profile: profile)
        #expect(list.followUpDetached.map(\.taskKey) == [missing.id.key])
    }

    @Test func quickStartNeverFallsBackToUnrelatedTasksWhenAccessChanges() async throws {
        let focus = timer(asksDuration: false)
        let issue = makeTask("Review", source: .github)
        let github = FakeTaskProvider(source: .github, tasks: [issue])
        github.offlineSince = testNow()
        let list = TaskListModel(providers: [github, FakeTaskProvider(source: .local, tasks: [task])])
        list.focusTimer = focus
        list.filter = .local
        await list.reload()
        var profile = FocusProfile(name: "Remote")
        profile.sources = [.github]
        try library.save(profile, selectionID: nil)
        try library.select(.focusFilter(profile.id))
        await focus.requestStart(task: task, block: nil)
        focus.pendingStart = nil
        await focus.startSubmitted()
        #expect(!focus.isRunning && list.listItems == [task])
        await focus.requestStart(task: issue, block: nil)
        #expect(list.listItems == [issue] && !list.isWritable(issue))
        list.focusSourceAllowed = { !$0.isRemote }
        #expect(list.shownSources.isEmpty && list.listItems.isEmpty)
        #expect(list.focusItems(matching: profile.taskFilter).isEmpty)
        #expect(!list.focusProjectNames(for: ["gitHubRepository:github"]).contains("github"))
        list.focusSourceAllowed = { _ in true }
        github.readError = .accessDenied
        await list.reload(only: [.github])
        #expect(list.listItems.isEmpty && list.sourceStates[.github] == .noAccess)
        await list.unregister(.github)
        #expect(list.listItems.isEmpty && list.activeTaskProfile?.filter == profile.taskFilter)
        await focus.stop()
        #expect(list.filter == .local && list.listItems == [task])
    }

    @Test func legacySessionAndProfilesWithoutCriteriaLeaveTheManualFilterInPlace() async throws {
        let focus = timer()
        let list = TaskListModel(providers: [FakeTaskProvider(source: .local, tasks: [task])])
        list.filter = .local
        list.focusTimer = focus
        await list.reload()
        let key = UUID()
        let record = FocusSessionRecord(taskKey: nil, blockEventID: nil, title: "",
                                        state: FocusTimerState(start: clock.now, settings: .init()))
        record.profileJSON = Data(#"{"name":"Legacy","selectionID":"\#(key.uuidString)"}"#.utf8)
        FocusStore(context: container.mainContext).insert(record)
        await focus.restore()
        #expect(focus.session?.profile == FocusProfileRun(name: "Legacy", load: nil, selectionID: key))
        #expect(list.activeTaskProfile == nil && list.shownSources == [.local])
        await focus.stop()
        await focus.start(task: nil, block: nil, profile: FocusProfile(name: "Timer only"))
        #expect(focus.session?.profile?.taskFilter == nil && list.shownSources == [.local])
        await focus.stop()
        await focus.start(task: nil, block: nil)
        #expect(list.activeTaskProfile == nil && list.shownSources == [.local])
    }
}
