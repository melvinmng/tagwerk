import Foundation
import GitHubKit
import Observation
import TagwerkCore
import TagwerkTelemetry

/// Source filter of the task list.
enum TaskFilter: CaseIterable, Hashable {
    case all, reminders, remote, local

    var title: String {
        switch self {
        case .all: String(localized: "Alle")
        case .reminders: String(localized: "Erinnerungen")
        case .remote: "Remote"
        case .local: String(localized: "Lokal")
        }
    }

    /// Source preselected by "＋": the filtered source, or Reminders for "Alle"; Local if unavailable.
    func creationTarget(available: Set<TaskSource>) -> TaskSource {
        let preferred: TaskSource = switch self {
        case .all, .reminders: .reminders
        case .remote: available.contains(.github) ? .github : .jira
        case .local: .local
        }
        return available.contains(preferred) ? preferred : .local
    }

    var sources: Set<TaskSource> {
        switch self {
        case .all: Set(TaskSource.allCases)
        case .reminders: [.reminders]
        case .remote: [.github, .jira]
        case .local: [.local]
        }
    }
}

/// Load state of one source.
enum SourceState: Equatable {
    case loaded, noAccess, failed(String)
    /// The sign-in ended; the source was removed until the user signs in again.
    case signedOut
    /// Shown from the offline cache with the time of the cached data and, for errors other than a
    /// missing connection, the reason.
    case offline(since: Date, reason: String? = nil)

    var isOffline: Bool {
        if case .offline = self { return true }
        return false
    }
}

extension Calendar {
    /// Calendar used for all date logic: Gregorian, week starting on Monday. The time zone follows
    /// system changes while the app runs, so "today" stays correct after travelling.
    static var tagwerk: Calendar { tagwerk(locale: .current) }

    /// The locale only names things (weekdays, months); the week rules stay Monday first and ISO 8601 numbering
    /// (week 1 holds the first Thursday), because the locale would otherwise change "KW" around New Year (en_US: 1 day).
    static func tagwerk(locale: Locale) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }
}

/// State and actions of the task list across all sources.
@MainActor
@Observable
final class TaskListModel {
    var filter: TaskFilter = .all
    var remoteFilter: TaskSource?

    var remoteSources: [TaskSource] {
        [.github, .jira].filter { provider(for: $0) != nil }
    }

    /// Read the published session directly. Choosing a profile or dismissing a draft never changes the list.
    @ObservationIgnored weak var focusTimer: FocusTimerModel?
    @ObservationIgnored var focusSourceAllowed: (TaskSource) -> Bool = { _ in true }

    var activeTaskProfile: (name: String, filter: FocusTaskFilter)? {
        guard let profile = focusTimer?.session?.profile, let criteria = profile.taskFilter, !criteria.isEmpty else { return nil }
        return (profile.name, criteria)
    }

    /// The manual selection also limits project summaries. A session must never broaden that access.
    var manualSources: Set<TaskSource> {
        if filter == .remote, remoteSources.count > 1, let remoteFilter, remoteFilter.isRemote { return [remoteFilter] }
        return filter.sources
    }

    var shownSources: Set<TaskSource> {
        guard let criteria = activeTaskProfile?.filter else { return manualSources }
        let sources = criteria.sources.isEmpty ? Set(TaskSource.allCases) : criteria.sources
        return sources.filter { focusSourceAllowed($0) }
    }

    /// Navigation may reset the manual picker only when that picker owns the list.
    func revealAllSources() {
        if activeTaskProfile == nil { filter = .all }
    }

    /// Only list rows use this projection. Planning, reminder scheduling and inboxes still see the full inventory.
    var listItems: [TaskItem] {
        if let profile = activeTaskProfile { return focusItems(matching: profile.filter) }
        let sources = manualSources
        return items.filter { sources.contains($0.id.source) }
    }

    private var readableFocusSources: Set<TaskSource> {
        Set(TaskSource.allCases.filter { focusSourceAllowed($0) && isShown($0) })
    }

    func focusItems(matching criteria: FocusTaskFilter) -> [TaskItem] {
        let readable = readableFocusSources
        return items.filter { readable.contains($0.id.source) && criteria.matches($0) }
    }

    /// Resolve titles only from currently readable rows, without loading a provider or retaining names after sign-out.
    func focusProjectNames(for keys: Set<String>) -> [String] {
        let readable = readableFocusSources
        var names: [String: String] = [:]
        for item in items where readable.contains(item.id.source) {
            for (key, container) in zip(ProjectProgressReference.keys(of: item), [item.container] + item.subContainers)
                where keys.contains(key) {
                names[key] = container.name
            }
        }
        return keys.map { names[$0] ?? String(localized: "Unbekanntes Projekt") }.sorted()
    }

    func creationTarget(available: Set<TaskSource>) -> TaskSource {
        if filter == .remote, let remoteFilter, remoteSources.count > 1 {
            return available.contains(remoteFilter) ? remoteFilter : .local
        }
        return filter.creationTarget(available: available)
    }
    private(set) var items: [TaskItem] = []
    /// What each task row says about reminders (plan g1, ER4b), by task key: only tasks whose list differs from the default.
    /// Rebuilt after a reload, after a task was written and after the editor saved reminders (`refreshReminderMarks`).
    private(set) var reminderMarks: [String: ReminderMark] = [:]
    /// The stored reminder lists and the defaults the marks are computed from; set by the app environment.
    @ObservationIgnored var reminderMarkInputs: (() -> (overrides: [String: [ReminderOverride]], defaults: ReminderDefaults))?
    /// The waiting marks of the listed tasks, by task key. Rebuilt after a reload, after a write and when the store changes
    /// (`refreshWaitingMarks`). A mark never changes `items`; the derived views `activeItems` and `dormantItems` read it.
    private(set) var waitingMarks: [String: WaitingInfo] = [:]
    /// Marks whose task is not listed (gone from its source or handed over), of the sources that are shown (loaded or offline).
    private(set) var detachedWaitingMarks: [WaitingMarkValue] = []
    /// The stored marks the derived values are computed from; set by the app environment. Without it nothing waits.
    @ObservationIgnored var blockerContact: (String) -> (id: String, name: String)? = { _ in nil }
    @ObservationIgnored var waitingInputs: (() -> [WaitingMarkValue])?
    private(set) var sourceStates: [TaskSource: SourceState] = [:]
    private(set) var lastCompleted: TaskItem?
    /// Identifies the offer of "Rückgängig" that `lastCompleted` belongs to. A new completion gets a new token even when it completes
    /// the same task again (a repeating task stays open and keeps its identity), so the capsule restarts and an older capsule's timer
    /// cannot close the newer one.
    private(set) var undoToken = UUID()
    /// `undoToken` while a completion can be undone, otherwise `nil`: the value the capsule animates on.
    var undoOffer: UUID? { lastCompleted == nil ? nil : undoToken }
    /// Task to scroll to and mark briefly after "Aufgabe zeigen" (design §13.8 G3).
    private(set) var highlightedTaskID: TaskID?
    private(set) var lastError: String?
    /// Issue that just left the lists because the user is not assigned to it; shown as the "Vergeben" capsule.
    private(set) var lastHandedOver: HandedOverNotice?
    /// Sources whose current load has not finished yet.
    private(set) var loadingSources: Set<TaskSource> = []
    /// A temporarily removed row cannot establish that its inbox is empty.
    private(set) var pendingCompletions = Set<TaskID>()
    /// When each source last answered live (state `.loaded`). Cache-only answers, failures and sign-outs clear the entry,
    /// so the app never mistakes old data for a fresh load.
    private(set) var lastLoaded: [TaskSource: Date] = [:]

    private(set) var providers: [any TaskProvider]
    /// Sources whose sign-in ended; their state stays visible until they are registered again.
    private var signedOutSources: Set<TaskSource> = []
    /// Load generation per source; results of older loads are discarded.
    @ObservationIgnored private var generations: [TaskSource: Int] = [:]
    /// Active load generations per source so stale loads still clear `loadingSources` in `defer`.
    @ObservationIgnored private var activeLoads: [TaskSource: Set<Int>] = [:]
    /// Called once when a source reports that its sign-in ended.
    @ObservationIgnored var onSignedOut: ((TaskSource) -> Void)?
    @ObservationIgnored var onIssueAccessLost: ((TaskID) -> Void)?
    /// Called after a task was completed (`true`) or reopened (`false`) through Tagwerk.
    @ObservationIgnored var onCompletionChanged: ((TaskID, Bool) async -> Void)?
    /// A task was completed, with the item as written and the moment (effort measuring, plan P3). Runs before
    /// `onCompletionChanged`, so a time block is cut before the plan reads the calendar again. Also called for a
    /// repeating task that stays open with its next occurrence.
    @ObservationIgnored var onCompletedItem: ((TaskItem, Date) async -> Void)?
    /// Called with the changes the user made to a task through Tagwerk (created, completed, reopened, status, due date): the local
    /// activity log of the project progress (#332).
    @ObservationIgnored var onActivity: (([TaskActivityEntry]) -> Void)?
    /// Called with the entries the completion had written when it is undone, so the log does not keep a completion that was taken back.
    @ObservationIgnored var onActivityReverted: (([TaskActivityEntry]) -> Void)?
    /// What the completion offered for "Rückgängig" wrote to the activity log.
    @ObservationIgnored private var completionActivity: [TaskActivityEntry] = []
    /// The due date a repeating reminder had before it was completed. The source advances the same reminder to its next occurrence and
    /// keeps it open, so "Rückgängig" has to write this date back.
    @ObservationIgnored private var completionDueToRestore: DueDate??
    /// The hooks of the latest completion, which run one after the other; "Rückgängig" waits for them.
    @ObservationIgnored private var completionHooks: Task<Void, Never>?
    /// The write of the latest completion, chained behind the one before. The capsule appears and the row goes before the write
    /// has ended, so "Rückgängig" waits for this task: it needs the item as written and the due date to put back.
    @ObservationIgnored private var completionWrite: Task<TaskItem?, Never>?
    /// The offer whose capsule ran out while its completion was still being written; it must not become undoable afterwards.
    @ObservationIgnored private var expiredWhileWriting: UUID?
    /// A completion is shown to the user as an offer of "Rückgängig" (the central capsule): the title and the token of the offer.
    struct UndoOffer: Equatable {
        let token: UUID
        let title: String
    }
    /// Called when a completion starts (before it is written) or an offer is made for a task that was written already.
    @ObservationIgnored var onUndoOffered: ((UndoOffer) -> Void)?
    /// Called after a completion failed and its row came back: the plan dropped the planned day with the row and puts it back.
    @ObservationIgnored var onCompletionFailed: ((TaskID) async -> Void)?
    /// Called when a completion failed: the offer with this token is void.
    @ObservationIgnored var onUndoWithdrawn: ((UUID) -> Void)?
    /// Called with the notice "Vergeben" (and its siblings) when an issue left the user's lists.
    @ObservationIgnored var onHandedOverNotice: ((HandedOverNotice) -> Void)?
    /// Called after a written task left the user's lists (handed over to others), so planning can clean up.
    @ObservationIgnored var onHandedOver: ((TaskID) async -> Void)?
    /// Reconcile boards after the task list has applied a confirmed assignee change.
    @ObservationIgnored var onAssignmentChanged: ((TaskID) -> Void)?
    /// Called with the complete, live list of a source when its load finished (state `.loaded`; never for an offline cache, a failure,
    /// a missing access or a stale load). The waiting marks of tasks missing from it are detached.
    @ObservationIgnored var onSourceLoadedLive: ((TaskSource, [TaskItem]) -> Void)?
    /// Called after a task was deleted through Tagwerk (GitHub: closed as not planned).
    @ObservationIgnored var onDeleted: ((TaskID) -> Void)?
    /// Called whenever a written task leaves the user's lists (handed over, in no project, done in the selection), on every path.
    @ObservationIgnored var onUnlisted: ((TaskItem, UnlistedReason) -> Void)?
    @ObservationIgnored let confirmedBatches: ConfirmedTaskBatchService
    let now: () -> Date
    let calendar: Calendar

    init(providers: [any TaskProvider], now: @escaping () -> Date = Date.init, calendar: Calendar = .tagwerk) {
        self.providers = providers
        self.confirmedBatches = ConfirmedTaskBatchService(now: now)
        self.now = now
        self.calendar = calendar
        for provider in providers { observeJira(provider) }
    }

    private func observeJira(_ provider: any TaskProvider) {
        guard let jira = provider as? JiraTaskProvider else { return }
        jira.onSessionEnded = { [weak self, weak jira] in
            guard let self, let jira, (self.provider(for: .jira) as? JiraTaskProvider) === jira else { return }
            self.signOut(.jira)
        }
        jira.onIssueAccessLost = { [weak self, weak jira] id in
            guard let self, let jira, (self.provider(for: .jira) as? JiraTaskProvider) === jira else { return }
            self.nextGeneration(for: .jira)
            self.items.removeAll { $0.id == id }
            for index in self.items.indices where self.items[index].id.source == .jira && self.items[index].epic?.id == id.rawValue {
                self.items[index].epic = nil
            }
            if self.lastCompleted?.id == id { self.withdrawUndo() }
            if self.lastHandedOver?.id == id { self.dismissHandedOver() }
            self.refreshReminderMarks()
            self.refreshWaitingMarks()
            self.onIssueAccessLost?(id)
        }
    }

    /// Filters offered in the list; GitHub only appears once a GitHub source is registered.
    var availableFilters: [TaskFilter] {
        let registered = Set(providers.map(\.source))
        return TaskFilter.allCases.filter { $0 == .all || !$0.sources.isDisjoint(with: registered) }
    }

    /// The date sections. Resting tasks and due follow-ups are not in them; they stand in "Warte auf" and "Nachfassen"
    /// (`waitingItems`, `followUpItems`), so every task shows up once.
    var sections: [(TaskSection, [TaskItem])] {
        let today = waitingToday
        let rows = listItems
        let visible = waitingMarks.isEmpty ? rows : rows.filter { item in
            let state = waitingState(of: item, today: today)
            return state != .dormant && state != .followUpDue
        }
        return groupedSections(visible, now: now(), calendar: calendar)
    }

    /// Open tasks without the resting ones: what every "today" place reads. Without waiting marks this is `items`.
    var activeItems: [TaskItem] { activeItems(in: items) }

    /// Apply the same waiting rules when a planning read supplies fresher reminder due dates.
    func activeItems(in items: [TaskItem]) -> [TaskItem] {
        guard !waitingMarks.isEmpty else { return items }
        let today = waitingToday
        return items.filter { waitingState(of: $0, today: today) != .dormant }
    }

    /// The resting tasks (a mark whose follow-up day and own due day lie ahead), in the order of `items`.
    var dormantItems: [TaskItem] {
        guard !waitingMarks.isEmpty else { return [] }
        let today = waitingToday
        return items.filter { waitingState(of: $0, today: today) == .dormant }
    }

    /// State of a task with respect to its mark. Reads the clock on every call, so a day change needs no reload.
    func waitingState(of item: TaskItem) -> WaitingState {
        waitingState(of: item, today: waitingToday)
    }

    var waitingToday: PlanDay { PlanDay(date: now(), calendar: calendar) }

    func waitingState(of item: TaskItem, today: PlanDay) -> WaitingState {
        WaitingRule.state(of: waitingMarks[item.id.key], due: item.due, today: today)
    }

    /// Every registered source finished loading with its data (live or cached); the widget plan may be rewritten.
    var allSourcesSettled: Bool {
        guard loadingSources.isEmpty, !providers.isEmpty else { return false }
        return providers.allSatisfy { provider in
            switch sourceStates[provider.source] {
            case .loaded?, .offline?: true
            default: false
            }
        }
    }

    func provider(for source: TaskSource) -> (any TaskProvider)? {
        providers.first { $0.source == source }
    }

    private struct RemoteScope: Equatable {
        let provider: ObjectIdentifier
        let account: String?
        let selection: Set<String>?

        @MainActor init(_ source: any TaskProvider) {
            provider = ObjectIdentifier(source)
            let github = source as? GitHubTaskProvider
            let jira = source as? JiraTaskProvider
            account = github?.account.uuidString ?? jira?.account.namespace
            selection = github?.refreshSelection ?? jira?.selection
        }
    }

    private struct Flight {
        let generation: Int
        let scope: RemoteScope
        let task: Task<Void, Never>
    }

    @ObservationIgnored private var flights: [TaskSource: Flight] = [:]
    @ObservationIgnored private var loadedScopes: [TaskSource: RemoteScope] = [:]
    static let navigationAge: TimeInterval = 30 * 60

    /// Entry and pull share remote work. Explicit invalidations after edits or setup
    /// retain the original generation semantics and supersede any older snapshot.
    func refreshForNavigation(only sources: Set<TaskSource>? = nil, manual: Bool = false) async {
        await reload(only: sources, navigation: true, manual: manual)
    }

    /// Only a pull-to-refresh of the task list is a measured synchronization. Never observe background loads.
    func refreshFromTaskList() async {
        let sources = remoteSources
        let measurement = sources.isEmpty ? nil : AppTelemetry.client.begin()
        await refreshForNavigation(manual: true)
        guard let measurement else { return }
        let states = sources.compactMap { sourceStates[$0] }
        if Task.isCancelled {
            measurement.finish(.syncCancelled)
        } else if states.contains(.noAccess) || states.contains(.signedOut) {
            measurement.finish(.syncDenied)
        } else if states.contains(where: { $0.isOffline }) {
            measurement.finish(.syncOffline)
        } else if states.count == sources.count, states.allSatisfy({ $0 == .loaded }) {
            measurement.finish(.syncCompleted)
        } else {
            measurement.finish(.syncFailed)
        }
    }

    /// Loads the given sources (all when `nil`) concurrently and publishes each source as soon as
    /// it answers, so a slow source never delays the others.
    func reload(only sources: Set<TaskSource>? = nil) async {
        await reload(only: sources, navigation: false, manual: false)
    }

    private func reload(only sources: Set<TaskSource>?, navigation: Bool, manual: Bool) async {
        let targets = providers.filter { sources?.contains($0.source) ?? true }
        let loads = targets.compactMap { provider -> Task<Void, Never>? in
            let source = provider.source
            let scope = RemoteScope(provider)
            if navigation, source.isRemote {
                if let flight = flights[source], flight.generation == generations[source], flight.scope == scope {
                    return flight.task
                }
                if !manual, sourceStates[source] == .loaded, loadedScopes[source] == scope,
                   let last = lastLoaded[source], (provider as? JiraTaskProvider)?.scopeWarning == nil {
                    let age = now().timeIntervalSince(last)
                    if (0..<Self.navigationAge).contains(age) { return nil }
                    if (provider as? GitHubTaskProvider)?.shouldDeferAutomaticRead == true { return nil }
                }
            }
            let generation = nextGeneration(for: source)
            let task = Task {
                await self.load(provider, generation: generation)
                if self.flights[source]?.generation == generation { self.flights[source] = nil }
            }
            if source.isRemote { flights[source] = Flight(generation: generation, scope: scope, task: task) }
            return task
        }
        for load in loads { await load.value }

        // Drop items and states of sources that are no longer registered (signed-out states stay).
        let registered = Set(providers.map(\.source))
        items.removeAll { !registered.contains($0.id.source) }
        for source in sourceStates.keys where !registered.contains(source) && !signedOutSources.contains(source) {
            sourceStates[source] = nil
        }
        refreshReminderMarks()
        refreshWaitingMarks()
    }

    /// Recomputes `reminderMarks` for the open tasks.
    func refreshReminderMarks() {
        guard let inputs = reminderMarkInputs?() else {
            if !reminderMarks.isEmpty { reminderMarks = [:] }
            return
        }
        var marks: [String: ReminderMark] = [:]
        for item in items {
            if let mark = ReminderMark.of(task: item, overrides: inputs.overrides, defaults: inputs.defaults) { marks[item.id.key] = mark }
        }
        if marks != reminderMarks { reminderMarks = marks }
    }

    /// Recomputes `waitingMarks` and `detachedWaitingMarks` from the stored marks. Marks of a source that is failed, without access,
    /// signed out or not registered stay hidden (and stored) until the source is shown again.
    func refreshWaitingMarks() {
        guard let stored = waitingInputs?() else {
            if !waitingMarks.isEmpty { waitingMarks = [:] }
            if !detachedWaitingMarks.isEmpty { detachedWaitingMarks = [] }
            return
        }
        let listed = Set(items.map(\.id.key))
        var infos: [String: WaitingInfo] = [:]
        var detached: [WaitingMarkValue] = []
        for mark in stored {
            if listed.contains(mark.taskKey) {
                infos[mark.taskKey] = mark.info
            } else if mark.isDetached, let source = mark.taskID?.source, isShown(source) {
                detached.append(mark)
            }
        }
        if infos != waitingMarks { waitingMarks = infos }
        if detached != detachedWaitingMarks { detachedWaitingMarks = detached }
    }

    /// Whether the tasks of the source are on screen: registered, and answered live or from the offline cache.
    private func isShown(_ source: TaskSource) -> Bool {
        guard provider(for: source) != nil else { return false }
        switch sourceStates[source] {
        case .loaded?, .offline?: return true
        default: return false
        }
    }

    private func load(_ provider: any TaskProvider, generation: Int) async {
        let source = provider.source
        activeLoads[source, default: []].insert(generation)
        loadingSources.insert(source)
        defer {
            activeLoads[source]?.remove(generation)
            if activeLoads[source]?.isEmpty ?? true {
                activeLoads[source] = nil
                loadingSources.remove(source)
            }
        }
        if !items.contains(where: { $0.id.source == source }) {
            items += provider.cachedTasks  // show the last known state while loading
        }
        let result: Result<[TaskItem], Error>
        do {
            result = .success(try await provider.openTasks())
        } catch {
            result = .failure(error)
        }
        // A newer load or a write to this source started meanwhile: this snapshot is stale.
        guard generations[source] == generation else { return }

        switch result {
        case .success(let loaded):
            items.removeAll { $0.id.source == source }
            items += loaded
            if let offlineSince = provider.offlineSince {
                sourceStates[source] = .offline(since: offlineSince, reason: provider.offlineReason)
                lastLoaded[source] = nil
            } else {
                sourceStates[source] = .loaded
                lastLoaded[source] = now()
                if source.isRemote { loadedScopes[source] = RemoteScope(provider) }
                onSourceLoadedLive?(source, loaded)
            }
        case .failure(TaskWriteError.signedOut):
            signOut(source)
        case .failure(TaskWriteError.accessDenied):
            items.removeAll { $0.id.source == source }
            sourceStates[source] = .noAccess
            lastLoaded[source] = nil
        case .failure(let error):
            items.removeAll { $0.id.source == source }
            sourceStates[source] = .failed(Self.message(for: error, from: source))
            lastLoaded[source] = nil
        }
    }

    @discardableResult
    private func nextGeneration(for source: TaskSource) -> Int {
        let next = (generations[source] ?? 0) + 1
        loadedScopes[source] = nil
        generations[source] = next
        return next
    }

    /// Adds a source (e.g. after signing in) and loads the list.
    func register(_ provider: any TaskProvider, reloadOnlySource: Bool = false) async {
        providers.removeAll { $0.source == provider.source }
        providers.append(provider)
        observeJira(provider)
        signedOutSources.remove(provider.source)
        nextGeneration(for: provider.source)
        await reload(only: reloadOnlySource ? [provider.source] : nil)
    }

    /// Removes a source after a voluntary sign-out.
    func unregister(_ source: TaskSource) async {
        nextGeneration(for: source)  // results of loads still running are discarded
        loadingSources.remove(source)
        providers.removeAll { $0.source == source }
        signedOutSources.remove(source)
        lastLoaded[source] = nil
        if source.isRemote { clearRemoteActions(for: source) }
        if !availableFilters.contains(filter) { filter = .all }
        // Disconnecting either remote service cannot require a successful request to the other.
        let remaining = Set(providers.map(\.source))
        await reload(only: source == .jira ? [] : source == .github ? remaining.subtracting([.jira]) : nil)
    }

    /// Foreground rule for one source: reloads it (and only it) when it is registered, no load of it is running, and it either
    /// needs a retry (offline or failed) or last answered live more than `maxAge` ago. Returns whether a load was started.
    @discardableResult
    func reloadOnForeground(_ source: TaskSource, maxAge: TimeInterval) async -> Bool {
        guard ForegroundRefreshPolicy.shouldReload(
            isRegistered: provider(for: source) != nil,
            state: sourceStates[source],
            lastLoad: lastLoaded[source],
            isLoading: loadingSources.contains(source),
            now: now(),
            maxAge: maxAge
        ) else { return false }
        await reload(only: [source])
        return true
    }

    private func clearRemoteActions(for source: TaskSource) {
        remoteFilter = nil
        if lastCompleted?.id.source == source { withdrawUndo() }
        if lastHandedOver?.id.source == source { dismissHandedOver() }
    }

    private func signOut(_ source: TaskSource) {
        guard !signedOutSources.contains(source) else { return }
        nextGeneration(for: source)
        loadingSources.remove(source)
        providers.removeAll { $0.source == source }
        items.removeAll { $0.id.source == source }
        if source.isRemote { clearRemoteActions(for: source) }
        if !availableFilters.contains(filter) { filter = .all }
        signedOutSources.insert(source)
        sourceStates[source] = .signedOut
        lastLoaded[source] = nil
        refreshWaitingMarks()
        onSignedOut?(source)
    }

    /// Completes the task. The row goes and the capsule with "Rückgängig" appears at once; the write follows. If it fails, the row
    /// comes back, the capsule goes and the reason is in `lastError`. A repeating task leaves the list the same way and returns
    /// with its next occurrence. Return the source's write result even if the undo notice has already expired.
    @discardableResult
    func complete(_ id: TaskID) async -> TaskItem? {
        guard provider(for: id.source) != nil, let before = items.first(where: { $0.id == id }) else { return nil }
        guard before.canToggleCompletion else {
            lastError = id.source == .jira ? String(localized: "Wähle für diesen Vorgang den passenden Status in Jira.")
                : Self.message(for: TaskWriteError.accessDenied)
            return nil
        }
        var edit = TaskEdit()
        edit.isCompleted = .set(true)
        // Loads that started before this moment must not bring the row back with their older snapshot.
        nextGeneration(for: id.source)
        let token = beginUndoOffer(title: before.title)
        pendingCompletions.insert(id)
        defer { pendingCompletions.remove(id) }
        items.removeAll { $0.id == id }
        let previous = completionWrite
        let jira = provider(for: id.source) as? JiraTaskProvider
        let write = Task<TaskItem?, Never> { @MainActor [self] in
            _ = await previous?.value
            if let jira, (provider(for: .jira) as? JiraTaskProvider) !== jira {
                onUndoWithdrawn?(token)
                await onCompletionFailed?(id)
                return nil
            }
            return await finishCompletion(edit, of: before, token: token)
        }
        completionWrite = write
        let result = await write.value
        if completionWrite == write { completionWrite = nil }
        return result
    }

    private func finishCompletion(_ edit: TaskEdit, of before: TaskItem, token: UUID) async -> TaskItem? {
        let id = before.id
        let (written, conflicted) = await performWrite(edit, to: id, version: before.version, previous: before)
        guard let updated = written else {
            // The row comes back (after a conflict the reload decided what the source lists) and the offer is void.
            let source = provider(for: id.source)
            let stillVisible = (source as? JiraTaskProvider)?.isListed(before) ?? true
            if !conflicted, source != nil, stillVisible, !items.contains(where: { $0.id == id }) {
                items.append(before)
                refreshReminderMarks()
                refreshWaitingMarks()
            }
            if expiredWhileWriting == token { expiredWhileWriting = nil }
            onUndoWithdrawn?(token)
            await onCompletionFailed?(id)
            return nil
        }
        // A repeating task stays open and moves on to its next occurrence.
        if updated.isCompleted { items.removeAll { $0.id == id } } else { replace(updated) }
        if expiredWhileWriting == token {
            expiredWhileWriting = nil
        } else {
            commitUndo(of: updated, loggedFrom: before, token: token)
        }
        await runCompletionHooks(of: updated)
        return updated
    }

    /// Starts an offer of "Rückgängig": a new token, the earlier offer is void, and the capsule is shown.
    private func beginUndoOffer(title: String) -> UUID {
        let token = UUID()
        undoToken = token
        lastCompleted = nil
        onUndoOffered?(UndoOffer(token: token, title: title))
        return token
    }

    /// Makes `completed` the task "Rückgängig" reopens.
    private func commitUndo(of completed: TaskItem, loggedFrom before: TaskItem?, token: UUID) {
        guard undoToken == token else { return }
        guard completed.canToggleCompletion else {
            onUndoWithdrawn?(token)
            return
        }
        lastCompleted = completed
        completionActivity = TaskActivityRules.entries(before: before, after: completed, at: now())
        completionDueToRestore = Self.dueToRestore(completing: before, result: completed)
    }

    /// Offers "Rückgängig" for a completion that was written already (editor, status).
    private func offerUndo(of completed: TaskItem, loggedFrom before: TaskItem?) {
        guard completed.canToggleCompletion else { return }
        let token = beginUndoOffer(title: completed.title)
        commitUndo(of: completed, loggedFrom: before, token: token)
    }

    /// The due date to put back when the completion of a repeating reminder is undone: the reminder is still open after it was
    /// completed and its due date moved on to the next occurrence. A local repeating task restores its occurrence itself.
    static func dueToRestore(completing before: TaskItem?, result: TaskItem) -> DueDate?? {
        guard let before, before.id.source == .reminders, !result.isCompleted, before.recurrence != nil,
              before.due != result.due else { return nil }
        return .some(before.due)
    }

    /// Runs the hooks of a completion after those of the earlier one, and returns when they ended.
    private func runCompletionHooks(of completed: TaskItem) async {
        await enqueueCompletionHooks { [self] in
            await onCompletedItem?(completed, now())
            await onCompletionChanged?(completed.id, true)
        }.value
    }

    @discardableResult
    private func enqueueCompletionHooks(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = completionHooks
        let hooks = Task { @MainActor in
            await previous?.value
            await work()
        }
        completionHooks = hooks
        return hooks
    }

    /// Sets the status of a task in one sub-container (GitHub: one Project). Finishing it in every writable
    /// project completes the issue: it leaves the list with the same capsule as "Erledigt".
    func setStatus(_ id: TaskID, subContainerID: String, to status: String) async {
        var edit = TaskEdit()
        edit.statusChanges = [subContainerID: status]
        let before = items.first { $0.id == id }
        guard let provider = provider(for: id.source), let updated = await write(edit, to: id) else { return }
        if updated.isCompleted {
            items.removeAll { $0.id == id }
            offerUndo(of: updated, loggedFrom: before)
            await runCompletionHooks(of: updated)
        } else {
            // Done in the selected project only: the issue leaves the list with a capsule that says why.
            await settle(updated, provider: provider, announce: true)
        }
    }

    /// The text of the last error, which is cleared: a caller that reports the reason itself keeps the list from reporting it a second time.
    func takeLastError() -> String? {
        defer { lastError = nil }
        return lastError
    }

    /// Reopens the task completed last ("Rückgängig").
    func undoComplete() async {
        // The completion may still be written: "Rückgängig" needs its result.
        _ = await completionWrite?.value
        guard let completed = lastCompleted else { return }
        let completionLog = completionActivity
        let session = provider(for: completed.id.source) as? JiraTaskProvider
        let dueToRestore = completionDueToRestore
        lastCompleted = nil
        // The hooks of the completion (focus timer, effort, calendar blocks) end first; their report of the completion must not arrive
        // after the report of the reopening.
        await completionHooks?.value
        if let session, (provider(for: .jira) as? JiraTaskProvider) !== session { return }
        var edit = TaskEdit()
        edit.isCompleted = .set(false)
        if let dueToRestore { edit.due = .set(dueToRestore) }
        guard let reopened = await writeUndo(edit, to: completed.id, completed: completed) else { return }
        if completed.id.source == .jira, let jira = provider(for: .jira) {
            await settle(reopened, provider: jira, announce: true)
        } else { replace(reopened) }
        if !completionLog.isEmpty { onActivityReverted?(completionLog) }
        await onCompletionChanged?(completed.id, false)
    }

    /// Writes the reopening of "Rückgängig". Completing often changes the item once more on the source side
    /// (GitHub project workflows set the status after closing), so the version from the completion is stale
    /// within seconds. The edit only touches the completion, so a conflict is retried once against the
    /// current version while the item is still completed. If it is open already, that state is adopted. A repeating task stays open
    /// when it is completed, so for it an open item is no sign of a reopening elsewhere: the retry decides (the source refuses it when
    /// the occurrence cannot be taken back any more).
    private func writeUndo(_ edit: TaskEdit, to id: TaskID, completed: TaskItem) async -> TaskItem? {
        guard let provider = provider(for: id.source) else { return nil }
        do {
            let reopened: TaskItem
            do {
                reopened = try await provider.apply(edit, to: id, expectedVersion: completed.version)
            } catch TaskWriteError.conflict(let current) {
                if id.source == .jira { throw TaskWriteError.conflict(current: current) }
                guard current.isCompleted || !completed.isCompleted else {
                    nextGeneration(for: id.source)
                    return current
                }
                // A repeating reminder that moved to another date meanwhile is not the occurrence this undo is about.
                if !edit.due.isUnchanged, current.due != completed.due { throw TaskWriteError.conflict(current: current) }
                reopened = try await provider.apply(edit, to: id, expectedVersion: current.version)
            }
            nextGeneration(for: id.source)
            return reopened
        } catch TaskWriteError.conflict {
            lastError = String(localized: "Die Aufgabe wurde inzwischen geändert. Die Liste ist jetzt aktuell.")
            await reload(only: id.source == .jira ? [.jira] : nil)
        } catch TaskWriteError.signedOut {
            signOut(id.source)
        } catch {
            lastError = Self.message(for: error, from: id.source)
        }
        return nil
    }

    /// Reopens a completed task that is not in `items` (a search hit). Returns the reopened task, or `nil` after
    /// an error, which is in `lastError`.
    @discardableResult
    func reopen(_ task: TaskItem) async -> TaskItem? {
        var edit = TaskEdit()
        edit.isCompleted = .set(false)
        guard let provider = provider(for: task.id.source) else {
            lastError = Self.message(for: TaskWriteError.accessDenied)
            return nil
        }
        guard let reopened = await write(edit, to: task.id, version: task.version, previous: task) else { return nil }
        await settle(reopened, provider: provider, announce: false)
        await onCompletionChanged?(task.id, false)
        return reopened
    }

    /// Deletes (GitHub: closes as not planned) with the displayed version, or `version` from the editor.
    func delete(_ id: TaskID, version: String? = nil) async {
        guard let provider = provider(for: id.source),
              let expected = version ?? items.first(where: { $0.id == id })?.version else { return }
        do {
            try await provider.delete(id, expectedVersion: expected)
            nextGeneration(for: id.source)
            items.removeAll { $0.id == id }
            onDeleted?(id)
        } catch TaskWriteError.conflict {
            lastError = String(localized: "Die Aufgabe wurde inzwischen geändert. Die Liste ist jetzt aktuell.")
            await reload(only: [id.source])
        } catch TaskWriteError.signedOut {
            signOut(id.source)
        } catch {
            lastError = Self.message(for: error, from: id.source)
        }
    }

    // MARK: Actions on a selection (same as for one task)

    enum BulkTarget {
        case planOrWait, completeOrDelete, due
    }

    /// A reload can hide a row while the date picker or delete confirmation is still open.
    func bulkTaskIDs(in selection: Set<TaskID>, waitingExpanded: Bool, for target: BulkTarget) -> [TaskID] {
        let selected = selection.intersection(visibleTaskIDs(waitingExpanded: waitingExpanded))
        switch target {
        case .planOrWait: return items.filter { selected.contains($0.id) }.map(\.id)
        case .completeOrDelete: return items.filter { selected.contains($0.id) && isWritable($0) }.map(\.id)
        case .due: return dueRescheduleIDs(in: selected)
        }
    }

    func isWritable(_ item: TaskItem) -> Bool {
        sourceStates[item.id.source]?.isOffline != true
    }

    func complete(_ ids: [TaskID]) async {
        for id in ids { await complete(id) }
    }

    func dueRescheduleIDs(in selection: Set<TaskID>) -> [TaskID] {
        items.filter { selection.contains($0.id) && canRescheduleDue($0) }.map(\.id)
    }

    private func canRescheduleDue(_ item: TaskItem) -> Bool {
        isWritable(item) && (item.id.source != .jira || item.editableFields.contains(.due))
    }

    func reschedule(_ ids: [TaskID], option: RescheduleOption) async {
        for id in ids {
            // Earlier writes can suspend while a reload changes this task or its source state.
            guard let item = items.first(where: { $0.id == id }), canRescheduleDue(item) else { continue }
            await reschedule(item, option: option)
        }
    }

    func delete(_ ids: [TaskID]) async {
        for id in ids where id.source != .jira { await delete(id) }
    }

    func highlight(_ id: TaskID) {
        highlightedTaskID = id
    }

    func clearHighlight() {
        highlightedTaskID = nil
    }

    private func withdrawUndo() {
        onUndoWithdrawn?(undoToken)
        dismissUndo()
    }

    func dismissUndo() {
        lastCompleted = nil
    }

    /// The capsule of the offer with `token` ran out (or was replaced). Does nothing when a newer offer exists.
    func expireUndo(token: UUID) {
        guard undoToken == token else { return }
        lastCompleted = nil
        if completionWrite != nil { expiredWhileWriting = token }
    }

    func dismissHandedOver() {
        lastHandedOver = nil
    }

    func reschedule(_ id: TaskID, option: RescheduleOption) async {
        guard let item = items.first(where: { $0.id == id }) else { return }
        await reschedule(item, option: option)
    }

    private func reschedule(_ item: TaskItem, option: RescheduleOption) async {
        let id = item.id
        var edit = TaskEdit()
        edit.due = .set(rescheduled(item.due, option: option, now: now(), calendar: calendar))
        guard let updated = await write(edit, to: id) else { return }
        if id.source == .jira, let provider = provider(for: .jira) {
            await settle(updated, provider: provider, announce: true)
        } else { replace(updated) }
    }

    /// A remote creation can succeed without returning a readable task. Preserve the typed receipt for the sheet.
    @discardableResult
    func create(_ draft: TaskDraft, in source: TaskSource, onFailure: ((Error) -> Void)? = nil) async -> TaskItem? {
        guard let provider = provider(for: source) else { return nil }
        do {
            let created = try await provider.create(draft)
            nextGeneration(for: source)
            onActivity?([TaskActivityRules.created(created, at: now())])
            await settle(created, provider: provider, announce: true)
            // The source may drop people silently (GitHub: logins that cannot be assigned).
            let missing = Self.missingAssignees(requested: draft.assignees ?? [], on: created)
            var warnings: [String] = []
            if !missing.isEmpty {
                warnings.append(Self.unassignedMessage(number: created.issueNumber, created: true, missing: missing))
            }
            if source == .github, !Set(draft.labels).isSubset(of: Set(created.labels ?? [])) {
                warnings.append(String(localized: "Issue angelegt. GitHub hat nicht alle ausgewählten Labels bestätigt. Prüfe deine Rechte im Repository."))
            }
            if !warnings.isEmpty { lastError = warnings.joined(separator: " ") }
            return created
        } catch {
            onFailure?(error)
            lastError = Self.message(for: error, from: source)
            return nil
        }
    }

    func containers(for source: TaskSource) async -> [TaskContainer] {
        (try? await provider(for: source)?.containers()) ?? []
    }

    /// Stores an item returned by the editor. `requestedAssignees` are the people the editor added;
    /// those missing from the saved item were dropped by the source and are reported.
    /// `wasCompleted` tells that the editor opened a completed task, which is not in `items` (search hits):
    /// reopening it then reports the completion change like a task from the list.
    func didSave(_ item: TaskItem, requestedAssignees: [String] = [], wasCompleted: Bool = false) {
        nextGeneration(for: item.id.source)
        let missing = Self.missingAssignees(requested: requestedAssignees, on: item)
        if !missing.isEmpty {
            lastError = Self.unassignedMessage(number: item.issueNumber, created: false, missing: missing)
        }
        let displayed = items.first(where: { $0.id == item.id })
        // A completed task opened from the search is not in `items`; its earlier state is only known to be completed.
        var earlier = displayed
        if earlier == nil, wasCompleted { earlier = item; earlier?.isCompleted = true }
        logActivity(before: earlier, after: item)
        if item.id.source == .github, displayed?.assignees != item.assignees {
            onAssignmentChanged?(item.id)
        }
        let previousCompletion = displayed?.isCompleted ?? (wasCompleted ? true : nil)
        if let previousCompletion, previousCompletion != item.isCompleted, let hook = onCompletionChanged {
            let completedHook = onCompletedItem, moment = now()
            enqueueCompletionHooks {
                if item.isCompleted { await completedHook?(item, moment) }
                await hook(item.id, item.isCompleted)
            }
        }
        if item.isCompleted {
            items.removeAll { $0.id == item.id }
            // Completed in the editor ("Erledigt" or a Done status): same "Rückgängig" capsule as in the list.
            if previousCompletion == false { offerUndo(of: item, loggedFrom: earlier) }
        } else if let provider = provider(for: item.id.source), let reason = provider.unlistedReason(item) {
            handOver(item, reason: reason, announce: true)
            if (item.id.source != .jira || (displayed != nil && reason == .handedOver)), let hook = onHandedOver {
                Task { await hook(item.id) }
            }
        } else {
            replace(item)
        }
    }

    func clearError() {
        lastError = nil
    }

    /// Writes with the version of the displayed item. A conflict never overwrites: the list reloads instead.
    // MARK: Writes with results (assistant functions)

    /// Applies `edit` to the displayed version and throws instead of showing an error.
    @discardableResult
    func applyReturning(_ edit: TaskEdit, to id: TaskID) async throws -> TaskItem {
        guard let provider = provider(for: id.source) else { throw TaskWriteError.accessDenied }
        guard let item = items.first(where: { $0.id == id }) else { throw TaskWriteError.notFound }
        do {
            let updated = try await provider.apply(edit, to: id, expectedVersion: item.version)
            nextGeneration(for: id.source)
            logActivity(before: item, after: updated)
            if updated.isCompleted {
                items.removeAll { $0.id == id }
            } else {
                // The assistant reports a hand-over in its own text, so no capsule here.
                await settle(updated, provider: provider, announce: false)
            }
            if id.source == .github, item.assignees != updated.assignees { onAssignmentChanged?(id) }
            // Also when a repeating local task stays open with its next occurrence.
            let explicitlyCompleted = edit.isCompleted == .set(true)
            if !item.isCompleted, explicitlyCompleted || (id.source == .jira && updated.isCompleted) {
                await onCompletedItem?(updated, now())
                await onCompletionChanged?(id, true)
            }
            return updated
        } catch TaskWriteError.conflict(let current) {
            await reload(only: [id.source])
            throw TaskWriteError.conflict(current: current)
        }
    }

    /// The inbox is a second view of the same issues, independent of filters,
    /// folded waiting sections and the date currently shown by the planner.
    var unassignedIssues: [TaskItem] {
        items.filter { $0.isUnassignedGitHubIssue && !$0.isCompleted }
    }

    /// The user chose a person for a specific version. Never silently apply
    /// that choice to a replacement row after a refresh or an account change.
    func assignFromInbox(_ issue: TaskItem, to login: String) async throws -> TaskItem {
        guard issue.isUnassignedGitHubIssue, !issue.isCompleted, issue.editableFields.contains(.assignees),
              !login.isEmpty else { throw TaskWriteError.accessDenied }
        guard sourceStates[.github]?.isOffline != true else { throw TaskWriteError.offline }
        guard let current = items.first(where: { $0.id == issue.id }) else { throw TaskWriteError.notFound }
        guard current.version == issue.version, current.isUnassignedGitHubIssue else {
            throw TaskWriteError.conflict(current: current)
        }
        var edit = TaskEdit()
        edit.assignees = .set(AssigneeChange(add: [login]))
        let result = try await applyReturning(edit, to: issue.id)
        guard AssigneeRules.contains(result.assignees, login) else {
            throw TaskWriteError.failed(Self.unassignedMessage(number: issue.issueNumber, created: false, missing: [login]))
        }
        return result
    }

    /// Undo only our own addition, against the exact version GitHub confirmed.
    /// The issue may have left the list when it was given to another person.
    func undoInboxAssignment(_ assigned: TaskItem, login: String) async {
        guard assigned.id.source == .github, AssigneeRules.contains(assigned.assignees, login) else { return }
        do {
            guard sourceStates[.github]?.isOffline != true else { throw TaskWriteError.offline }
            let change = AssigneeChange(remove: [login])
            let updated = try await assignUnlisted(change, to: assigned.id, expectedVersion: assigned.version)
            if AssigneeRules.contains(updated.assignees, login) {
                lastError = String(localized: "GitHub hat die Zuweisung nicht zurückgenommen.")
            }
        } catch {
            if case TaskWriteError.conflict = error { await reload(only: [.github]) }
            lastError = Self.message(for: error)
        }
    }

    /// Apply a change to an online search result or undo an inbox assignment.
    /// Jira confirmations and GitHub undo require the exact version the user saw.
    /// Only open issues that qualify for the list can join it after the change.
    @discardableResult
    func assignUnlisted(_ change: AssigneeChange, to id: TaskID, expectedVersion: String? = nil) async throws -> TaskItem {
        guard let provider = provider(for: id.source) else { throw TaskWriteError.accessDenied }
        var edit = TaskEdit()
        edit.assignees = .set(change)
        let updated = try await provider.apply(edit, to: id, expectedVersion: expectedVersion)
        nextGeneration(for: id.source)
        if provider.isListed(updated), !updated.isCompleted {
            replace(updated)
        } else {
            items.removeAll { $0.id == id }
        }
        onAssignmentChanged?(id)
        return updated
    }

    /// The batch transaction already saved tasks, ratings and activity. Only update the list here.
    func didCreateLocalBatch(_ created: [TaskItem]) {
        nextGeneration(for: .local)
        items.append(contentsOf: created)
        refreshReminderMarks()
        refreshWaitingMarks()
    }

    /// Only called after a confirmed local undo has committed. No provider deletion is dispatched.
    func didUndoLocalBatch(_ ids: Set<TaskID>) {
        nextGeneration(for: .local)
        items.removeAll { ids.contains($0.id) }
        for id in ids { onDeleted?(id) }
        refreshReminderMarks()
        refreshWaitingMarks()
    }

    func createReturning(_ draft: TaskDraft, in source: TaskSource) async throws -> TaskItem {
        guard let provider = provider(for: source) else { throw TaskWriteError.accessDenied }
        let created = try await provider.create(draft)
        await didCreateTask(created, provider: provider)
        return created
    }

    func didCreateTask(_ created: TaskItem, provider: any TaskProvider) async {
        guard self.provider(for: provider.source) === provider else { return }
        nextGeneration(for: provider.source)
        onActivity?([TaskActivityRules.created(created, at: now())])
        await settle(created, provider: provider, announce: false)
    }

    func completeReturning(_ id: TaskID) async throws -> TaskItem {
        var edit = TaskEdit()
        edit.isCompleted = .set(true)
        return try await applyReturning(edit, to: id)
    }

    func rescheduleReturning(_ id: TaskID, to due: DueDate?) async throws -> TaskItem {
        var edit = TaskEdit()
        edit.due = .set(due)
        return try await applyReturning(edit, to: id)
    }

    /// `previous` is the state before the write for a task that is not in `items` (a search hit); otherwise the displayed item.
    private func write(_ edit: TaskEdit, to id: TaskID, version: String? = nil, previous: TaskItem? = nil) async -> TaskItem? {
        await performWrite(edit, to: id, version: version, previous: previous).item
    }

    /// Like `write`; also tells whether the write failed because of a conflict (the list reloaded then).
    private func performWrite(_ edit: TaskEdit, to id: TaskID, version: String? = nil,
                              previous: TaskItem? = nil) async -> (item: TaskItem?, conflicted: Bool) {
        guard let provider = provider(for: id.source),
              let expected = version ?? items.first(where: { $0.id == id })?.version else { return (nil, false) }
        do {
            let before = previous ?? items.first(where: { $0.id == id })
            let updated = try await provider.apply(edit, to: id, expectedVersion: expected)
            nextGeneration(for: id.source)
            logActivity(before: before, after: updated)
            return (updated, false)
        } catch TaskWriteError.conflict {
            lastError = String(localized: "Die Aufgabe wurde inzwischen geändert. Die Liste ist jetzt aktuell.")
            await reload(only: id.source == .jira ? [.jira] : nil)
            return (nil, true)
        } catch TaskWriteError.signedOut {
            signOut(id.source)
        } catch {
            lastError = Self.message(for: error, from: id.source)
        }
        return (nil, false)
    }

    private func logActivity(before: TaskItem?, after: TaskItem) {
        guard let onActivity else { return }
        let entries = TaskActivityRules.entries(before: before, after: after, at: now())
        if !entries.isEmpty { onActivity(entries) }
    }

    /// Puts a written item into the list, or takes it out when the source says it no longer belongs
    /// to the user's lists. Returns whether the item is listed.
    @discardableResult
    private func settle(_ item: TaskItem, provider: any TaskProvider, announce: Bool) async -> Bool {
        guard let reason = provider.unlistedReason(item) else {
            replace(item)
            return true
        }
        let wasListed = items.contains { $0.id == item.id }
        handOver(item, reason: reason, announce: announce)
        if item.id.source != .jira || (wasListed && reason == .handedOver) { await onHandedOver?(item.id) }
        return false
    }

    /// Takes the item out of the list. The planned day and future time blocks go with it (`onHandedOver`).
    private func handOver(_ item: TaskItem, reason: UnlistedReason, announce: Bool) {
        items.removeAll { $0.id == item.id }
        onUnlisted?(item, reason)
        if announce {
            let notice = HandedOverNotice(item: item, reason: reason)
            lastHandedOver = notice
            onHandedOverNotice?(notice)
        }
    }

    private static func missingAssignees(requested: [String], on item: TaskItem) -> [String] {
        if item.id.source == .jira {
            return requested.filter { item.assignees?.contains($0) != true }.map { _ in String(localized: "Jira-Konto") }
        }
        return AssigneeRules.missing(requested: requested, actual: item.assignees)
    }

    /// Warning for people the source dropped silently. `created` names the new issue number first.
    static func unassignedMessage(number: Int?, created: Bool, missing: [String]) -> String {
        let names = missing.formatted(.list(type: .and))
        if created, let number {
            return String(localized: "#\(number) angelegt, aber \(names) konnte nicht zugewiesen werden.")
        }
        return String(localized: "\(names) konnte nicht zugewiesen werden.")
    }

    func setPersonalPlan(_ plan: PersonalIssuePlan?, issue: GitHubInboxIssue, session: UUID) throws {
        guard let source = provider(for: .github) as? GitHubTaskProvider, !loadingSources.contains(.github)
        else { throw TaskWriteError.accessDenied }
        let item = try source.setPersonalPlan(plan, issue: issue, session: session)
        if let item {
            replace(item)
        } else {
            items.removeAll { $0.id == issue.item.id }
            refreshReminderMarks()
            refreshWaitingMarks()
        }
    }

    private func replace(_ item: TaskItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.append(item)
        }
        refreshReminderMarks()
        refreshWaitingMarks()
    }

    static func message(for error: Error, from source: TaskSource) -> String {
        switch (source, error) {
        case (.jira, TaskWriteError.notFound): JiraFailure.missing.message
        case (.jira, TaskWriteError.accessDenied): JiraFailure.access.message
        case (.jira, TaskWriteError.signedOut): JiraFailure.expired.message
        case (.jira, TaskWriteError.offline): JiraFailure.network.message
        case (.github, TaskWriteError.offline): String(localized: "Offline: Änderungen an GitHub sind gerade nicht möglich.")
        default: message(for: error)
        }
    }

    static func message(for error: Error) -> String {
        switch error {
        case TaskWriteError.failed(let message): message
        case TaskWriteError.accessDenied: String(localized: "Kein Zugriff auf diese Quelle.")
        case TaskWriteError.signedOut: String(localized: "Die Anmeldung ist abgelaufen. Bitte melde dich neu an.")
        case TaskWriteError.notFound: String(localized: "Die Aufgabe existiert nicht mehr.")
        case TaskWriteError.offline: String(localized: "Offline: Änderungen sind gerade nicht möglich.")
        case let failure as JiraFailure: failure.message
        case TaskWriteError.conflict: String(localized: "Die Aufgabe wurde inzwischen geändert.")
        default: error.localizedDescription
        }
    }
}
