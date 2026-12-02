import Foundation
import Observation
import TagwerkCore

/// The projects the app can show, and what is missing for the others.
struct ProjectCatalog: Equatable {
    var references: [ProjectProgressReference] = []
    /// GitHub is signed in; without it no GitHub project or repository is listed.
    var gitHubConnected = false
    /// Full access to Reminders; without it no reminder list is listed.
    var remindersAccess = false
}

/// The items of one project as loaded, with the time of loading.
struct ProjectFactsLoad: Equatable, Codable {
    var facts: [ProjectItemFact]
    /// The source stopped at its page limit; older or later items are missing.
    var isTruncated = false
    var fetchedAt: Date
}

/// Why the items of a project could not be loaded.
enum ProjectLoadFailure: Error, Equatable {
    case notConnected
    case noAccess
    case offline
    case rateLimited
    case other
}

extension ProjectProgressReference.Kind {
    /// GitHub projects and repositories: the sources whose loaded state is kept on the device.
    var isGitHub: Bool { self == .gitHubProject || self == .gitHubRepository }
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
    var facts: @MainActor (ProjectProgressReference) async throws -> ProjectFactsLoad
    /// The time recorded for the given tasks (`TaskID.key`) inside a range: planned blocks, focus sessions, measured completions. It
    /// depends on the period, so it is not part of the loaded facts. Without a source no time is known.
    var time: @MainActor (Set<String>, ProjectRange) -> ProjectTimeInputs = { _, _ in ProjectTimeInputs() }
    /// The local activity log: what the user changed through Tagwerk on this device. Without a source the log is empty.
    var activity: @MainActor () -> [TaskActivityEntry] = { [] }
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
    @ObservationIgnored private let sources: ProjectProgressSources
    @ObservationIgnored private let cache: ProjectProgressCache?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var running: [String: Task<Void, Never>] = [:]
    /// Counts the sign-outs: a load that was started before one must neither show nor store its result.
    @ObservationIgnored private var signOutCount = 0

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
        catalog = await sources.catalog()
        isCatalogLoaded = true
        // A project that left the list (closed, no longer chosen) takes its stored state with it. Without a GitHub connection the list
        // has no GitHub projects at all, which says nothing about them.
        if catalog.gitHubConnected, let cache {
            for key in cache.keys().subtracting(catalog.references.map(\.key)) { cache.remove(key: key) }
        }
    }

    /// Forgets everything of GitHub after signing out: the loaded states, the stored states and the GitHub entries of the list.
    func clearGitHub() {
        signOutCount += 1
        for key in Array(states.keys) where Self.isGitHubKey(key) { states[key] = nil }
        catalog.references.removeAll { $0.kind.isGitHub }
        catalog.gitHubConnected = false
        cache?.clear()
    }

    private static func isGitHubKey(_ key: String) -> Bool {
        ProjectProgressReference.Kind.allCases.contains { $0.isGitHub && key.hasPrefix($0.rawValue + ":") }
    }

    /// Loads one project. A result younger than `maxAge` is kept unless `force`; a load that is running is awaited, not started twice.
    func load(_ reference: ProjectProgressReference, force: Bool = false) async {
        let key = reference.key
        if let task = running[key] {
            await task.value
            return
        }
        var stale = state(of: reference).load
        // The first load of a GitHub project after a start begins with what the device kept: it counts like an earlier result, so it is
        // shown at once, loaded again when older than `maxAge`, and stays when the load fails.
        if case .idle = state(of: reference), reference.kind.isGitHub, let stored = cache?.load(key: key) {
            if !force, now().timeIntervalSince(stored.fetchedAt) < Self.maxAge {
                states[key] = .loaded(stored)
                return
            }
            stale = stored
        }
        if !force, case .loaded(let load) = state(of: reference), now().timeIntervalSince(load.fetchedAt) < Self.maxAge { return }
        states[key] = .loading(stale: stale)
        let signOutCount = signOutCount
        let task = Task { @MainActor [sources] in
            do {
                let result = try await sources.facts(reference)
                guard signOutCount == self.signOutCount else { return }
                self.states[key] = .loaded(result)
                if reference.kind.isGitHub { self.cache?.store(result, key: key) }
            } catch let failure as ProjectLoadFailure {
                guard signOutCount == self.signOutCount else { return }
                self.states[key] = .failed(failure, stale: stale)
            } catch {
                guard signOutCount == self.signOutCount else { return }
                self.states[key] = .failed(.other, stale: stale)
            }
        }
        running[key] = task
        await task.value
        running[key] = nil
    }

    /// Reads the catalog and loads every project, `concurrentLoads` at a time. Projects without a connection fail fast and show
    /// their reason in the row.
    func loadAll(force: Bool = false) async {
        await reloadCatalog()
        let references = catalog.references
        var index = 0
        while index < references.count {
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
