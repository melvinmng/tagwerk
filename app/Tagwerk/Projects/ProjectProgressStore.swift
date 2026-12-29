import Foundation
import Observation
import TagwerkCore

/// The projects the app can show, and what is missing for the others.
struct ProjectCatalog: Equatable {
    var references: [ProjectProgressReference] = []
    /// GitHub is signed in; without it no GitHub project or repository is listed.
    var gitHubConnected = false
    var jiraConnected = false
    /// Full access to Reminders; without it no reminder list is listed.
    var remindersAccess = false
}

/// The items of one project as loaded, with the time of loading.
struct ProjectFactsLoad: Equatable, Codable {
    var facts: [ProjectItemFact]
    /// The source stopped at its page limit; older or later items are missing.
    var isTruncated = false
    var fetchedAt: Date
    /// The columns and card fields of the board and whether cards may be moved (#355).
    var layout = ProjectBoardLayout.readOnlyCompletion

    init(facts: [ProjectItemFact], isTruncated: Bool = false, fetchedAt: Date, layout: ProjectBoardLayout = .readOnlyCompletion) {
        self.facts = facts
        self.isTruncated = isTruncated
        self.fetchedAt = fetchedAt
        self.layout = layout
    }

    private enum CodingKeys: String, CodingKey { case facts, isTruncated, fetchedAt, layout }

    /// A state stored by an earlier version has no layout: it reads as a board that cannot be moved until the next load.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        facts = try container.decode([ProjectItemFact].self, forKey: .facts)
        isTruncated = try container.decodeIfPresent(Bool.self, forKey: .isTruncated) ?? false
        fetchedAt = try container.decode(Date.self, forKey: .fetchedAt)
        layout = try container.decodeIfPresent(ProjectBoardLayout.self, forKey: .layout) ?? .readOnlyCompletion
    }
}

/// Why the items of a project could not be loaded.
enum ProjectLoadFailure: Error, Equatable {
    case jira(JiraFailure)
    case notConnected
    case noAccess
    case offline
    case rateLimited
    case other
}

extension ProjectProgressReference.Kind {
    /// GitHub projects and repositories: the sources whose loaded state is kept on the device.
    var isGitHub: Bool { self == .gitHubProject || self == .gitHubRepository }

    /// The source of the tasks the project lists; a card of the project has the `rawValue` of its `TaskID` as `ProjectItemFact.id`.
    var taskSource: TaskSource {
        switch self {
        case .jira: .jira
        case .gitHubProject, .gitHubRepository: .github
        case .remindersList: .reminders
        case .local: .local
        }
    }
}

/// Keeps the loaded items of the GitHub projects and repositories on the device, so the project progress shows them after a restart
/// without a connection. Reminders and local tasks are read on the device anyway and never stored here.
@MainActor
protocol ProjectProgressCache: AnyObject {
    /// The stored state of a project (`ProjectProgressReference.key`); `nil` when none was stored or it cannot be read any more.
    func load(key: String) -> ProjectFactsLoad?
    /// Replaces the stored state of a project.
    func store(_ load: ProjectFactsLoad, key: String)
    func remove(key: String)
    /// The keys of all stored projects.
    func keys() -> Set<String>
    func clear()
}

/// Where the project progress gets its data: the list of projects and the items of one project. Closures, so the store runs without
/// EventKit and the network in tests and in the UI test mode.
struct ProjectProgressSources {
    var catalog: @MainActor () async -> ProjectCatalog
    var jiraCache: @MainActor () -> JiraCache? = { nil }
    var facts: @MainActor (ProjectProgressReference) async throws -> ProjectFactsLoad
    /// The time recorded for the given tasks (`TaskID.key`) inside a range: planned blocks, focus sessions, measured completions. It
    /// depends on the period, so it is not part of the loaded facts. Without a source no time is known.
    var time: @MainActor (Set<String>, ProjectRange) -> ProjectTimeInputs = { _, _ in ProjectTimeInputs() }
    /// The local activity log: what the user changed through Tagwerk on this device. Without a source the log is empty.
    var activity: @MainActor () -> [TaskActivityEntry] = { [] }
    /// Writes the move of one card (#355). Throws `ProjectMoveFailure`; anything else is mapped to one.
    var move: @MainActor (ProjectProgressReference, ProjectBoardMove, ProjectBoardLayout) async throws -> Void
        = { _, _, _ in throw ProjectMoveFailure.notAllowed }
}

/// Loads and keeps the items of the projects for the overview and the project pages. One instance lives in the app environment, so a
/// page opened from the global search finds what the overview loaded a moment ago, and the other way round.
@MainActor
@Observable
final class ProjectProgressStore {
    enum LoadState: Equatable {
        case idle
        /// A load is running; `stale` is what the device or an earlier load had, if anything.
        case loading(stale: ProjectFactsLoad?)
        case loaded(ProjectFactsLoad)
        /// Loading failed; `stale` is the earlier result, if there is one.
        case failed(ProjectLoadFailure, stale: ProjectFactsLoad?)

        /// The items to show: the loaded ones, or the earlier ones while a load runs or after a failed reload.
        var load: ProjectFactsLoad? {
            switch self {
            case .loaded(let load): load
            case .failed(_, let stale), .loading(let stale): stale
            case .idle: nil
            }
        }
    }

    /// Age after which opening a page loads a project again.
    static let maxAge: TimeInterval = 5 * 60
    /// How many GitHub projects load at the same time in the overview (the requests are cheap, but a phone should not open 20 at once).
    static let concurrentLoads = 2

    private(set) var catalog = ProjectCatalog()
    private(set) var isCatalogLoaded = false
    private(set) var states: [String: LoadState] = [:]
    /// The cards (`ProjectItemFact.id`) whose move is being written; they show a progress indicator and take no further move.
    private(set) var movingIDs: Set<TaskID> = []
    @ObservationIgnored private let sources: ProjectProgressSources
    @ObservationIgnored private let cache: ProjectProgressCache?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var running: [String: Task<Void, Never>] = [:]
    /// Advances when a project load starts, even if it finishes before a waiting caller resumes.
    @ObservationIgnored private var loadGenerations: [String: Int] = [:]
    /// Counts the sign-outs: a load that was started before one must neither show nor store its result.
    @ObservationIgnored private var signOutCounts: [TaskSource: Int] = [:]
    /// How many readings a change of a task has caused, and the number of the latest one per project (`changeMark`).
    @ObservationIgnored private(set) var changeRefreshCount = 0
    @ObservationIgnored private var changeRefreshes: [String: ChangeRefresh] = [:]

    init(sources: ProjectProgressSources, cache: ProjectProgressCache? = nil, now: @escaping () -> Date = Date.init) {
        self.sources = sources
        self.cache = cache
        self.now = now
    }

    func state(of reference: ProjectProgressReference) -> LoadState { states[reference.key] ?? .idle }

    /// The items of a project that are loaded or stale, in the order the sources delivered them.
    func facts(of reference: ProjectProgressReference) -> ProjectFactsLoad? { state(of: reference).load }

    /// What the app recorded about time for the tasks of a project in `range`; read on the device, no request.
    func timeInputs(taskKeys: Set<String>, range: ProjectRange) -> ProjectTimeInputs {
        sources.time(taskKeys, range)
    }

    /// The status history of a project in `range`, evaluated from the local activity log and the items as loaded (a task closed outside
    /// Tagwerk stops spending time in its last Status). Read on the device, no request.
    func statusHistory(of reference: ProjectProgressReference, facts: [ProjectItemFact], range: ProjectRange) -> ProjectStatusHistory {
        ProjectStatusHistoryRules.make(entries: sources.activity(), projectKey: reference.key, range: range,
                                       closedAt: ProjectFactsMapping.closedDates(of: reference.kind, facts: facts), now: now())
    }

    func reloadCatalog() async {
        let initialCounts = signOutCounts
        let result = await sources.catalog()
        guard initialCounts == signOutCounts else { return }
        let availableJiraKeys = Set(result.references.filter { $0.kind == .jira }.map(\.key))
        let previousJiraKeys = Set(catalog.references.filter { $0.kind == .jira }.map(\.key))
        for key in previousJiraKeys.subtracting(availableJiraKeys) {
            running[key]?.cancel()
            running[key] = nil
            states[key] = nil
            sources.jiraCache()?.forgetBoard(key)
        }
        if result.gitHubConnected {
            let available = Set(result.references.map(\.key))
            for reference in catalog.references where reference.kind.isGitHub && !available.contains(reference.key) {
                running[reference.key]?.cancel()
                running[reference.key] = nil
                states[reference.key] = nil
            }
        }
        catalog = result
        isCatalogLoaded = true
        // A project that left the list (closed, no longer chosen) takes its stored state with it. Without a GitHub connection the list
        // has no GitHub projects at all, which says nothing about them.
        if catalog.gitHubConnected, let cache {
            for key in cache.keys().subtracting(catalog.references.map(\.key)) { cache.remove(key: key) }
        }
    }

    /// Forgets everything of GitHub after signing out: the loaded states, the stored states and the GitHub entries of the list.
    func clearGitHub() {
        signOutCounts[.github, default: 0] += 1
        for key in Array(states.keys) where Self.isGitHubKey(key) { states[key] = nil }
        catalog.references.removeAll { $0.kind.isGitHub }
        catalog.gitHubConnected = false
        cache?.clear()
    }

    func clearJira() {
        signOutCounts[.jira, default: 0] += 1
        for key in Array(states.keys) where key.hasPrefix("jira:") {
            running[key]?.cancel()
            running[key] = nil
            states[key] = nil
        }
        catalog.references.removeAll { $0.kind == .jira }
        catalog.jiraConnected = false
    }

    /// Losing read access is neither a deletion nor a completion. Keep all other cards and their local plans.
    func removeInaccessibleIssue(_ id: TaskID) {
        guard id.source == .jira else { return }
        for key in Array(states.keys) where key.hasPrefix("jira:") {
            guard var load = states[key]?.load, load.facts.contains(where: { $0.id == id.rawValue }) else { continue }
            running[key]?.cancel()
            running[key] = nil
            load.facts.removeAll { $0.id == id.rawValue }
            if case .failed(let reason, _) = states[key] { states[key] = .failed(reason, stale: load) }
            else { states[key] = .loaded(load) }
        }
    }

    private static func isGitHubKey(_ key: String) -> Bool {
        ProjectProgressReference.Kind.allCases.contains { $0.isGitHub && key.hasPrefix($0.rawValue + ":") }
    }

    /// The layout of the board of a project; `nil` while nothing is known of it.
    func layout(of reference: ProjectProgressReference) -> ProjectBoardLayout? { state(of: reference).load?.layout }

    /// Loads the projects again that are shown and list the task `id`, after completion, reopening or an assignment change (the task
    /// list, the editor, the plan, the search, the assistant functions, "Rückgängig"). A project that is open would otherwise show the
    /// old state of the card until it is read again, up to `maxAge` later. Only the projects of the source of the task that are loaded and
    /// list it are read (one request per GitHub project); the others stay as they are. A card that is being moved from the board is
    /// left to that move, which reads the project again itself.
    func refreshLoaded(containingTask id: TaskID) async {
        guard !movingIDs.contains(id) else { return }
        await refreshLoaded(source: id.source, rawValue: id.rawValue)
    }

    private func refreshLoaded(source: TaskSource, rawValue: String, except excluded: String? = nil) async {
        let references = catalog.references.filter { reference in
            guard reference.kind.taskSource == source, reference.key != excluded,
                  let loaded = state(of: reference).load else { return false }
            return loaded.facts.contains { $0.id == rawValue }
        }
        guard !references.isEmpty else { return }
        // Counted before the first suspension, so a page that closes right after the change can tell that the reading is on its way.
        changeRefreshCount += 1
        for reference in references { changeRefreshes[reference.key] = ChangeRefresh(count: changeRefreshCount, rawValue: rawValue) }
        for reference in references { await load(reference, force: true) }
    }

    /// The latest reading of a project that a change of a task caused: its number and the task (`TaskID.rawValue`).
    private struct ChangeRefresh {
        let count: Int
        let rawValue: String
    }

    /// What `reloadAfterEditing` needs to know about the moment an editor opened.
    struct EditMark {
        fileprivate let count: Int
        fileprivate let rawValue: String
    }

    /// The moment an editor opens for the task `rawValue` (`TaskID.rawValue`) of a project.
    func editMark(of reference: ProjectProgressReference, task rawValue: String) -> EditMark {
        EditMark(count: changeRefreshes[reference.key]?.count ?? 0, rawValue: rawValue)
    }

    /// Reads a project after the editor of one of its cards closed, unless the completion or reopening that the editor made has caused
    /// a reading of the project since `mark`: that reading has the state the editor left, and a second one would be a second request for
    /// the same change. A change of another task does not count (it may have been read before the editor saved). A running reading is
    /// awaited.
    func reloadAfterEditing(_ reference: ProjectProgressReference, since mark: EditMark) async {
        guard let refresh = changeRefreshes[reference.key], refresh.count > mark.count, refresh.rawValue == mark.rawValue else {
            await load(reference, force: true)
            return
        }
        if let task = running[reference.key] { await task.value }
    }

    /// Loads one project. A result younger than `maxAge` is kept unless `force`; a load that is running is awaited, not started twice.
    /// A forced call that finds a load running still reads the project again afterwards, because the running load may have started
    /// before the change the caller wants to see. Forced calls that wait for the same load share that one reload.
    func load(_ reference: ProjectProgressReference, force: Bool = false) async {
        let key = reference.key
        if let task = running[key] {
            let generation = loadGenerations[key]
            await task.value
            guard force else { return }
            // A newer load covers this forced request, including when that load has already finished.
            if loadGenerations[key] != generation {
                if let newer = running[key] { await newer.value }
                return
            }
        }
        var stale = state(of: reference).load
        // The first load of a GitHub project after a start begins with what the device kept: it counts like an earlier result, so it is
        // shown at once, loaded again when older than `maxAge`, and stays when the load fails.
        if case .idle = state(of: reference), reference.kind == .jira { stale = sources.jiraCache()?.board(key) }
        if case .idle = state(of: reference), reference.kind.isGitHub, let stored = cache?.load(key: key) {
            if !force, now().timeIntervalSince(stored.fetchedAt) < Self.maxAge {
                states[key] = .loaded(stored)
                return
            }
            stale = stored
        }
        if !force, case .loaded(let load) = state(of: reference), now().timeIntervalSince(load.fetchedAt) < Self.maxAge { return }
        states[key] = .loading(stale: stale)
        let source = reference.kind.taskSource
        let signOutCount = signOutCounts[source]
        let task = Task { @MainActor [sources] in
            do {
                let result = try await sources.facts(reference)
                guard signOutCount == self.signOutCounts[source], !Task.isCancelled else { return }
                self.states[key] = .loaded(result)
                if reference.kind.isGitHub { self.cache?.store(result, key: key) }
                if reference.kind == .jira { sources.jiraCache()?.storeBoard(result, key: key) }
            } catch is CancellationError {
                guard signOutCount == self.signOutCounts[source], self.running[key] != nil else { return }
                self.states[key] = stale.map { .loaded($0) }
            } catch let failure as ProjectLoadFailure {
                guard signOutCount == self.signOutCounts[source], !Task.isCancelled else { return }
                if reference.kind == .jira, case .jira(let reason) = failure,
                   [.access, .missing, .expired].contains(reason) {
                    sources.jiraCache()?.forgetBoard(key)
                    stale = nil
                }
                self.states[key] = .failed(failure, stale: stale)
            } catch {
                guard signOutCount == self.signOutCounts[source], !Task.isCancelled else { return }
                self.states[key] = .failed(.other, stale: stale)
            }
        }
        loadGenerations[key, default: 0] += 1
        running[key] = task
        await task.value
        // A forced call that waited for this load may have registered the next one already; that one stays.
        if running[key] == task { running[key] = nil }
    }

    // MARK: Moving a card

    /// The columns a card can be moved to right now: what the rules allow for the board, and none while `move` would refuse the card
    /// (the project is loading or shows an older state after a failed load, or the card is being written). The menu, the VoiceOver
    /// actions and the dragging of a card all ask this, so no way offers a move the store rejects.
    func moveTargets(for fact: ProjectItemFact, in reference: ProjectProgressReference, columns: [ProjectBoardColumn]) -> [ProjectBoardColumn.Key] {
        let id = TaskID(source: reference.kind.taskSource, rawValue: fact.id)
        guard case .loaded(let load) = state(of: reference), !movingIDs.contains(id) else { return [] }
        return ProjectBoardRules.targets(for: fact, in: columns, layout: load.layout)
    }

    /// Moves a card to another column (#355). The card changes its column at once and is locked while the source writes. Returns `nil`
    /// when the move is written, otherwise the reason; then only this card is put back, and nothing else of the project changes. A
    /// move that GitHub took half (closed but not moved, moved but still closed) reads the project again instead.
    ///
    /// Only a project in the state `.loaded` takes a move: not during a load and not with an old state after a failed load (rule 8).
    /// After a move that changes the state of the issue, and after every move in the completion layout (a repeating reminder stays
    /// open and moves on), the project is read again, because workflows of the project can change the status. A move that reopens an
    /// issue into another column than the start column ("Ready") returns only after the source has watched the item for the workflow
    /// "Item reopened" and written the chosen column again if the workflow replaced it (usually a few seconds, at most about 15 s); the
    /// card stays locked and shown in the target column meanwhile, and the read that follows shows the settled state.
    func move(_ fact: ProjectItemFact, in reference: ProjectProgressReference, to target: ProjectBoardColumn.Key) async -> ProjectMoveFailure? {
        let key = reference.key
        let id = TaskID(source: reference.kind.taskSource, rawValue: fact.id)
        let signOutCount = signOutCounts[id.source]
        guard case .loaded(let before) = state(of: reference), !movingIDs.contains(id) else { return .notAllowed }
        let original = before.facts.first { $0.id == fact.id } ?? fact
        let move: ProjectBoardMove
        do {
            move = try ProjectBoardRules.move(original, to: target, layout: before.layout)
        } catch {
            return ProjectMoveFailure(error)
        }
        guard move.route(reference: reference, layout: before.layout) != nil else { return .notAllowed }

        var shown = before
        shown.facts = ProjectBoardRules.applying(move, to: before.facts, layout: before.layout, now: now())
        states[key] = .loaded(shown)
        movingIDs.insert(id)
        var failure: ProjectMoveFailure?
        do {
            try await sources.move(reference, move, before.layout)
        } catch {
            failure = ProjectMoveFailure(error)
        }
        movingIDs.remove(id)
        guard signOutCount == signOutCounts[id.source] else { return .notAllowed }

        if let failure {
            if failure.isHalfWritten || reference.kind == .jira {
                await reloadAfterWrite(reference)
            } else {
                // Only this card goes back, and only while the shown state is the one of the move: a load that arrived meanwhile wins.
                updateLoad(of: key) { load in
                    guard load.fetchedAt == before.fetchedAt, let index = load.facts.firstIndex(where: { $0.id == original.id }) else { return }
                    load.facts[index] = original
                }
            }
            return failure
        }
        if reference.kind.isGitHub, case .loaded(let load) = states[key] { cache?.store(load, key: key) }
        var isCompletion = false
        if case .completion = before.layout.kind { isCompletion = true }
        if move.stateChange != nil || isCompletion || reference.kind == .jira { await reloadAfterWrite(reference) }
        // The move closed or reopened the issue: its card in the other loaded projects (a second project, the repository) changes too.
        // A move in the completion layout goes through the task list, which reports it to `refreshLoaded(containingTask:)` itself.
        if (move.stateChange != nil && reference.kind.isGitHub) || reference.kind == .jira {
            await refreshLoaded(source: reference.kind.taskSource, rawValue: fact.id, except: key)
        }
        return nil
    }

    /// Reads the project again after a write. A load that started before the write could still answer with the old state, so a
    /// running one is awaited first.
    private func reloadAfterWrite(_ reference: ProjectProgressReference) async {
        if let task = running[reference.key] { await task.value }
        await load(reference, force: true)
    }

    /// Changes the items that are shown for a project, whatever the state: the loaded ones or the older ones while a load runs.
    private func updateLoad(of key: String, _ change: (inout ProjectFactsLoad) -> Void) {
        switch states[key] {
        case .loaded(var load)?:
            change(&load)
            states[key] = .loaded(load)
        case .loading(var stale?)?:
            change(&stale)
            states[key] = .loading(stale: stale)
        case .failed(let failure, var stale?)?:
            change(&stale)
            states[key] = .failed(failure, stale: stale)
        default: break
        }
    }

    /// Reads the catalog and loads every project, `concurrentLoads` at a time. Projects without a connection fail fast and show
    /// their reason in the row.
    func loadAll(force: Bool = false) async {
        await reloadCatalog()
        let references = catalog.references
        var index = 0
        while index < references.count && !Task.isCancelled {
            let batch = references[index..<min(index + Self.concurrentLoads, references.count)]
            let tasks = batch.map { reference in Task { await self.load(reference, force: force) } }
            for task in tasks { await task.value }
            index += Self.concurrentLoads
        }
    }

    // MARK: Entry row

    /// "5 Projekte · 1 ruht" from what is loaded; `nil` while nothing was loaded yet. Reads no source, so showing the entry row never
    /// starts a request.
    func entrySubtitle(calendar: Calendar) -> String? {
        let summaries = catalog.references.compactMap { reference -> ProjectSummary? in
            guard let load = facts(of: reference) else { return nil }
            return ProjectProgress.summary(facts: load.facts, period: .fourWeeks, now: now(), calendar: calendar)
        }
        guard !summaries.isEmpty else { return nil }
        let resting = summaries.filter { if case .resting = $0.trend { true } else { false } }.count
        let projects = String(localized: "\(summaries.count) Projekte")
        return resting > 0 ? projects + " · " + String(localized: "ruhend: \(resting)") : projects
    }
}
