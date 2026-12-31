import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct ProjectProgressStoreTests {
    private let github = ProjectProgressReference(kind: .gitHubProject, id: "PVT_1", title: "Projekt")
    private let list = ProjectProgressReference(kind: .remindersList, id: "list-1", title: "Liste")
    private let calendar = testCalendar()

    /// Counts the loads per project and answers from `answers`; a missing answer fails.
    @MainActor
    final class Recorder {
        var loads: [String: Int] = [:]
        var answers: [String: Result<ProjectFactsLoad, ProjectLoadFailure>] = [:]
        var catalog = ProjectCatalog(references: [], gitHubConnected: true, remindersAccess: true)
        var clock = testNow()
        var gate: Gate?
        var activity: [TaskActivityEntry] = []
        /// The moves that reached the source, the reason a move fails with, and a gate that holds a move in the source.
        var moves: [ProjectBoardMove] = []
        var moveFailure: Error?
        var moveGate: Gate?

        func sources() -> ProjectProgressSources {
            ProjectProgressSources(
                catalog: { self.catalog },
                facts: { reference in
                    self.loads[reference.key, default: 0] += 1
                    if let gate = self.gate { await gate.wait() }
                    switch self.answers[reference.key] {
                    case .success(let load)?: return load
                    case .failure(let failure)?: throw failure
                    case nil: throw ProjectLoadFailure.other
                    }
                },
                activity: { self.activity },
                move: { _, move, _ in
                    self.moves.append(move)
                    if let gate = self.moveGate { await gate.wait() }
                    if let failure = self.moveFailure { throw failure }
                })
        }
    }

    private func load(_ facts: [ProjectItemFact] = [], at date: Date = testNow()) -> ProjectFactsLoad {
        ProjectFactsLoad(facts: facts, fetchedAt: date)
    }

    /// Lets the calls that were just started run up to their first suspension, so a test opens a gate only after they joined.
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    private func makeStore(_ recorder: Recorder, cache: ProjectProgressCache? = nil) -> ProjectProgressStore {
        ProjectProgressStore(sources: recorder.sources(), cache: cache, now: { recorder.clock })
    }

    @Test func load_storesTheFacts() async {
        let recorder = Recorder()
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "a", title: "A")]))
        let store = makeStore(recorder)
        await store.load(github)
        #expect(store.facts(of: github)?.facts.map(\.id) == ["a"])
        if case .loaded = store.state(of: github) {} else { Issue.record("expected loaded") }
    }

    @Test func load_aFreshResultIsNotLoadedAgain() async {
        let recorder = Recorder()
        recorder.answers[github.key] = .success(load())
        let store = makeStore(recorder)
        await store.load(github)
        recorder.clock = recorder.clock.addingTimeInterval(ProjectProgressStore.maxAge - 1)
        await store.load(github)
        #expect(recorder.loads[github.key] == 1)
    }

    @Test func load_anOldResultIsLoadedAgain_andForceAlwaysLoads() async {
        let recorder = Recorder()
        recorder.answers[github.key] = .success(load(at: recorder.clock))
        let store = makeStore(recorder)
        await store.load(github)
        await store.load(github, force: true)
        #expect(recorder.loads[github.key] == 2)
        recorder.clock = recorder.clock.addingTimeInterval(ProjectProgressStore.maxAge + 1)
        await store.load(github)
        #expect(recorder.loads[github.key] == 3)
    }

    @Test(.timeLimit(.minutes(1))) func load_twoCallsAtOnceStartOneRequest() async {
        let recorder = Recorder()
        recorder.answers[github.key] = .success(load())
        let gate = Gate()
        recorder.gate = gate
        let store = makeStore(recorder)
        async let first: Void = store.load(github)
        // The first load is suspended inside its request; the second one must join it instead of starting another.
        await gate.waitUntilEntered()
        async let second: Void = store.load(github)
        gate.open()
        _ = await (first, second)
        #expect(recorder.loads[github.key] == 1)
    }

    @Test(.timeLimit(.minutes(1))) func load_forceAfterARunningLoadReloadsAgain() async {
        let recorder = Recorder()
        recorder.answers[github.key] = .success(load())
        let gate = Gate()
        recorder.gate = gate
        let store = makeStore(recorder)
        async let first: Void = store.load(github)
        await gate.waitUntilEntered()
        // The running load may still answer with the state before a write; the forced one has to read after it.
        async let forced: Void = store.load(github, force: true)
        await settle()
        gate.open()
        _ = await (first, forced)
        #expect(recorder.loads[github.key] == 2)
    }

    @Test(.timeLimit(.minutes(1))) func load_twoForcedCallsDuringARunningLoadShareOneReload() async {
        let recorder = Recorder()
        recorder.answers[github.key] = .success(load())
        let gate = Gate()
        recorder.gate = gate
        let store = makeStore(recorder)
        async let first: Void = store.load(github)
        await gate.waitUntilEntered()
        async let forcedA: Void = store.load(github, force: true)
        async let forcedB: Void = store.load(github, force: true)
        await settle()
        gate.open()
        _ = await (first, forcedA, forcedB)
        #expect(recorder.loads[github.key] == 2)
    }

    @Test(.timeLimit(.minutes(1))) func load_forceDuringAForcedReloadStartsAnotherOne() async {
        let recorder = Recorder()
        recorder.answers[github.key] = .success(load())
        let store = makeStore(recorder)
        await store.load(github)
        let gate = Gate()
        recorder.gate = gate
        // A forced reload is in flight; a write that finished after it started needs a reload of its own.
        async let forcedA: Void = store.load(github, force: true)
        await gate.waitUntilEntered()
        async let forcedB: Void = store.load(github, force: true)
        await settle()
        gate.open()
        _ = await (forcedA, forcedB)
        #expect(recorder.loads[github.key] == 3)
    }

    @Test func load_failureWithoutEarlierResult_hasNoFacts() async {
        let recorder = Recorder()
        recorder.answers[github.key] = .failure(.offline)
        let store = makeStore(recorder)
        await store.load(github)
        #expect(store.state(of: github) == .failed(.offline, stale: nil))
        #expect(store.facts(of: github) == nil)
    }

    @Test func load_failureKeepsTheEarlierResult() async {
        let recorder = Recorder()
        let first = load([ProjectItemFact(id: "a", title: "A")], at: recorder.clock)
        recorder.answers[github.key] = .success(first)
        let store = makeStore(recorder)
        await store.load(github)
        recorder.answers[github.key] = .failure(.rateLimited)
        await store.load(github, force: true)
        #expect(store.state(of: github) == .failed(.rateLimited, stale: first))
        #expect(store.facts(of: github) == first)
    }

    @Test func loadAll_readsTheCatalogAndEveryProject() async {
        let recorder = Recorder()
        recorder.catalog.references = [github, list]
        recorder.answers[github.key] = .success(load())
        recorder.answers[list.key] = .failure(.noAccess)
        let store = makeStore(recorder)
        #expect(!store.isCatalogLoaded)
        await store.loadAll()
        #expect(store.isCatalogLoaded)
        #expect(store.catalog.references == [github, list])
        #expect(store.state(of: github) == .loaded(load()))
        #expect(store.state(of: list) == .failed(.noAccess, stale: nil), "a project without access shows its reason and does not stop the others")
    }

    @Test func loadAll_withoutGitHub_stillListsTheOtherSources() async {
        let recorder = Recorder()
        recorder.catalog = ProjectCatalog(references: [list], gitHubConnected: false, remindersAccess: true)
        recorder.answers[list.key] = .success(load())
        let store = makeStore(recorder)
        await store.loadAll()
        #expect(store.catalog.gitHubConnected == false)
        #expect(recorder.loads[github.key] == nil)
    }

    @Test func entrySubtitle_isNilUntilSomethingIsLoaded_andNeverStartsALoad() async {
        let recorder = Recorder()
        recorder.catalog.references = [github]
        let store = makeStore(recorder)
        #expect(store.entrySubtitle(calendar: calendar) == nil)
        #expect(recorder.loads.isEmpty)
    }

    @Test func entrySubtitle_countsProjectsAndRestingOnes() async {
        let recorder = Recorder()
        recorder.catalog.references = [github, list]
        let now = recorder.clock
        let old = now.addingTimeInterval(-30 * 86_400)
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "a", title: "A", createdAt: now.addingTimeInterval(-86_400))]))
        recorder.answers[list.key] = .success(load([ProjectItemFact(id: "b", title: "B", createdAt: old)]))
        let store = makeStore(recorder)
        await store.loadAll()
        let subtitle = store.entrySubtitle(calendar: calendar)
        #expect(subtitle?.contains("2") == true)
        #expect(subtitle?.contains("1") == true)
    }

    // MARK: Stored state

    private let repository = ProjectProgressReference(kind: .gitHubRepository, id: "beispiel/app", title: "beispiel/app")
    private let local = ProjectProgressReference(kind: .local, id: "local", title: "Lokal")

    @Test(.timeLimit(.minutes(1))) func load_showsTheStoredStateBeforeTheSourceAnswers() async {
        let recorder = Recorder()
        let stored = load([ProjectItemFact(id: "old", title: "Old")], at: recorder.clock.addingTimeInterval(-ProjectProgressStore.maxAge - 60))
        let cache = MemoryProjectProgressCache([github.key: stored])
        let gate = Gate()
        recorder.gate = gate
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "new", title: "New")], at: recorder.clock))
        let store = makeStore(recorder, cache: cache)
        async let loading: Void = store.load(github)
        await gate.waitUntilEntered()
        #expect(store.state(of: github) == .loading(stale: stored))
        #expect(store.facts(of: github) == stored, "the page shows the stored state while the request runs")
        gate.open()
        await loading
        #expect(store.facts(of: github)?.facts.map(\.id) == ["new"])
    }

    @Test func load_keepsAStoredStateYoungerThanMaxAgeWithoutARequest() async {
        let recorder = Recorder()
        let stored = load([ProjectItemFact(id: "a", title: "A")], at: recorder.clock.addingTimeInterval(-ProjectProgressStore.maxAge + 1))
        let store = makeStore(recorder, cache: MemoryProjectProgressCache([github.key: stored]))
        await store.load(github)
        #expect(recorder.loads[github.key] == nil)
        #expect(store.state(of: github) == .loaded(stored))
    }

    @Test func load_forceReloadsAFreshStoredState() async {
        let recorder = Recorder()
        let stored = load([ProjectItemFact(id: "a", title: "A")], at: recorder.clock)
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "b", title: "B")], at: recorder.clock))
        let store = makeStore(recorder, cache: MemoryProjectProgressCache([github.key: stored]))
        await store.load(github, force: true)
        #expect(recorder.loads[github.key] == 1)
        #expect(store.facts(of: github)?.facts.map(\.id) == ["b"])
    }

    /// A restart is a new store on the same cache; the source has no connection.
    @Test func load_failureKeepsTheStoredState() async {
        let recorder = Recorder()
        let stored = load([ProjectItemFact(id: "a", title: "A")], at: recorder.clock.addingTimeInterval(-3_600))
        recorder.answers[github.key] = .failure(.offline)
        let store = makeStore(recorder, cache: MemoryProjectProgressCache([github.key: stored]))
        await store.load(github)
        #expect(store.state(of: github) == .failed(.offline, stale: stored))
        #expect(store.facts(of: github) == stored)
    }

    @Test func load_failureWithoutAnyStateHasNone() async {
        let recorder = Recorder()
        recorder.answers[github.key] = .failure(.offline)
        let store = makeStore(recorder, cache: MemoryProjectProgressCache())
        await store.load(github)
        #expect(store.state(of: github) == .failed(.offline, stale: nil))
    }

    @Test func load_successIsStored() async {
        let recorder = Recorder()
        let result = load([ProjectItemFact(id: "a", title: "A")], at: recorder.clock)
        recorder.answers[github.key] = .success(result)
        recorder.answers[repository.key] = .success(result)
        let cache = MemoryProjectProgressCache()
        let store = makeStore(recorder, cache: cache)
        await store.load(github)
        await store.load(repository)
        #expect(cache.entries == [github.key: result, repository.key: result])
    }

    @Test func load_failureDoesNotOverwriteTheStoredState() async {
        let recorder = Recorder()
        let stored = load([ProjectItemFact(id: "a", title: "A")], at: recorder.clock.addingTimeInterval(-3_600))
        let cache = MemoryProjectProgressCache([github.key: stored])
        recorder.answers[github.key] = .failure(.rateLimited)
        let store = makeStore(recorder, cache: cache)
        await store.load(github)
        #expect(cache.entries[github.key] == stored)
        #expect(cache.storeCount == 0)
    }

    @Test func load_doesNotStoreRemindersAndLocal() async {
        let recorder = Recorder()
        recorder.answers[list.key] = .success(load([ProjectItemFact(id: "a", title: "A")], at: recorder.clock))
        recorder.answers[local.key] = .success(load([], at: recorder.clock))
        let cache = MemoryProjectProgressCache()
        let store = makeStore(recorder, cache: cache)
        await store.load(list)
        await store.load(local)
        #expect(cache.storeCount == 0)
        #expect(cache.loadCount == 0, "reminders and local tasks are read from the device and never from the stored state")
    }

    @Test func reloadCatalog_removesStoredProjectsThatLeftTheCatalog() async {
        let recorder = Recorder()
        let other = ProjectProgressReference(kind: .gitHubProject, id: "PVT_gone", title: "Gone")
        let cache = MemoryProjectProgressCache([github.key: load(), other.key: load()])
        recorder.catalog = ProjectCatalog(references: [github], gitHubConnected: true, remindersAccess: true)
        let store = makeStore(recorder, cache: cache)
        recorder.catalog.references.append(other)
        await store.reloadCatalog()
        await store.load(other)
        #expect(store.facts(of: other) != nil)
        recorder.catalog.references = [github]
        await store.reloadCatalog()
        #expect(store.facts(of: other) == nil)
        #expect(cache.keys() == [github.key])
    }

    @Test func reloadCatalog_withoutGitHubKeepsTheStoredProjects() async {
        let recorder = Recorder()
        let cache = MemoryProjectProgressCache([github.key: load()])
        recorder.catalog = ProjectCatalog(references: [list], gitHubConnected: false, remindersAccess: true)
        let store = makeStore(recorder, cache: cache)
        await store.reloadCatalog()
        #expect(cache.keys() == [github.key], "no GitHub connection says nothing about the projects")
    }

    private let github1 = TaskID(source: .github, rawValue: "issue-1")

    @Test func refreshLoaded_readsOnlyTheLoadedProjectsOfTheSourceThatListTheTask() async {
        let other = ProjectProgressReference(kind: .gitHubProject, id: "PVT_2", title: "Anderes Projekt")
        let repository = ProjectProgressReference(kind: .gitHubRepository, id: "owner/name", title: "Repository")
        let recorder = Recorder()
        recorder.catalog.references = [github, other, repository, list]
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "issue-1", title: "A")], at: recorder.clock))
        recorder.answers[other.key] = .success(load([ProjectItemFact(id: "issue-2", title: "B")], at: recorder.clock))
        recorder.answers[repository.key] = .success(load([ProjectItemFact(id: "issue-1", title: "A")], at: recorder.clock))
        recorder.answers[list.key] = .success(load([ProjectItemFact(id: "issue-1", title: "C")], at: recorder.clock))
        let store = makeStore(recorder)
        await store.loadAll()
        await store.refreshLoaded(containingTask: github1)
        #expect(recorder.loads[github.key] == 2, "the project that lists the issue is read again")
        #expect(recorder.loads[repository.key] == 2, "so is a repository that lists it")
        #expect(recorder.loads[other.key] == 1, "a GitHub project without the issue is left alone")
        #expect(recorder.loads[list.key] == 1, "a list of another source is left alone, even with the same identifier")
    }

    @Test func refreshLoaded_aReminderIsFoundInTheListOfRemindersAndALocalTaskInTheLocalProject() async {
        let local = ProjectProgressReference.local(title: "Lokal")
        let recorder = Recorder()
        recorder.catalog.references = [github, list, local]
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "t-1", title: "A")], at: recorder.clock))
        recorder.answers[list.key] = .success(load([ProjectItemFact(id: "t-1", title: "B")], at: recorder.clock))
        recorder.answers[local.key] = .success(load([ProjectItemFact(id: "t-1", title: "C")], at: recorder.clock))
        let store = makeStore(recorder)
        await store.loadAll()
        await store.refreshLoaded(containingTask: TaskID(source: .reminders, rawValue: "t-1"))
        #expect([recorder.loads[github.key], recorder.loads[list.key], recorder.loads[local.key]] == [1, 2, 1])
        await store.refreshLoaded(containingTask: TaskID(source: .local, rawValue: "t-1"))
        #expect([recorder.loads[github.key], recorder.loads[list.key], recorder.loads[local.key]] == [1, 2, 2])
    }

    @Test func refreshLoaded_skipsAProjectThatWasNeverLoaded() async {
        let recorder = Recorder()
        recorder.catalog.references = [github]
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "issue-1", title: "A")], at: recorder.clock))
        let store = makeStore(recorder)
        await store.reloadCatalog()
        await store.refreshLoaded(containingTask: github1)
        #expect(recorder.loads[github.key] == nil)
    }

    @Test func refreshLoaded_showsTheNewStateOfTheCardWithoutWaitingForTheAgeLimit() async {
        let recorder = Recorder()
        recorder.catalog.references = [github]
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "issue-1", title: "A", state: .open)], at: recorder.clock))
        let store = makeStore(recorder)
        await store.loadAll()
        // The issue is completed elsewhere; the project is younger than `maxAge`, so a plain load would keep the old card.
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "issue-1", title: "A", state: .completed)], at: recorder.clock))
        await store.refreshLoaded(containingTask: github1)
        #expect(store.facts(of: github)?.facts.first?.state == .completed)
    }

    @Test(.timeLimit(.minutes(1))) func refreshLoaded_severalCompletionsAtOnceShareTheReadingsOfTheProject() async {
        let recorder = Recorder()
        recorder.catalog.references = [github]
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "issue-1", title: "A")], at: recorder.clock))
        let store = makeStore(recorder)
        await store.loadAll()
        let gate = Gate()
        recorder.gate = gate
        let tasks = (0..<5).map { _ in Task { await store.refreshLoaded(containingTask: github1) } }
        await gate.waitUntilEntered()
        // Every completion must register against the same in-flight load before it can finish.
        while store.changeRefreshCount < tasks.count { await Task.yield() }
        gate.open()
        for task in tasks { await task.value }
        #expect(recorder.loads[github.key] == 3, "one load at the start and two readings for five completions, not one reading each")
    }

    @Test(.timeLimit(.minutes(1))) func refreshLoaded_leavesACardThatIsBeingMovedToTheMove() async {
        let recorder = Recorder()
        let local = ProjectProgressReference.local(title: "Lokal")
        let fact = ProjectItemFact(id: "t-1", title: "A")
        recorder.catalog.references = [local]
        recorder.answers[local.key] = .success(ProjectFactsLoad(facts: [fact], fetchedAt: recorder.clock,
                                                               layout: ProjectFactsMapping.completionLayout(for: .local, canMove: true)))
        let gate = Gate()
        recorder.moveGate = gate
        let store = makeStore(recorder)
        await store.loadAll()
        let move = Task { await store.move(fact, in: local, to: .done) }
        await gate.waitUntilEntered()
        #expect(store.movingIDs == [TaskID(source: .local, rawValue: "t-1")])
        // The task list reports the completion while the source writes the move: the move reads the project once afterwards.
        await store.refreshLoaded(containingTask: TaskID(source: .local, rawValue: "t-1"))
        gate.open()
        _ = await move.value
        #expect(recorder.loads[local.key] == 2, "the first load and the one after the move")
    }

    @Test(.timeLimit(.minutes(1))) func reloadAfterEditing_joinsTheReadingThatTheCompletionCaused() async {
        let recorder = Recorder()
        recorder.catalog.references = [github]
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "issue-1", title: "A")], at: recorder.clock))
        let store = makeStore(recorder)
        await store.loadAll()
        // The editor of the card opens; its save completes the issue, the task list reports it and the project is read once.
        let mark = store.editMark(of: github, task: "issue-1")
        let gate = Gate()
        recorder.gate = gate
        let refreshing = Task { await store.refreshLoaded(containingTask: github1) }
        await gate.waitUntilEntered()
        // The editor closes while that reading is on its way.
        let closing = Task { await store.reloadAfterEditing(github, since: mark) }
        await settle()
        gate.open()
        await refreshing.value
        await closing.value
        #expect(recorder.loads[github.key] == 2, "the first load and one reading for the change, not one more for the closing editor")
    }

    @Test func reloadAfterEditing_withoutAChangeReadsTheProject() async {
        let recorder = Recorder()
        recorder.catalog.references = [github]
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "issue-1", title: "A")], at: recorder.clock))
        let store = makeStore(recorder)
        await store.loadAll()
        let mark = store.editMark(of: github, task: "issue-1")
        await store.reloadAfterEditing(github, since: mark)
        #expect(recorder.loads[github.key] == 2, "the editor may have changed the title or the due date")
    }

    @Test func reloadAfterEditing_theChangeOfAnotherTaskDoesNotCount() async {
        let recorder = Recorder()
        recorder.catalog.references = [github]
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "issue-1", title: "A"), ProjectItemFact(id: "issue-2", title: "B")],
                                                     at: recorder.clock))
        let store = makeStore(recorder)
        await store.loadAll()
        let mark = store.editMark(of: github, task: "issue-1")
        await store.refreshLoaded(containingTask: TaskID(source: .github, rawValue: "issue-2"))
        await store.reloadAfterEditing(github, since: mark)
        #expect(recorder.loads[github.key] == 3, "the reading for issue-2 may have come before the editor of issue-1 saved")
    }

    @Test func move_closingAnIssueReadsTheOtherLoadedProjectsThatListIt() async {
        let repository = ProjectProgressReference(kind: .gitHubRepository, id: "owner/name", title: "Repository")
        let unrelated = ProjectProgressReference(kind: .gitHubProject, id: "PVT_2", title: "Anderes Projekt")
        let recorder = Recorder()
        recorder.catalog.references = [github, repository, unrelated]
        recorder.answers[repository.key] = .success(load([card("a")], at: recorder.clock))
        recorder.answers[unrelated.key] = .success(load([card("z")], at: recorder.clock))
        let store = await boardStore(recorder, cards: [card("a"), card("b")])
        await store.reloadCatalog()
        await store.load(repository)
        await store.load(unrelated)
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_done")) == nil)
        #expect(recorder.loads[github.key] == 2, "the project of the board is read once after the write")
        #expect(recorder.loads[repository.key] == 2, "the repository lists the issue, which is closed now")
        #expect(recorder.loads[unrelated.key] == 1, "a project without the issue is left alone")
    }

    @Test func move_withoutAChangeOfTheStateLeavesTheOtherProjectsAlone() async {
        let repository = ProjectProgressReference(kind: .gitHubRepository, id: "owner/name", title: "Repository")
        let recorder = Recorder()
        recorder.catalog.references = [github, repository]
        recorder.answers[repository.key] = .success(load([card("a")], at: recorder.clock))
        let store = await boardStore(recorder, cards: [card("a")])
        await store.reloadCatalog()
        await store.load(repository)
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_progress")) == nil)
        #expect(recorder.loads[repository.key] == 1)
    }

    @Test func clearGitHub_dropsStatesAndStoredEntries() async {
        let recorder = Recorder()
        recorder.catalog.references = [github, list]
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "a", title: "A")], at: recorder.clock))
        recorder.answers[list.key] = .success(load([ProjectItemFact(id: "b", title: "B")], at: recorder.clock))
        let cache = MemoryProjectProgressCache()
        let store = makeStore(recorder, cache: cache)
        await store.loadAll()
        #expect(cache.entries.count == 1)
        store.clearGitHub()
        #expect(store.state(of: github) == .idle)
        #expect(store.facts(of: list)?.facts.map(\.id) == ["b"], "reminder lists stay")
        #expect(cache.entries.isEmpty)
        #expect(store.catalog.references == [list])
        #expect(!store.catalog.gitHubConnected)
    }

    @Test(.timeLimit(.minutes(1))) func clearGitHub_duringALoadKeepsItsResultOut() async {
        let recorder = Recorder()
        recorder.answers[github.key] = .success(load([ProjectItemFact(id: "a", title: "A")], at: recorder.clock))
        let gate = Gate()
        recorder.gate = gate
        let cache = MemoryProjectProgressCache()
        let store = makeStore(recorder, cache: cache)
        async let loading: Void = store.load(github)
        await gate.waitUntilEntered()
        store.clearGitHub()
        gate.open()
        await loading
        #expect(store.state(of: github) == .idle, "a load that started before the sign-out must not show its result")
        #expect(cache.entries.isEmpty, "and must not store it")
    }

    @Test func withoutACacheTheStoreBehavesAsBefore() async {
        let recorder = Recorder()
        recorder.answers[github.key] = .failure(.offline)
        let store = makeStore(recorder)
        await store.load(github)
        #expect(store.state(of: github) == .failed(.offline, stale: nil))
        recorder.answers[github.key] = .success(load([], at: recorder.clock))
        await store.load(github, force: true)
        if case .loaded = store.state(of: github) {} else { Issue.record("expected loaded") }
        store.clearGitHub()
        #expect(store.state(of: github) == .idle)
    }

    // MARK: Moving a card

    private static let ready = ProjectBoardOption(id: "O_ready", name: "Ready", color: .blue)
    private static let inProgress = ProjectBoardOption(id: "O_progress", name: "In progress", color: .yellow)
    private static let done = ProjectBoardOption(id: "O_done", name: "Done", color: .green)
    private static let statusField = ProjectBoardColumnField(id: "F_status", name: "Status", kind: .singleSelect, isStatus: true,
                                                             options: [ready, inProgress, done])
    private var boardLayout: ProjectBoardLayout { ProjectBoardLayout(kind: .field(Self.statusField), canMove: true) }
    private static let completionLayout = ProjectBoardLayout(kind: .completion, canMove: true)

    private func card(_ id: String, in option: ProjectBoardOption = ProjectProgressStoreTests.ready, state: ProjectItemState = .open,
                      canClose: Bool = true) -> ProjectItemFact {
        ProjectItemFact(id: id, title: id, state: state, status: option.name, projectItemID: "PVTI_\(id)",
                        values: [ProjectCardValue(fieldID: "F_status", content: .option(id: option.id, name: option.name, color: option.color))],
                        canClose: canClose, canReopen: true)
    }

    private func status(of id: String, in store: ProjectProgressStore, _ reference: ProjectProgressReference? = nil) -> String? {
        store.facts(of: reference ?? github)?.facts.first { $0.id == id }?.status
    }

    /// A store with the project loaded as a board with the given cards.
    private func boardStore(_ recorder: Recorder, cards: [ProjectItemFact], layout: ProjectBoardLayout? = nil,
                            cache: ProjectProgressCache? = nil, truncated: Bool = false) async -> ProjectProgressStore {
        recorder.answers[github.key] = .success(ProjectFactsLoad(facts: cards, isTruncated: truncated, fetchedAt: recorder.clock,
                                                                 layout: layout ?? boardLayout))
        let store = makeStore(recorder, cache: cache)
        await store.load(github)
        return store
    }

    @Test(.timeLimit(.minutes(1))) func movingCardsOnlyLocksTheMatchingTaskSource() async {
        let recorder = Recorder()
        let gate = Gate()
        recorder.moveGate = gate
        let store = await boardStore(recorder, cards: [card("a")])
        let jira = ProjectProgressReference(kind: .jira, id: "site:board:10", title: "Sprint")
        recorder.answers[jira.key] = .success(ProjectFactsLoad(facts: [card("a")], fetchedAt: recorder.clock, layout: boardLayout))
        await store.load(jira)
        async let result = store.move(card("a"), in: github, to: .option(id: "O_progress"))
        await gate.waitUntilEntered()
        let columns = ProjectBoardRules.columns(facts: [card("a")], layout: boardLayout)
        #expect(store.moveTargets(for: card("a"), in: github, columns: columns).isEmpty)
        #expect(!store.moveTargets(for: card("a"), in: jira, columns: columns).isEmpty)
        gate.open()
        #expect(await result == nil)
    }

    @Test(.timeLimit(.minutes(1))) func move_showsTheCardInTheTargetAtOnce() async {
        let recorder = Recorder()
        let gate = Gate()
        recorder.moveGate = gate
        let store = await boardStore(recorder, cards: [card("a"), card("b")])
        async let result = store.move(card("a"), in: github, to: .option(id: "O_progress"))
        await gate.waitUntilEntered()
        #expect(status(of: "a", in: store) == "In progress", "the card is in the target before the source answered")
        #expect(status(of: "b", in: store) == "Ready")
        #expect(store.movingIDs == [TaskID(source: .github, rawValue: "a")])
        gate.open()
        #expect(await result == nil)
        #expect(store.movingIDs.isEmpty)
        #expect(recorder.moves.map(\.fact.id) == ["a"] && recorder.moves.first?.stateChange == nil)
    }

    @Test(.timeLimit(.minutes(1))) func move_toDoneShowsTheIssueClosedAtOnce() async {
        let recorder = Recorder()
        let gate = Gate()
        recorder.moveGate = gate
        let store = await boardStore(recorder, cards: [card("a")])
        async let result = store.move(card("a"), in: github, to: .option(id: "O_done"))
        await gate.waitUntilEntered()
        let shown = store.facts(of: github)?.facts.first
        #expect(shown?.state == .completed && shown?.closedAt == recorder.clock && shown?.status == "Done")
        gate.open()
        #expect(await result == nil)
        #expect(recorder.moves.first?.stateChange == .close)
    }

    @Test func move_keepsFetchedAtTruncationAndLayout() async {
        let recorder = Recorder()
        let store = await boardStore(recorder, cards: [card("a")], truncated: true)
        let before = store.facts(of: github)
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_progress")) == nil)
        let after = store.facts(of: github)
        #expect(after?.fetchedAt == before?.fetchedAt && after?.isTruncated == true && after?.layout == before?.layout)
        if case .loaded = store.state(of: github) {} else { Issue.record("expected loaded") }
    }

    @Test func move_successIsStoredOnTheDevice() async {
        let recorder = Recorder()
        let cache = MemoryProjectProgressCache()
        let store = await boardStore(recorder, cards: [card("a")], cache: cache)
        cache.entries = [:]
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_progress")) == nil)
        #expect(cache.entries[github.key]?.facts.first?.status == "In progress")
    }

    @Test func move_failureRestoresOnlyThisCardAndReturnsTheReason() async {
        let recorder = Recorder()
        let store = await boardStore(recorder, cards: [card("a"), card("b")])
        recorder.moveFailure = ProjectMoveFailure.offline
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_progress")) == .offline)
        #expect(status(of: "a", in: store) == "Ready" && status(of: "b", in: store) == "Ready")
        #expect(store.facts(of: github)?.facts.first?.values.first?.content == .option(id: "O_ready", name: "Ready", color: .blue))
        #expect(store.movingIDs.isEmpty)
        #expect(recorder.loads[github.key] == 1, "a plain failure does not read the project again")
        // Another card moved meanwhile stays where it is: only this card goes back.
        recorder.moveFailure = nil
        #expect(await store.move(card("b"), in: github, to: .option(id: "O_progress")) == nil)
        recorder.moveFailure = ProjectMoveFailure.offline
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_done")) == .offline)
        #expect(status(of: "a", in: store) == "Ready" && status(of: "b", in: store) == "In progress")
    }

    @Test(.timeLimit(.minutes(1))) func move_failureKeepsAReloadThatArrivedMeanwhile() async {
        let recorder = Recorder()
        let gate = Gate()
        let store = await boardStore(recorder, cards: [card("a"), card("b")])
        recorder.moveGate = gate
        recorder.moveFailure = ProjectMoveFailure.offline
        async let result = store.move(card("a"), in: github, to: .option(id: "O_progress"))
        await gate.waitUntilEntered()
        // A reload of the project arrives while the write is under way.
        let newer = ProjectFactsLoad(facts: [card("a", in: Self.inProgress), card("b", in: Self.done), card("c")],
                                     fetchedAt: recorder.clock.addingTimeInterval(60), layout: boardLayout)
        recorder.answers[github.key] = .success(newer)
        await store.load(github, force: true)
        gate.open()
        #expect(await result == .offline)
        #expect(store.facts(of: github) == newer, "the newer state is kept as it is")
    }

    @Test func move_deniedByTheRulesSendsNothing() async {
        let recorder = Recorder()
        let store = await boardStore(recorder, cards: [card("a", canClose: false)])
        let before = store.state(of: github)
        #expect(await store.move(card("a", canClose: false), in: github, to: .option(id: "O_done")) == .cannotClose)
        #expect(recorder.moves.isEmpty && store.state(of: github) == before)
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_ready")) == .notAllowed, "the card is in this column already")
        #expect(recorder.moves.isEmpty)
    }

    @Test func move_inAReadOnlyBoardSendsNothing() async {
        let recorder = Recorder()
        let store = await boardStore(recorder, cards: [card("a")], layout: ProjectBoardLayout(kind: .field(Self.statusField), canMove: false))
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_progress")) == .notAllowed)
        #expect(recorder.moves.isEmpty)
    }

    @Test func move_withStateChangeReloadsTheProjectAfterwards() async {
        let recorder = Recorder()
        let store = await boardStore(recorder, cards: [card("a")])
        // A workflow of the project put the card in "Review" after closing: the project is read again and shows that.
        let server = ProjectFactsLoad(facts: [card("a", in: Self.done, state: .completed)], fetchedAt: recorder.clock.addingTimeInterval(30),
                                      layout: boardLayout)
        recorder.answers[github.key] = .success(server)
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_done")) == nil)
        #expect(recorder.loads[github.key] == 2)
        #expect(store.facts(of: github) == server)
    }

    @Test func move_withoutStateChangeDoesNotReload() async {
        let recorder = Recorder()
        let store = await boardStore(recorder, cards: [card("a")])
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_progress")) == nil)
        #expect(recorder.loads[github.key] == 1)
    }

    @Test func move_inTheCompletionLayoutReadsTheProjectAgain() async {
        // A repeating reminder stays open and moves on: the source does not say so, so the project is read again.
        let recorder = Recorder()
        recorder.answers[list.key] = .success(ProjectFactsLoad(facts: [ProjectItemFact(id: "r1", title: "R")], fetchedAt: recorder.clock,
                                                               layout: Self.completionLayout))
        let store = makeStore(recorder)
        await store.load(list)
        #expect(await store.move(ProjectItemFact(id: "r1", title: "R"), in: list, to: .done) == nil)
        #expect(recorder.moves.first?.to == .done)
        #expect(recorder.loads[list.key] == 2)
    }

    @Test func move_halfWrittenReloadsAndReturnsTheReason() async {
        let recorder = Recorder()
        let store = await boardStore(recorder, cards: [card("a")])
        let server = ProjectFactsLoad(facts: [card("a", in: Self.ready, state: .completed)], fetchedAt: recorder.clock.addingTimeInterval(30),
                                      layout: boardLayout)
        recorder.answers[github.key] = .success(server)
        recorder.moveFailure = ProjectMoveFailure.closedButNotMoved
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_done")) == .closedButNotMoved)
        #expect(recorder.loads[github.key] == 2)
        #expect(store.facts(of: github) == server, "what GitHub holds is shown, not a guess")
    }

    @Test(.timeLimit(.minutes(1))) func move_whileTheCardIsMovingIsIgnored() async {
        let recorder = Recorder()
        let gate = Gate()
        recorder.moveGate = gate
        let store = await boardStore(recorder, cards: [card("a")])
        async let first = store.move(card("a"), in: github, to: .option(id: "O_progress"))
        await gate.waitUntilEntered()
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_done")) == .notAllowed)
        gate.open()
        #expect(await first == nil)
        #expect(recorder.moves.count == 1)
    }

    @Test func moveTargets_listTheOtherColumnsOfALoadedBoard() async {
        let recorder = Recorder()
        let store = await boardStore(recorder, cards: [card("a")])
        let columns = ProjectBoardRules.columns(facts: store.facts(of: github)?.facts ?? [], layout: boardLayout)
        #expect(store.moveTargets(for: card("a"), in: github, columns: columns) == [.option(id: "O_progress"), .option(id: "O_done")])
    }

    @Test func moveTargets_areEmptyForAReadOnlyBoardAndForACardWithoutAnItem() async {
        let recorder = Recorder()
        let readOnly = await boardStore(recorder, cards: [card("a")], layout: ProjectBoardLayout(kind: .field(Self.statusField), canMove: false))
        let columns = ProjectBoardRules.columns(facts: readOnly.facts(of: github)?.facts ?? [], layout: readOnly.layout(of: github) ?? boardLayout)
        #expect(readOnly.moveTargets(for: card("a"), in: github, columns: columns).isEmpty)
        let writable = await boardStore(Recorder(), cards: [ProjectItemFact(id: "x", title: "X")])
        let writableColumns = ProjectBoardRules.columns(facts: writable.facts(of: github)?.facts ?? [], layout: boardLayout)
        #expect(writable.moveTargets(for: ProjectItemFact(id: "x", title: "X"), in: github, columns: writableColumns).isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func moveTargets_areEmptyWhileLoadingAfterAFailedLoadAndWhileTheCardIsWritten() async {
        let recorder = Recorder()
        let moveGate = Gate()
        let store = await boardStore(recorder, cards: [card("a"), card("b")])
        func targets(_ id: String) -> [ProjectBoardColumn.Key] {
            let columns = ProjectBoardRules.columns(facts: store.facts(of: github)?.facts ?? [], layout: boardLayout)
            return store.moveTargets(for: card(id), in: github, columns: columns)
        }
        #expect(!targets("a").isEmpty)
        // While the card is written it takes no further move; its neighbour still does.
        recorder.moveGate = moveGate
        async let moving = store.move(card("a"), in: github, to: .option(id: "O_progress"))
        await moveGate.waitUntilEntered()
        #expect(targets("a").isEmpty && !targets("b").isEmpty)
        moveGate.open()
        #expect(await moving == nil)
        recorder.moveGate = nil
        // While the project loads.
        let loadGate = Gate()
        recorder.gate = loadGate
        async let loading: Void = store.load(github, force: true)
        await loadGate.waitUntilEntered()
        #expect(targets("b").isEmpty, "loading")
        loadGate.open()
        await loading
        recorder.gate = nil
        // After a failed load with an older state.
        recorder.answers[github.key] = .failure(.offline)
        await store.load(github, force: true)
        #expect(targets("b").isEmpty, "failed, with an older state")
    }

    @Test(.timeLimit(.minutes(1))) func move_whileTheProjectIsNotLoadedReturnsNotAllowed() async {
        let recorder = Recorder()
        let gate = Gate()
        recorder.answers[github.key] = .success(ProjectFactsLoad(facts: [card("a")], fetchedAt: recorder.clock, layout: boardLayout))
        let store = makeStore(recorder)
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_progress")) == .notAllowed, "idle")
        recorder.gate = gate
        async let loading: Void = store.load(github)
        await gate.waitUntilEntered()
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_progress")) == .notAllowed, "loading")
        gate.open()
        await loading
        recorder.gate = nil
        recorder.answers[github.key] = .failure(.offline)
        await store.load(github, force: true)
        #expect(await store.move(card("a"), in: github, to: .option(id: "O_progress")) == .notAllowed, "failed, with an older state")
        #expect(recorder.moves.isEmpty)
    }

    // MARK: Status history

    @Test func statusHistory_evaluatesTheLogForTheProjectAndClosesTasksAtTheirClosingDate() {
        let recorder = Recorder()
        let now = testNow()
        let issueKey = TaskID(source: .github, rawValue: "I_1").key
        recorder.activity = [
            TaskActivityEntry(kind: .statusChanged, taskKey: issueKey, title: "A", from: "Ready", to: "In progress",
                              projectKeys: [github.key], occurredAt: now.addingTimeInterval(-3 * 86_400)),
            TaskActivityEntry(kind: .reopened, taskKey: issueKey, title: "A", projectKeys: ["gitHubProject:other"],
                              occurredAt: now.addingTimeInterval(-86_400)),
        ]
        // The issue was closed on GitHub a day after the change: the stretch in "In progress" ends there, not now.
        let closed = ProjectItemFact(id: "I_1", title: "A", closedAt: now.addingTimeInterval(-2 * 86_400), state: .completed)
        let store = makeStore(recorder)
        let range = ProjectRange(start: now.addingTimeInterval(-14 * 86_400), end: now)
        let history = store.statusHistory(of: github, facts: [closed], range: range)
        #expect(history.durations.first?.status == "In progress")
        #expect(history.durations.first?.seconds == 86_400)
        #expect(history.reopenCount == 0, "the reopening belongs to another project")
        #expect(history.loggedSince == now.addingTimeInterval(-3 * 86_400))
    }

    @Test func statusHistory_withoutALogIsEmpty() {
        let store = makeStore(Recorder())
        let now = testNow()
        #expect(store.statusHistory(of: github, facts: [], range: ProjectRange(start: now.addingTimeInterval(-86_400), end: now)).isEmpty)
    }
}
