import Foundation
import GitHubKit
import Observation
import TagwerkCore

/// Where the search reads from. Everything is a closure so the model needs no EventKit, network or phase 5 types.
struct SearchSources {
    /// Loaded tasks. The matcher sorts only those that matched.
    var openTasks: @MainActor () -> [TaskItem]
    /// Events of a period; `nil` means no calendar access. The result is already prepared (time blocks dropped,
    /// duplicates merged). The real source fetches off the main thread.
    var events: @MainActor (DateInterval) async -> [CalendarEvent]?
    var calendarNames: @MainActor () -> [String: String]
    var completedTasks: @MainActor () async -> [CompletedTask]
    var deadlineEventIDs: @MainActor ([CalendarEvent]) -> Set<String> = { _ in [] }
    var plannedTaskIDs: @MainActor () -> Set<TaskID> = { [] }
    var notes: @MainActor () -> [NoteSearchItem] = { [] }
    var shopping: @MainActor () -> [ShoppingSearchItem] = { [] }
    /// The friends of this device, matched by name only; read for the filter "Alle" only. Never given to the assistant.
    var friends: @MainActor () -> [FriendSearchItem] = { [] }
    /// The hits in the settings for a search text, best first (the index of the settings matches titles and keywords).
    var settings: @MainActor (String) -> [SettingsSearchItem] = { _ in [] }
    /// The repositories and projects of the signed-in GitHub account, read once per search from what is stored on the device (a
    /// request only when nothing is stored yet); `nil` while GitHub is not connected. The text of a search never leaves the device.
    var githubTargets: (@MainActor () async -> [GitHubTargetSearchItem])?
    /// Jira targets are found locally. Issue text leaves the device only on a separate, explicit action.
    var jira: @MainActor () -> JiraTaskProvider? = { nil }
    /// Checks a shopping item off; `nil` while no shopping list is set up.
    var checkOffShopping: (@MainActor (String) async -> Void)?
    /// GitHub issue search for one text; `nil` while GitHub is not connected.
    var searchOnline: (@MainActor (String) async throws -> [OnlineIssue])?
    /// Capture the source revisions when starting a background match, then verify them before publishing.
    var snapshotValidator: @MainActor () -> (@MainActor () -> Bool) = { { true } }
    var forgetNotes: @MainActor () -> Void = {}
    var calendarAccess: @MainActor () -> Bool = { true }
    var selectedCalendars: @MainActor () -> Set<String>? = { nil }
    var remindersAccess: @MainActor () -> Bool = { true }
}

/// Value types only. No database or authorization object leaves the main actor.
private struct SearchEvaluation: Sendable {
    let query: SearchQuery
    let filter: SearchFilter
    let includeCompleted: Bool
    let input: SearchInput
    let now: Date
    let calendar: Calendar

    var usesBackground: Bool {
        let taskCount = input.openTasks.count + input.completed.count
        let otherCount = input.notes.count + input.friends.count + input.shopping.count + input.githubTargets.count
        if taskCount + otherCount + (input.events?.count ?? 0) >= 100 { return true }
        // A few long documents or scans can still be expensive to normalize.
        return input.notes.reduce(0) { $0 + $1.text.utf8.count + $1.scanText.utf8.count } >= 32_768
    }

    func run(index: inout SearchIndex) -> SearchResults {
        SearchResults.make(query: query, filter: filter, includeCompleted: includeCompleted, input: input,
                           now: now, calendar: calendar, index: &index)
    }

    @concurrent func match(using previous: SearchIndex) async -> (SearchResults, SearchIndex) {
        var index = previous
        let results = run(index: &index)
        return (results, index)
    }
}

/// State of the search sheet: text, filter, loading, paging. Lives as long as the sheet is open and keeps no
/// copy of events or reminders beyond that.
@MainActor
@Observable
final class SearchModel {
    enum JiraState: Equatable { case idle, loading, loaded, failed(String) }
    private(set) var jiraState: JiraState = .idle
    private var jiraResults: [TaskItem] = []
    private var jiraOwner: JiraTaskProvider?
    private var jiraAccessRevision = 0
    private var jiraLimit = SearchModel.pageSize
    private var targetLimit = SearchModel.pageSize

    enum EventState: Equatable { case idle, loading, loaded, noAccess }
    enum OnlineState: Equatable { case idle, loading, loaded, failed(IssueSearchError) }

    /// Rows shown per section at first and added by each tap on "Weitere zeigen".
    static let pageSize = 25
    static let debounce = Duration.milliseconds(250)

    var text = "" { didSet { if text != oldValue { textChanged() } } }
    var filter: SearchFilter = .all { didSet { if filter != oldValue { resetPaging(); evaluate() } } }
    var includeCompleted = false { didSet { if includeCompleted != oldValue { includeCompletedChanged() } } }

    private(set) var results: SearchResults = .empty
    private(set) var isMatching = false
    private(set) var query: SearchQuery?
    private(set) var eventState: EventState = .idle
    private(set) var onlineState: OnlineState = .idle
    private var githubDisconnected = false
    /// Start of the searched period.
    private(set) var windowStart: Date
    private(set) var canExtendWindow = true
    private(set) var isExtendingWindow = false
    private(set) var isLoadingCompleted = false
    /// Set by `close()`; answers that arrive afterwards change nothing.
    private(set) var isClosed = false

    @ObservationIgnored private let sources: SearchSources
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let sleep: @MainActor (Duration) async -> Void

    // The result rows, their menus and VoiceOver actions share the same metadata as the search.
    private var calendarNames: [String: String] = [:]
    private(set) var deadlineEventIDs: Set<String> = []
    private var assignmentSnapshot: Set<TaskID>?
    var plannedTaskIDs: Set<TaskID> { assignmentSnapshot ?? [] }
    @ObservationIgnored private var loadedEvents: [CalendarEvent] = []
    @ObservationIgnored private var loadedSelection: Set<String>?
    /// Periods fetched so far: the initial window, then one per extension. A refetch repeats each one,
    /// because EventKit answers at most four years per request.
    @ObservationIgnored private var fetchedIntervals: [DateInterval] = []
    @ObservationIgnored private var completed: [CompletedTask] = []
    @ObservationIgnored private var completedLoaded = false
    @ObservationIgnored private var online: [OnlineIssue]?
    /// Candidates for the section "Repositories & Projekte"; empty until `loadGitHubTargets` has read them (and when GitHub is not connected).
    @ObservationIgnored private var githubTargets: [GitHubTargetSearchItem] = []
    @ObservationIgnored private var githubTargetsTask: Task<Void, Never>?
    @ObservationIgnored private var visibleCounts: [SearchSectionKind: Int] = [:]
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var matchingTask: Task<Void, Never>?
    @ObservationIgnored private var searchIndex = SearchIndex()
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var refetchTask: Task<Void, Never>?
    @ObservationIgnored private var completedTask: Task<Void, Never>?
    @ObservationIgnored private var refetchGeneration = 0
    @ObservationIgnored private var refetchRequested = false
    @ObservationIgnored private var onlineGeneration = 0

    init(sources: SearchSources, now: @escaping () -> Date = Date.init, calendar: Calendar = .tagwerk,
         sleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.sources = sources
        self.now = now
        self.calendar = calendar
        self.sleep = sleep
        self.windowStart = SearchWindow.initial(now: now(), calendar: calendar).start
    }

    // MARK: Input

    private func textChanged() {
        guard !isClosed else { return }
        let newQuery = SearchQuery(text)
        if newQuery != query {
            query = newQuery
            online = nil
            onlineState = .idle
            clearJiraSearch()
            onlineGeneration += 1
            resetPaging()
        }
        evaluate(typing: true)
        guard query != nil else {
            debounceTask?.cancel()
            return
        }
        if eventState == .idle { scheduleEventLoad() }
        loadGitHubTargetsOnce()
    }

    private func includeCompletedChanged() {
        guard !isClosed else { return }
        resetPaging()
        // Every switch-on reads again: tasks may have been completed or reopened while the switch was off.
        if includeCompleted, !isLoadingCompleted { loadCompleted() }
        evaluate()
    }

    // MARK: Events

    /// The first fetch starts 250 ms after the last keystroke; a new keystroke restarts the wait.
    private func scheduleEventLoad() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            guard let self else { return }
            await sleep(Self.debounce)
            guard !Task.isCancelled, !isClosed, query != nil, eventState == .idle else { return }
            startInitialLoad()
        }
    }

    func retryCalendarAccess() {
        guard !isClosed, eventState == .noAccess, query != nil else { return }
        startInitialLoad()
    }

    /// Permissions may have changed in Settings while the sheet was in the background.
    func refreshAccess() {
        guard !isClosed, query != nil else { return }
        evaluate()
        if sources.calendarAccess() { retryCalendarAccess() }
    }

    /// An extension or multi-window refetch can span a change to the user's selection.
    /// Filter the whole result before deriving names, deadline markers and searchable text.
    private func replaceEvents(_ events: [CalendarEvent]) {
        loadedSelection = sources.selectedCalendars()
        if !sources.calendarAccess() {
            loadedEvents = []
        } else if let loadedSelection {
            loadedEvents = events.filter { loadedSelection.contains($0.calendarID) }
        } else {
            loadedEvents = events
        }
        calendarNames = loadedEvents.isEmpty ? [:] : sources.calendarNames()
        deadlineEventIDs = loadedEvents.isEmpty ? [] : sources.deadlineEventIDs(loadedEvents)
    }

    private func startInitialLoad() {
        eventState = .loading
        let interval = SearchWindow.initial(now: now(), calendar: calendar)
        windowStart = interval.start
        loadTask = Task { [weak self] in
            guard let self else { return }
            let result = await sources.events(interval)
            guard !isClosed else { return }
            if let result {
                replaceEvents(result)
                fetchedIntervals = [interval]
                eventState = .loaded
                canExtendWindow = SearchWindow.canExtend(lastYearWasEmpty: false, start: windowStart, now: now(), calendar: calendar)
            } else {
                replaceEvents([])
                eventState = .noAccess
            }
            evaluate()
            if refetchRequested {
                refetchRequested = false
                await refetchEvents()
            }
        }
    }

    /// "Ältere Termine durchsuchen": one more year before the searched period; stays until the sheet closes.
    func extendWindow() async {
        guard !isClosed, eventState == .loaded, canExtendWindow, !isExtendingWindow else { return }
        isExtendingWindow = true
        defer { isExtendingWindow = false }
        let interval = SearchWindow.extended(before: windowStart, calendar: calendar)
        let result = await sources.events(interval)
        guard !isClosed else { return }
        guard let result, sources.calendarAccess() else {
            replaceEvents([])
            eventState = .noAccess
            evaluate()
            return
        }
        let known = Set(loadedEvents.map(\.id))
        replaceEvents(loadedEvents + result.filter { !known.contains($0.id) })
        fetchedIntervals.append(interval)
        windowStart = interval.start
        canExtendWindow = SearchWindow.canExtend(lastYearWasEmpty: result.isEmpty, start: windowStart, now: now(), calendar: calendar)
        evaluate()
    }

    /// EventKit reported a change: fetch the searched period again.
    func eventStoreChanged() {
        guard !isClosed else { return }
        switch eventState {
        case .loaded:
            refetchTask?.cancel()
            refetchTask = Task { await refetchEvents() }
        case .loading: refetchRequested = true
        case .idle, .noAccess: break
        }
    }

    /// After a sheet over the search closed: events, completed tasks and rows are read again.
    func refresh() async {
        guard !isClosed else { return }
        if assignmentSnapshot != nil { assignmentSnapshot = sources.plannedTaskIDs() }
        if eventState == .loaded { await refetchEvents() }
        if includeCompleted, completedLoaded { await reloadCompleted() }
        if jiraState == .loaded {
            if let provider = jiraOwner, provider === sources.jira() {
                jiraResults = jiraResults.map { item in provider.record(for: item.id).map { provider.item($0) } ?? item }
            } else { clearJiraSearch() }
        }
        evaluate()
    }

    private func refetchEvents() async {
        refetchGeneration += 1
        let generation = refetchGeneration
        let intervals = fetchedIntervals
        var fresh: [CalendarEvent] = []
        var seen = Set<String>()
        for interval in intervals {
            guard let part = await sources.events(interval) else {
                guard !isClosed, generation == refetchGeneration, !Task.isCancelled else { return }
                replaceEvents([])
                eventState = .noAccess
                evaluate()
                return
            }
            for event in part where seen.insert(event.id).inserted { fresh.append(event) }
        }
        guard !isClosed, generation == refetchGeneration, !Task.isCancelled, intervals == fetchedIntervals else { return }
        replaceEvents(fresh)
        evaluate()
    }

    // MARK: Completed tasks

    private func loadCompleted() {
        isLoadingCompleted = true
        completedTask = Task { [weak self] in
            guard let self else { return }
            await reloadCompleted()
        }
    }

    private func reloadCompleted() async {
        isLoadingCompleted = true
        let result = await sources.completedTasks()
        guard !isClosed else { return }
        completed = result
        completedLoaded = true
        isLoadingCompleted = false
        evaluate()
    }

    // MARK: Online

    /// An open sheet belongs to the account that supplied its targets. A new search gets fresh sources.
    func gitHubSignedOut() {
        guard !isClosed else { return }
        githubDisconnected = true
        githubTargetsTask?.cancel()
        githubTargets = []
        online = nil
        onlineState = .idle
        searchIndex = SearchIndex()
        evaluate()
    }

    /// "Auf GitHub suchen" is offered while GitHub is connected, a text is there and events are not the only filter.
    var showsOnlineSearchRow: Bool {
        guard !githubDisconnected, sources.searchOnline != nil, query != nil, filter != .events else { return false }
        switch onlineState {
        case .idle, .failed: return true
        case .loading, .loaded: return false
        }
    }

    /// The tap on "Auf GitHub suchen": the only moment a search text leaves the device.
    func searchOnline() async {
        guard !isClosed, !githubDisconnected, let source = sources.searchOnline, let query, onlineState != .loading else { return }
        let generation = onlineGeneration
        onlineState = .loading
        let outcome: Result<[OnlineIssue], Error>
        do { outcome = .success(try await source(query.text)) } catch { outcome = .failure(error) }
        // A newer text or a closed sheet makes this answer obsolete.
        guard !isClosed, !githubDisconnected, generation == onlineGeneration else { return }
        switch outcome {
        case .success(let issues):
            online = issues
            onlineState = .loaded
        case .failure(let error):
            online = nil
            onlineState = .failed((error as? IssueSearchError) ?? .failed(error.localizedDescription))
        }
        evaluate()
    }

    // MARK: Jira Cloud

    var hasJira: Bool { sources.jira() != nil }
    var showsJiraSearch: Bool { hasJira && query != nil && filter != .events }
    var jiraTargets: [JiraScope] {
        guard !isClosed, filter == .all, let query, let provider = sources.jira() else { return [] }
        return provider.catalog.scopes.filter {
            query.match(SearchDocument(noteText: $0.title, kindLabel: "Jira " + $0.kind.heading)) != nil
        }
    }

    var jiraHits: [TaskItem] {
        guard showsJiraSearch, let jiraOwner, jiraOwner === sources.jira() else { return [] }
        let current = Set(sources.openTasks().map(\.id))
        return jiraResults.filter { !current.contains($0.id) && jiraOwner.canUse($0.id, since: jiraAccessRevision) }
    }

    var visibleJiraHits: [TaskItem] { Array(jiraHits.prefix(jiraLimit)) }
    var visibleJiraTargets: [JiraScope] { Array(jiraTargets.prefix(targetLimit)) }
    func moreJiraHits() { jiraLimit += Self.pageSize }
    func moreJiraTargets() { targetLimit += Self.pageSize }

    private func clearJiraSearch() {
        jiraResults.removeAll()
        jiraOwner = nil
        jiraState = .idle
        jiraLimit = Self.pageSize
        targetLimit = Self.pageSize
    }

    func searchJira() async {
        guard !isClosed, showsJiraSearch, let provider = sources.jira(), let query, jiraState != .loading else { return }
        let generation = onlineGeneration
        jiraOwner = provider
        jiraAccessRevision = provider.accessRevision
        jiraState = .loading
        let result: Result<[TaskItem], Error>
        do {
            result = .success(try await provider.searchOnline(query.text, excluding: Set(sources.openTasks().map(\.id))))
        } catch { result = .failure(error) }
        guard !isClosed, generation == onlineGeneration else { return }
        guard provider === sources.jira() else { clearJiraSearch(); return }
        switch result {
        case .success(let hits):
            jiraResults = hits
            jiraState = .loaded
        case .failure(let failure):
            jiraState = .failed(TaskListModel.message(for: failure, from: .jira))
        }
    }

    // MARK: GitHub repositories and projects

    /// Reads the repositories and projects at the first search text; no later keystroke asks again. A failed read leaves the list empty
    /// without a message: the section is simply not there (offline, not signed in).
    private func loadGitHubTargetsOnce() {
        guard !githubDisconnected, let source = sources.githubTargets, githubTargetsTask == nil else { return }
        githubTargetsTask = Task { [weak self] in
            let items = await source()
            guard let self, !isClosed, !Task.isCancelled else { return }
            githubTargets = items
            evaluate()
        }
    }

    // MARK: Shopping

    /// The circle of a shopping row: the source checks the item off, then the rows are read again.
    func checkOff(_ item: ShoppingSearchItem) async {
        guard !isClosed, let checkOff = sources.checkOffShopping else { return }
        await checkOff(item.id)
        evaluate()
    }

    // MARK: Results

    /// A newly locked note must disappear from the rows and the index before returning.
    func protectionChanged() {
        sources.forgetNotes()
        searchIndex = SearchIndex()
        results = .empty
        evaluate()
    }

    func evaluate() {
        evaluate(typing: false)
    }

    private func evaluate(typing: Bool) {
        matchingTask?.cancel()
        matchingTask = nil
        isMatching = false
        guard !isClosed, let query else {
            results = .empty
            assignmentSnapshot = nil
            searchIndex = SearchIndex()
            sources.forgetNotes()
            return
        }
        if eventState == .loaded, !sources.calendarAccess() {
            replaceEvents([])
            eventState = .noAccess
            searchIndex = SearchIndex()
        }
        if !loadedEvents.isEmpty, sources.selectedCalendars() != loadedSelection {
            replaceEvents(loadedEvents)
            searchIndex = SearchIndex()
        }
        var open = filter == .events ? [] : sources.openTasks()
        var finished = filter != .events && includeCompleted && completedLoaded ? completed : []
        if githubDisconnected {
            open.removeAll { $0.id.source == .github }
            finished.removeAll { $0.item.id.source == .github }
        }
        let canReadReminders = sources.remindersAccess()
        if !canReadReminders {
            open.removeAll { $0.id.source == .reminders }
            finished.removeAll { $0.item.id.source == .reminders }
        }
        let input = SearchInput(events: filter != .tasks && eventState == .loaded ? loadedEvents : nil, calendarNames: calendarNames,
                                openTasks: open, completed: finished, online: online,
                                notes: filter == .all ? sources.notes() : [], shopping: filter == .all && canReadReminders ? sources.shopping() : [],
                                settings: filter == .all ? sources.settings(query.text) : [],
                                githubTargets: filter == .all ? githubTargets : [],
                                friends: filter == .all ? sources.friends() : [])
        let request = SearchEvaluation(query: query, filter: filter, includeCompleted: includeCompleted,
                                       input: input, now: now(), calendar: calendar)
        guard request.usesBackground else {
            let rows = request.run(index: &searchIndex)
            publish(rows)
            return
        }
        let stillCurrent = sources.snapshotValidator()
        results = .empty
        isMatching = true
        matchingTask = Task { [weak self, searchIndex, sleep] in
            if typing { await sleep(.milliseconds(45)) }
            guard !Task.isCancelled else { return }
            let (rows, updated) = await request.match(using: searchIndex)
            guard let self, !Task.isCancelled, !isClosed else { return }
            matchingTask = nil
            isMatching = false
            guard stillCurrent() else {
                evaluate()
                return
            }
            self.searchIndex = updated
            publish(rows)
        }
    }

    private func publish(_ rows: SearchResults) {
        results = rows
        if assignmentSnapshot == nil, results.sections.contains(where: { $0.kind == .openTasks }) {
            assignmentSnapshot = sources.plannedTaskIDs()
        }
    }

    /// Name of the calendar an event comes from, for the row.
    func calendarName(of event: CalendarEvent) -> String? {
        calendarNames[event.calendarID]
    }

    func visibleRows(in section: SearchSection) -> [SearchRow] {
        Array(section.rows.prefix(visibleCounts[section.kind] ?? Self.pageSize))
    }

    func hiddenCount(in section: SearchSection) -> Int {
        max(0, section.rows.count - (visibleCounts[section.kind] ?? Self.pageSize))
    }

    func showMore(_ kind: SearchSectionKind) {
        visibleCounts[kind] = (visibleCounts[kind] ?? Self.pageSize) + Self.pageSize
    }

    private func resetPaging() {
        visibleCounts = [:]
    }

    /// Stops running work; answers that arrive later change nothing.
    func close() {
        isClosed = true
        matchingTask?.cancel()
        matchingTask = nil
        isMatching = false
        searchIndex = SearchIndex()
        sources.forgetNotes()
        debounceTask?.cancel()
        loadTask?.cancel()
        refetchTask?.cancel()
        completedTask?.cancel()
        githubTargetsTask?.cancel()
        // Nothing of the search outlives the sheet.
        replaceEvents([])
        githubTargets = []
        assignmentSnapshot = nil
        completed = []
        online = nil
        clearJiraSearch()
        results = .empty
    }

    #if DEBUG
    /// Lets tests wait for the debounce and the running fetch.
    func settle() async {
        await debounceTask?.value
        await loadTask?.value
        await refetchTask?.value
        await completedTask?.value
        await githubTargetsTask?.value
        while let matchingTask { await matchingTask.value }
    }
    #endif
}
