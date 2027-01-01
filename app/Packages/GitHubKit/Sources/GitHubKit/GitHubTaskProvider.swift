import Foundation
import Observation
import TagwerkCore

/// The viewer’s open project issues, including unassigned work.
@MainActor
@Observable
public final class GitHubTaskProvider: TaskProvider {
    public let source: TaskSource = .github
    public private(set) var offlineSince: Date?
    public private(set) var offlineReason: String?
    public private(set) var projects: [ProjectInfo] = []
    public private(set) var login: String?

    @ObservationIgnored public let api: GitHubAPI
    @ObservationIgnored let tokens: TokenManager
    @ObservationIgnored private let cache: GitHubCache
    @ObservationIgnored private let catalogStore: GitHubCatalogStore?
    @ObservationIgnored private let selectedProjectIDs: @MainActor () -> Set<String>?
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored let settling: WorkflowSettling
    /// Watches started by an editor write that reopened an issue (`watchReopenedPlacements`); they run after the write returns.
    @ObservationIgnored private var backgroundSettles: [Task<Void, Never>] = []
    /// Full records of visible issues, keyed by issue node ID (all placements, unfiltered).
    private(set) var records: [String: GitHubIssueRecord] = [:]
    /// A slow board read must not undo a newer load or confirmed assignment in the offline cache.
    @ObservationIgnored private var currentRead: UUID?
    /// Only a completed live read can supersede an in-flight creation's project lookup.
    @ObservationIgnored private var lastProjectRead: UUID?
    public private(set) var account = UUID()
    @ObservationIgnored var labelCatalogs: [String: (date: Date, labels: [RepositoryLabel])] = [:]

    @ObservationIgnored private let personalStore: (any PersonalIssuePlanStore)?
    public private(set) var viewerID: String?
    private var personalPlans: [String: PersonalIssuePlan] = [:]
    public private(set) var personalPlansUnavailable = false
    private var assignedIDs = Set<String>()
    @ObservationIgnored private var writes = Set<String>()

    private func beginWrite(_ id: String) throws {
        guard offlineSince == nil else { throw TaskWriteError.offline }
        guard writes.insert(id).inserted else {
            throw TaskWriteError.failed(String(localized: "Dieses Issue wird gerade geändert.", bundle: .module))
        }
    }

    public init(api: GitHubAPI, tokens: TokenManager, cache: GitHubCache, catalogStore: GitHubCatalogStore? = nil,
                personalStore: (any PersonalIssuePlanStore)? = nil,
                selectedProjectIDs: @escaping @MainActor () -> Set<String>?, now: @escaping () -> Date = Date.init,
                settling: WorkflowSettling = .standard) {
        self.settling = settling
        self.api = api
        self.tokens = tokens
        self.cache = cache
        self.catalogStore = catalogStore
        self.personalStore = personalStore
        self.selectedProjectIDs = selectedProjectIDs
        self.now = now
    }

    /// Tasks from the offline cache, available before the first request finishes.
    public var cachedTasks: [TaskItem] {
        if records.isEmpty, let cached = cache.load() {
            remember(cached.records)
            if projects.isEmpty { projects = Self.projects(in: cached.records) }
        }
        return displayed()
    }

    /// Projects selected when the user has not chosen any (design §12.1).
    public var defaultSelectedProjectIDs: Set<String> {
        GitHubMapping.defaultSelectedProjectIDs(projects: projects, visibleIssues: Array(records.values))
    }

    /// The provider outlives a sign-in. Previously discovered shared boards
    /// and in-memory issues must not seed the next account's project scope.
    public func forgetAccount() {
        account = UUID()
        labelCatalogs.removeAll()
        viewerID = nil
        personalPlans.removeAll()
        personalPlansUnavailable = false
        assignedIDs.removeAll()
        currentRead = nil
        lastReadCost = 0
        lastProjectRead = nil
        for task in backgroundSettles { task.cancel() }
        backgroundSettles.removeAll()
        records.removeAll()
        projects = []
        login = nil
        offlineSince = nil
        offlineReason = nil
    }

    @ObservationIgnored private var lastReadCost = 0
    public var refreshSelection: Set<String>? { selectedProjectIDs() }
    public var shouldDeferAutomaticRead: Bool {
        tokens.budget.deferBackgroundRead(now: now(), lastCost: lastReadCost) || tokens.budget.blocked(graphQL: true, now: now())
    }

    public func openTasks() async throws -> [TaskItem] {
        let read = UUID()
        currentRead = read
        do {
            // An unreadable keychain throws here and shows the cache below; only missing credentials sign out.
            guard try await tokens.hasCredentials() else { throw TaskWriteError.signedOut }
            let start = tokens.budget.graphQLWindow
            let result = try await api.openProjectIssues(selectedProjectIDs: selectedProjectIDs(),
                                                         knownProjectIDs: Set(projects.map(\.id)))
            // Check credentials before committing fetched state in case the user signed out while the request ran.
            guard try await tokens.hasCredentials() else { throw TaskWriteError.signedOut }
            guard currentRead == read else { return displayed() }
            // Concurrent activity can only make this estimate more conservative.
            if let start, let end = tokens.budget.graphQLWindow, start.reset == end.reset {
                lastReadCost = max(0, start.remaining - end.remaining)
            } else {
                lastReadCost = 0
            }
            let visible = result.issues.filter { GitHubMapping.isVisible($0, login: result.login) }
            if let viewerID, viewerID != result.viewerID {
                account = UUID()
                labelCatalogs.removeAll()
            }
            login = result.login
            viewerID = result.viewerID
            projects = result.projects
            lastProjectRead = read
            do {
                personalPlans = try result.viewerID.flatMap { try personalStore?.plans(viewerID: $0) } ?? [:]
                personalPlansUnavailable = false
            } catch {
                // A failed local read is not proof that a personal issue has no due date.
                personalPlans = [:]
                personalPlansUnavailable = true
            }
            let available = personalPlansUnavailable ? visible : visible + result.unplaced
            assignedIDs = Set(available.filter {
                AssigneeRules.contains($0.assignees, result.login)
            }.map(\.issueID))
            remember(available)
            cache.store(visible, fetchedAt: now())
            offlineSince = nil
            offlineReason = nil
            return displayed()
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            // Any read failure except an ended sign-in shows the cache (design §9: "Offline / Fehler").
            let mapped = Self.taskError(error)
            guard currentRead == read else { return displayed() }
            if mapped == .signedOut { forgetAccount(); throw mapped }
            let status = error as? GitHubAPIError
            if mapped == .accessDenied || status == .http(403) || status == .http(404) {
                forgetAccount()
                cache.store([], fetchedAt: now())
                throw TaskWriteError.accessDenied
            }
            guard let cached = cache.load() else {
                throw mapped == .offline ? TaskWriteError.failed(String(localized: "Keine Verbindung zu GitHub.", bundle: .module)) : mapped
            }
            let previous = records.values.filter { $0.placements.isEmpty && assignedIDs.contains($0.issueID) }
            remember(cached.records + previous)
            if projects.isEmpty { projects = Self.projects(in: cached.records) }
            offlineSince = cached.fetchedAt
            if case .failed(let message) = mapped { offlineReason = message } else { offlineReason = nil }
            return displayed()
        }
    }

    /// Only the paginated assigned-issue snapshot supplies candidates. Ad hoc reads
    /// from search, links and board details cannot enroll an unrelated issue.
    public var outsideProjects: [GitHubInboxIssue] {
        guard let login, viewerID != nil else { return [] }
        let selection = selectedProjectIDs() ?? defaultSelectedProjectIDs
        return assignedIDs.compactMap { id -> GitHubInboxIssue? in
            guard let record = records[id], record.isOpen, AssigneeRules.contains(record.assignees, login) else { return nil }
            let active = record.placements.filter { !GitHubMapping.isDone($0.status) }
            if !record.placements.isEmpty && active.isEmpty { return nil }
            let listed = active.contains { selection.contains($0.project.id) }
            guard !listed || personalPlans[id] != nil else { return nil }
            let projects = active.map { TaskContainer(id: $0.project.id, name: $0.project.title, colorHex: nil) }
            let item = displayedItem(record, selection: selection) ?? GitHubMapping.taskItem(record)
            return GitHubInboxIssue(item: item, personalPlan: personalPlans[id], projects: projects, listedInProject: listed)
        }.sorted { ($0.item.container.id, $0.id) < ($1.item.container.id, $1.id) }
    }

    /// Changing a personal window has no network side effects.
    public func setPersonalPlan(_ plan: PersonalIssuePlan?, issue: GitHubInboxIssue, session: UUID) throws -> TaskItem? {
        guard account == session, let viewerID, let personalStore, offlineSince == nil,
              let record = records[issue.id], let login, assignedIDs.contains(issue.id),
              record.isOpen, AssigneeRules.contains(record.assignees, login),
              issue.item.version == GitHubMapping.version(record),
              record.placements.isEmpty || (plan == nil && personalPlans[issue.id] != nil) else {
            throw TaskWriteError.accessDenied
        }
        try personalStore.set(plan, viewerID: viewerID, issueID: issue.id)
        guard try personalStore.plans(viewerID: viewerID)[issue.id] == plan else {
            throw TaskWriteError.unconfirmedDate
        }
        personalPlans[issue.id] = plan
        return displayedItem(record, selection: selectedProjectIDs() ?? defaultSelectedProjectIDs)
    }

    /// Change one label atomically; another person's concurrent labels must survive.
    public func toggleLabel(_ label: RepositoryLabel, on issue: TaskItem, selected: Bool, session: UUID) async throws -> TaskItem {
        try beginWrite(issue.id.rawValue)
        defer { writes.remove(issue.id.rawValue) }
        guard issue.id.source == .github, issue.editableFields.contains(.labels), session == account,
              let login, offlineSince == nil else { throw TaskWriteError.accessDenied }
        let viewer = (id: viewerID, login: login)
        func readTarget() async throws -> GitHubIssueRecord {
            guard session == account, let record = try await api.issue(nodeID: issue.id.rawValue, labelViewer: viewer),
                  session == account, record.issueID == issue.id.rawValue, record.repository == issue.container.id,
                  record.number == issue.url.flatMap({ Int($0.lastPathComponent) }) else { throw TaskWriteError.notFound }
            return record
        }

        // A label operation never replaces the label set or any other issue field.
        // Another user's edit may have advanced updatedAt since this editor opened.
        var fresh = try await readTarget()
        try Task.checkCancellation()
        if fresh.labels.contains(label.name) != selected {
            try await api.setIssueLabel(label, repository: fresh.repository, number: fresh.number, selected: selected)
            fresh = try await readTarget()
        }
        updateCachedAssignment(fresh, viewer: login)
        records[fresh.issueID] = AssigneeRules.belongsInTaskList(fresh.assignees, viewer: login) ? fresh : nil
        let item = displayedItem(fresh, selection: selectedProjectIDs() ?? defaultSelectedProjectIDs) ?? GitHubMapping.taskItem(fresh)
        guard fresh.labels.contains(label.name) == selected else { throw IssueLabelError.unconfirmed(current: item) }
        return item
    }

    public func task(id: TaskID) async throws -> TaskItem? {
        let session = account
        do {
            guard let record = try await api.issue(nodeID: id.rawValue) else {
                if session == account { records[id.rawValue] = nil }
                return nil
            }
            guard session == account else { throw CancellationError() }
            records[record.issueID] = record
            if record.placements.isEmpty, let item = displayedItem(record, selection: []) { return item }
            return GitHubMapping.taskItem(record)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch GitHubAPIError.network {
            guard session == account, let record = records[id.rawValue] else { return nil }
            if record.placements.isEmpty, let item = displayedItem(record, selection: []) { return item }
            return GitHubMapping.taskItem(record)
        } catch {
            throw Self.taskError(error)
        }
    }

    /// Closing moments of the issues assigned to the user, placed in a shown project and closed as completed
    /// within `interval`. Used by the day review (one day) and the week review (one week). Throws `IssueSearchError`,
    /// also when the user has not chosen projects and the projects are not loaded yet (no count instead of a false zero).
    public func closedIssueDates(in interval: DateInterval) async throws -> [Date] {
        // Without a stored choice the shown projects are derived from the loaded projects and issues. Before the first
        // load that default is empty, and an empty default would report a false zero instead of "not available".
        let explicitSelection = selectedProjectIDs()
        if explicitSelection == nil, projects.isEmpty {
            throw IssueSearchError.failed(String(localized: "Die GitHub-Projekte sind noch nicht geladen.", bundle: .module))
        }
        let viewer: String
        if let login {
            viewer = login
        } else {
            do { viewer = try await api.viewerLogin() } catch { throw IssueSearchError.from(error) }
        }
        // The search starts one day early and ends on the UTC date of the interval's end (both inclusive, whole UTC days);
        // the interval itself is applied on the device.
        let issues = try await api.closedIssues(assignedTo: viewer, closedSince: Self.utcDate(interval.start, addingDays: -1),
                                                closedUntil: Self.utcDate(interval.end))
        let shown = explicitSelection ?? defaultSelectedProjectIDs
        return issues
            .filter { $0.isCompleted && $0.closedAt >= interval.start && $0.closedAt < interval.end && !$0.projectIDs.isDisjoint(with: shown) }
            .map(\.closedAt)
            .sorted()
    }

    /// `closedIssueDates(in:).count`.
    public func closedIssueCount(in interval: DateInterval) async throws -> Int {
        try await closedIssueDates(in: interval).count
    }

    public func containers() async throws -> [TaskContainer] {
        Set(records.values.map(\.repository)).sorted().map { TaskContainer(id: $0, name: $0, colorHex: nil) }
    }

    /// Reloads the issue, compares versions and writes in a fixed order: issue fields (including closing),
    /// project fields, project status per project, reopening after a status change, assignees. The result
    /// is read again afterwards, because project workflows may change the status on their own.
    /// Repository, number and node ID of a loaded issue, for the issue chat (design §8.3).
    public func issueReference(for id: TaskID) -> (repository: String, number: Int, nodeID: String)? {
        records[id.rawValue].map { ($0.repository, $0.number, $0.issueID) }
    }

    public func addComment(_ body: String, to id: TaskID) async throws {
        try beginWrite(id.rawValue)
        defer { writes.remove(id.rawValue) }
        guard let record = records[id.rawValue] else { throw TaskWriteError.notFound }
        struct Comment: Encodable, Sendable { let body: String }
        do {
            let repository = try GitHubAPI.checked(record.repository)
            try await api.rest("POST", "repos/\(repository)/issues/\(record.number)/comments", body: Comment(body: body))
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw Self.taskError(error)
        }
    }

    public func apply(_ edit: TaskEdit, to id: TaskID, expectedVersion: String?) async throws -> TaskItem {
        try beginWrite(id.rawValue)
        defer { writes.remove(id.rawValue) }
        let startedIn = account
        do {
            guard let current = try await api.issue(nodeID: id.rawValue) else { throw TaskWriteError.notFound }
            guard startedIn == account else { throw CancellationError() }
            guard current.issueID == id.rawValue else { throw TaskWriteError.notFound }
            let currentItem = GitHubMapping.taskItem(current)
            if let expectedVersion, expectedVersion != currentItem.version {
                records[current.issueID] = current
                throw TaskWriteError.conflict(current: currentItem)
            }
            if case .set(let change) = edit.assignees {
                guard current.viewerCanAssign != false else { throw TaskWriteError.accessDenied }
                // The own login decides below whether the issue stays remembered.
                if login == nil {
                    let viewer = try await api.viewerProjects(maxPages: 1).login
                    guard startedIn == account else { throw CancellationError() }
                    login = viewer
                }
                guard AssigneeRules.applying(change, to: current.assignees).count <= AssigneeRules.maximum else {
                    throw Self.tooManyAssignees
                }
            }
            try Task.checkCancellation()
            guard offlineSince == nil else { throw TaskWriteError.offline }
            let dueTargets = try duePlacements(for: edit, in: current)
            try await write(edit, to: current, dueTargets: dueTargets)
            guard startedIn == account else { throw CancellationError() }
            guard let fresh = try await api.issue(nodeID: id.rawValue), fresh.issueID == id.rawValue else {
                throw TaskWriteError.notFound
            }
            guard startedIn == account else { throw CancellationError() }
            if case .set(let requested) = edit.due {
                for target in dueTargets {
                    guard let actual = fresh.placements.first(where: { $0.itemID == target.itemID && $0.project.id == target.project.id }),
                          actual.project.field(named: GitHubMapping.dueField)?.id == target.project.field(named: GitHubMapping.dueField)?.id,
                          actual.due.map(PlanDay.init) == requested.map(PlanDay.init) else {
                        throw TaskWriteError.unconfirmedDate
                    }
                }
            }
            if let login, !AssigneeRules.belongsInTaskList(fresh.assignees, viewer: login) {
                // Handed over: the issue no longer belongs to the user's lists. Closed issues stay
                // remembered as before, because completing and undoing build on the record.
                records[fresh.issueID] = nil
            } else {
                records[fresh.issueID] = fresh
            }
            if let login, !edit.assignees.isUnchanged || !edit.isCompleted.isUnchanged || !edit.statusChanges.isEmpty || !edit.due.isUnchanged {
                updateCachedAssignment(fresh, viewer: login)
            }
            if case .set(let closed) = edit.isCompleted, fresh.isOpen == closed ||
                (edit.gitHubCloseReason != nil && edit.gitHubCloseReason?.rawValue != fresh.stateReason) {
                throw TaskWriteError.failed(String(localized: "GitHub hat den gewählten Issue-Status nicht bestätigt. Lade das Issue neu.", bundle: .module))
            }
            offlineSince = nil
            offlineReason = nil
            let full = GitHubMapping.taskItem(fresh)
            // A listed issue comes back as the list shows it (placements of the selection only). An issue that left
            // the lists keeps all placements, so the capsule can name the other projects.
            guard unlistedReason(full) == nil else { return full }
            return displayedItem(fresh, selection: selectedProjectIDs() ?? defaultSelectedProjectIDs) ?? full
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw Self.taskError(error)
        }
    }

    /// Issues are never deleted on GitHub: "delete" closes the issue as not planned and sets
    /// "Done" in all its projects, after the usual version check.
    public func delete(_ id: TaskID, expectedVersion: String?) async throws {
        try beginWrite(id.rawValue)
        defer { writes.remove(id.rawValue) }
        do {
            guard let current = try await api.issue(nodeID: id.rawValue) else { throw TaskWriteError.notFound }
            let currentItem = GitHubMapping.taskItem(current)
            if let expectedVersion, expectedVersion != currentItem.version {
                throw TaskWriteError.conflict(current: currentItem)
            }
            guard current.viewerCanClose != false else { throw TaskWriteError.accessDenied }
            let writer = GitHubWriter(api: api)
            try await writer.updateIssue(current, title: nil, body: nil, labels: nil, state: .closeNotPlanned)
            for placement in current.placements where placement.project.canWrite {
                guard let done = GitHubMapping.doneOption(in: placement.project) else { continue }
                try await writer.setField(placement, fieldName: GitHubMapping.statusField, value: .singleSelect(done))
            }
            records[current.issueID] = nil
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw Self.taskError(error)
        }
    }

    /// Posts a comment. A comment changes the issue's version, so the fresh item is returned when
    /// the issue was unchanged before posting; callers adopt its version to avoid a false conflict.
    /// Returns `nil` when the issue had changed meanwhile or could not be refreshed after posting.
    public func addComment(to id: TaskID, body: String, expectedVersion: String) async throws -> TaskItem? {
        try beginWrite(id.rawValue)
        defer { writes.remove(id.rawValue) }
        do {
            guard let before = try await api.issue(nodeID: id.rawValue) else { throw TaskWriteError.notFound }
            let unchanged = GitHubMapping.taskItem(before).version == expectedVersion
            try await GitHubWriter(api: api).addComment(before, body: body)
            // The POST succeeded. A readback failure must not invite sending the same comment again.
            guard let fresh = try? await api.issue(nodeID: id.rawValue) else { return nil }
            records[fresh.issueID] = fresh
            return unchanged ? GitHubMapping.taskItem(fresh) : nil
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw Self.taskError(error)
        }
    }

    /// Creates an issue in `draft.containerID` (repository), assigned to `draft.assignees` or, when
    /// those are `nil`, to the viewer, and adds it to every project in `draft.subContainerIDs` (none is
    /// allowed) with the draft's field values and status: `draft.startStatus`, otherwise "Ready" or the
    /// first stage of the project that is not "Done". The status is validated against every project
    /// before the issue is created. The returned item carries the assignees GitHub actually set; an issue
    /// that is not visible for the viewer (assigned only to others, or without a project) is returned but not remembered.
    public func create(_ draft: TaskDraft) async throws -> TaskItem {
        try await create(draft, requireBatchFields: false, beforeWrite: {})
    }

    /// Revalidate the caller's approval after authentication and before each mutation, including retries.
    public func create(_ draft: TaskDraft, beforeWrite: @escaping @MainActor @Sendable () throws -> Void) async throws -> TaskItem {
        try await create(draft, requireBatchFields: true, beforeWrite: beforeWrite)
    }

    private func create(_ draft: TaskDraft, requireBatchFields: Bool,
                        beforeWrite: @escaping @MainActor @Sendable () throws -> Void) async throws -> TaskItem {
        guard let repository = draft.containerID else {
            throw TaskWriteError.failed(String(localized: "Bitte ein Repository wählen.", bundle: .module))
        }
        if let chosen = draft.assignees, chosen.count > AssigneeRules.maximum { throw Self.tooManyAssignees }
        let session = account
        let expectedViewerID = viewerID
        let originalRead = lastProjectRead
        let projectIDs = Set(draft.subContainerIDs)
        // The confirmation may have used a cached catalog. Recheck every requested
        // field against the live response before issuing a write or retrying one.
        let acceptsTarget: @Sendable (ProjectInfo) -> Bool = { project in
            guard project.canWrite else { return false }
            guard requireBatchFields else { return true }
            if draft.due != nil, project.field(named: GitHubMapping.dueField) == nil { return false }
            if draft.estimateMinutes != nil, GitHubMapping.estimateFieldName(in: project) == nil { return false }
            if let priority = draft.priority, GitHubMapping.priorityOption(priority, in: project) == nil { return false }
            return true
        }
        do {
            let tokenSession = await tokens.session
            let reader = api.inSession(tokenSession)
            let (viewer, available) = try await reader.viewerProjects(expectedViewerID: expectedViewerID, writeTargets: projectIDs)
            guard session == account, login == nil || login == viewer else { throw TaskWriteError.accessDenied }
            login = viewer
            // The creation lookup omits shared boards. It cannot replace a complete task snapshot.
            if projects.isEmpty, lastProjectRead == originalRead { projects = available }
            let targets = draft.subContainerIDs.compactMap { id in available.first { $0.id == id } }
            guard targets.allSatisfy(acceptsTarget) else { throw TaskWriteError.accessDenied }
            let startStatuses = try targets.map { try Self.startStatus(in: $0, requested: draft.startStatus) }

            let writer = GitHubWriter(api: api.inSession(tokenSession, beforeRetry: {
                let current = try await reader.viewerProjects(expectedViewerID: expectedViewerID, writeTargets: projectIDs)
                guard current.login == viewer,
                      current.projects.allSatisfy({ !projectIDs.contains($0.id) || acceptsTarget($0) })
                else { throw TaskWriteError.accessDenied }
            }, beforeSend: {
                try Task.checkCancellation()
                guard self.account == session, self.login == viewer else { throw TaskWriteError.accessDenied }
                guard self.offlineSince == nil else { throw TaskWriteError.offline }
                if self.lastProjectRead != originalRead {
                    for id in projectIDs {
                        guard self.projects.contains(where: { $0.id == id && acceptsTarget($0) }) else {
                            throw TaskWriteError.accessDenied
                        }
                    }
                }
                try beforeWrite()
            }))
            let issueID = try await writer.createIssue(repository: repository, title: draft.title, body: draft.notes,
                                                       assignees: draft.assignees ?? [viewer], labels: draft.labels)
            for (project, status) in zip(targets, startStatuses) {
                try await addToProject(project, issueID: issueID, draft: draft, status: status, writer: writer)
            }

            guard let fresh = try await reader.issue(nodeID: issueID) else { throw TaskWriteError.notFound }
            guard session == account else { throw CancellationError() }
            if GitHubMapping.isVisible(fresh, login: viewer) {
                records[fresh.issueID] = fresh
                updateCachedAssignment(fresh, viewer: viewer)
            }
            return GitHubMapping.taskItem(fresh)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw Self.taskError(error)
        }
    }

    /// Start status of a new issue in `project`: the requested one (it must exist there and must not be
    /// "Done", because the issue would be open but hidden), else the reopen option; `nil` skips the field.
    private static func startStatus(in project: ProjectInfo, requested: String?) throws -> String? {
        guard let requested else { return GitHubMapping.reopenOption(in: project) }
        if GitHubMapping.isDone(requested) {
            throw TaskWriteError.failed(String(localized: "Ein neues Issue kann nicht mit dem Status „Done“ beginnen.", bundle: .module))
        }
        guard let option = GitHubMapping.statusOption(named: requested, in: project) else {
            throw missingStatus(requested, in: project)
        }
        return option
    }

    private static func missingStatus(_ status: String, in project: ProjectInfo) -> TaskWriteError {
        .failed(String(localized: "Den Status „\(status)“ gibt es im Projekt „\(project.title)“ nicht.", bundle: .module))
    }

    private static var tooManyAssignees: TaskWriteError {
        .failed(String(localized: "Höchstens 10 Personen je Issue.", bundle: .module))
    }

    private func addToProject(_ project: ProjectInfo, issueID: String, draft: TaskDraft, status: String?,
                              writer: GitHubWriter) async throws {
        let itemID = try await writer.addToProject(projectID: project.id, contentID: issueID)
        let placement = ProjectPlacement(project: project, itemID: itemID, itemUpdatedAt: now(),
                                         status: nil, priority: nil, due: nil, estimateMinutes: nil)
        if let due = draft.due {
            try await writer.setField(placement, fieldName: GitHubMapping.dueField, value: .date(due))
        }
        if let priority = draft.priority, let option = GitHubMapping.priorityOption(priority, in: project) {
            try await writer.setField(placement, fieldName: GitHubMapping.priorityField, value: .singleSelect(option))
        }
        if let minutes = draft.estimateMinutes, let fieldName = GitHubMapping.estimateFieldName(in: project) {
            try await writer.setField(placement, fieldName: fieldName,
                                      value: .number(GitHubMapping.fieldValue(fromMinutes: minutes, fieldName: fieldName)))
        }
        if let status {
            try await writer.setField(placement, fieldName: GitHubMapping.statusField, value: .singleSelect(status))
        }
    }

    /// Repositories and projects for creating an issue: the stored catalog while it is younger than
    /// `maxAge`, otherwise fetched again. Offline, the stored catalog is returned regardless of age.
    public func catalog(maxAge: TimeInterval) async -> GitHubCatalog? {
        let stored = catalogStore?.load()
        if let stored, now().timeIntervalSince(stored.fetchedAt) < maxAge { return stored }
        do {
            async let repositories = api.accessibleRepositories()
            async let viewer = api.viewerProjects()
            let fetched = try await repositories
            // Assignable people are loaded per repository on demand; a reload keeps them for repositories that remain.
            let kept = (stored?.assignable ?? [:]).filter { fetched.contains($0.key) }
            let fresh = GitHubCatalog(repositories: fetched, projects: try await viewer.projects, fetchedAt: now(), assignable: kept)
            catalogStore?.store(fresh)
            return fresh
        } catch {
            return stored
        }
    }

    /// The stored catalog without any request, for callers that cannot wait (assistant card).
    public var storedCatalog: GitHubCatalog? { catalogStore?.load() }

    /// People who can be assigned in `repository`: the stored list while it is younger than `maxAge`,
    /// otherwise fetched again. When fetching fails, the stored list of any age is returned, else `nil`.
    public func assignableUsers(in repository: String, maxAge: TimeInterval) async -> [String]? {
        let stored = catalogStore?.load()?.assignable[repository]
        if let stored, now().timeIntervalSince(stored.fetchedAt) < maxAge { return stored.logins }
        do {
            let logins = try await api.assignableUsers(repository: repository)
            // Without a stored catalog there is nothing to attach the list to; it is returned but not kept.
            if let catalog = catalogStore?.load() {
                catalogStore?.store(catalog.withAssignable(AssignableUsers(logins: logins, fetchedAt: now()), for: repository))
            }
            return logins
        } catch {
            return stored?.logins
        }
    }

    /// An issue that was just written belongs to the user's lists while it is unassigned or assigned to the viewer and the
    /// issue sits in at least one project (`statuses` has one entry per placement, writable or not).
    /// Reading keeps using `GitHubMapping.isVisible`; this only covers the moment after a write.
    public func isListed(_ item: TaskItem) -> Bool {
        unlistedReason(item) == nil
    }

    /// Why a written issue is not in the lists: it sits in no project (the certain reason, also when others are
    /// assigned as well), it is assigned exclusively to others, or it is done in every selected project while it is
    /// still open in others. A closed issue is completed, not unlisted.
    public func unlistedReason(_ item: TaskItem) -> UnlistedReason? {
        let assignees = item.assignees ?? []
        if item.statuses.isEmpty {
            if assignedIDs.contains(item.id.rawValue), personalPlans[item.id.rawValue] != nil, assignees.contains(where: { isLogin($0) }) {
                return nil
            }
            return .noProject(others: assignees.filter { !isLogin($0) })
        }
        if let login, !AssigneeRules.belongsInTaskList(assignees, viewer: login) { return .handedOver }
        guard !item.isCompleted else { return nil }
        let selection = selectedProjectIDs() ?? defaultSelectedProjectIDs
        let inSelection = item.statuses.filter { selection.contains($0.subContainerID) }
        guard !inSelection.isEmpty, inSelection.allSatisfy({ GitHubMapping.isDone($0.current) }) else { return nil }
        let openElsewhere = item.statuses.filter { !selection.contains($0.subContainerID) && !GitHubMapping.isDone($0.current) }
        guard !openElsewhere.isEmpty else { return nil }
        return .doneInSelection(doneIn: inSelection.map(\.subContainerName), openIn: openElsewhere.map(\.subContainerName))
    }

    private func isLogin(_ candidate: String) -> Bool {
        login.map { $0.lowercased() == candidate.lowercased() } ?? false
    }

    /// Repositories offered when creating an issue.
    public func repositories() async throws -> [String] {
        do {
            return try await api.accessibleRepositories()
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw Self.taskError(error)
        }
    }

    // MARK: Helpers

    /// The full issue read also contains placements outside the user's selection.
    /// Resolve date targets before any REST write and confirm each item independently.
    private func duePlacements(for edit: TaskEdit, in record: GitHubIssueRecord) throws -> [ProjectPlacement] {
        guard !edit.due.isUnchanged else { return [] }
        let selection = selectedProjectIDs()
        let targets = record.placements.filter { placement in
            let project = placement.project
            return project.canWrite && project.field(named: GitHubMapping.dueField) != nil
                && (selection?.contains(project.id) ?? true)
                && (edit.targetSubContainerIDs?.contains(project.id) ?? true)
        }
        guard !targets.isEmpty else { throw TaskWriteError.accessDenied }
        return targets
    }

    private func write(_ edit: TaskEdit, to record: GitHubIssueRecord, dueTargets: [ProjectPlacement]) async throws {
        let writer = GitHubWriter(api: api)
        if record.placements.isEmpty && (!edit.due.isUnchanged || !edit.priority.isUnchanged || !edit.estimateMinutes.isUnchanged) {
            throw TaskWriteError.accessDenied
        }
        let writable = record.placements.filter(\.project.canWrite)
        // Everything that can fail on its own is checked before the first request, so no edit is written half.
        let explicitStatus = try Self.resolveStatusChanges(edit.statusChanges, in: writable)

        var state: IssueStateChange?
        var completion: Bool?
        if case .set(let completed) = edit.isCompleted {
            completion = completed
            state = completed ? (edit.gitHubCloseReason == .notPlanned ? .closeNotPlanned : .close) : .reopen
        }
        // A status change can finish or reopen the issue on its own (design rules 3 and 4).
        var reopensAfterStatus = false
        if completion == nil, !explicitStatus.isEmpty {
            let resulting = writable.map { explicitStatus[$0.project.id] ?? $0.status }
            if record.isOpen, explicitStatus.values.contains(where: GitHubMapping.isDone), resulting.allSatisfy(GitHubMapping.isDone) {
                // Done in every writable project: the issue is finished, otherwise it would be open but hidden.
                state = .close
            } else if !record.isOpen, explicitStatus.values.contains(where: { !GitHubMapping.isDone($0) }) {
                // The status is written first, so a failure never leaves an open issue that is Done everywhere.
                state = .reopen
                reopensAfterStatus = true
            }
        }

        guard edit.gitHubCloseReason == nil || edit.isCompleted == .set(true),
              state != .reopen || record.viewerCanReopen != false,
              (state != .close && state != .closeNotPlanned) || record.viewerCanClose != false else {
            throw TaskWriteError.accessDenied
        }
        var title: String?
        if case .set(let value) = edit.title { title = value }
        var body: String??
        if case .set(let value) = edit.notes { body = .some(value) }
        var labels: [String]?
        if case .set(let value) = edit.labels { labels = value }
        try await writer.updateIssue(record, title: title, body: body, labels: labels, state: reopensAfterStatus ? nil : state)

        let targets = writable.filter { edit.targetSubContainerIDs?.contains($0.project.id) ?? true }
        for placement in targets {
            if case .set(let due) = edit.due, dueTargets.contains(where: { $0.itemID == placement.itemID }) {
                try await writer.setField(placement, fieldName: GitHubMapping.dueField, value: due.map { .date($0) })
            }
            if case .set(let priority) = edit.priority {
                let option = priority.flatMap { GitHubMapping.priorityOption($0, in: placement.project) }
                if priority == nil || option != nil {
                    try await writer.setField(placement, fieldName: GitHubMapping.priorityField, value: option.map { .singleSelect($0) })
                }
            }
            if case .set(let minutes) = edit.estimateMinutes, let fieldName = GitHubMapping.estimateFieldName(in: placement.project) {
                let value = minutes.map { ProjectFieldValue.number(GitHubMapping.fieldValue(fromMinutes: $0, fieldName: fieldName)) }
                try await writer.setField(placement, fieldName: fieldName, value: value)
            }
        }

        // Status per project: a chosen stage wins over the one that completing or reopening implies.
        for placement in writable {
            let project = placement.project
            let option: String?
            if let chosen = explicitStatus[project.id] {
                option = chosen
            } else if let completion {
                option = completion ? GitHubMapping.doneOption(in: project) : GitHubMapping.reopenOption(in: project)
            } else {
                option = nil
            }
            if let option {
                try await writer.setField(placement, fieldName: GitHubMapping.statusField, value: .singleSelect(option))
            }
        }
        if reopensAfterStatus {
            try await writer.updateIssue(record, title: nil, body: nil, labels: nil, state: .reopen)
        }
        if state == .reopen {
            // The workflow "Item reopened" sets the start stage a few seconds later; a stage chosen in the editor is kept (`settle`).
            let chosen = writable.compactMap { placement in explicitStatus[placement.project.id].map { (placement: placement, option: $0) } }
            watchReopenedPlacements(chosen, issueID: record.issueID, writer: writer)
        }

        // Assignees come last and as a difference: adding first, removing (possibly the user) at the very
        // end. When an earlier step fails, the user is still assigned and the issue stays visible.
        if case .set(let change) = edit.assignees {
            if !change.add.isEmpty { try await writer.addAssignees(record, logins: change.add) }
            if !change.remove.isEmpty { try await writer.removeAssignees(record, logins: change.remove) }
        }
    }

    /// Maps project IDs to the option names as the project spells them. Throws when a project is not a
    /// writable placement of the issue or lacks the chosen stage.
    private static func resolveStatusChanges(_ changes: [String: String], in writable: [ProjectPlacement]) throws -> [String: String] {
        var resolved: [String: String] = [:]
        for (projectID, name) in changes {
            guard let placement = writable.first(where: { $0.project.id == projectID }) else {
                throw TaskWriteError.failed(String(localized: "Der Status lässt sich in diesem Projekt nicht ändern.", bundle: .module))
            }
            guard let option = GitHubMapping.statusOption(named: name, in: placement.project) else {
                throw missingStatus(name, in: placement.project)
            }
            resolved[projectID] = option
        }
        return resolved
    }

    /// Keep a confirmed assignment across an immediate offline restart without
    /// pretending that the rest of the snapshot was fetched again.
    private func updateCachedAssignment(_ fresh: GitHubIssueRecord, viewer: String) {
        currentRead = nil
        cache.update(issueID: fresh.issueID, with: GitHubMapping.isVisible(fresh, login: viewer) ? fresh : nil)
    }

    private func remember(_ visible: [GitHubIssueRecord]) {
        records = Dictionary(visible.map { ($0.issueID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Visible issues restricted to the selected projects, in a stable order.
    private func displayed() -> [TaskItem] {
        let selection = selectedProjectIDs() ?? defaultSelectedProjectIDs
        return records.values
            .sorted { ($0.repository, $0.number) < ($1.repository, $1.number) }
            .compactMap { displayedItem($0, selection: selection) }
    }

    /// The issue as the list shows it: placements of the selected projects only. `nil` when it is not open in any of them.
    private func displayedItem(_ record: GitHubIssueRecord, selection: Set<String>) -> TaskItem? {
        guard record.isOpen else { return nil }
        if let login, !AssigneeRules.belongsInTaskList(record.assignees, viewer: login) { return nil }
        if record.placements.isEmpty, assignedIDs.contains(record.issueID),
           let plan = personalPlans[record.issueID], let login, AssigneeRules.contains(record.assignees, login) {
            var item = GitHubMapping.taskItem(record)
            item.earliestStartDay = plan.start
            item.due = plan.due.map { DueDate(year: $0.year, month: $0.month, day: $0.day) }
            return item
        }
        var shown = record
        shown.placements = record.placements.filter { selection.contains($0.project.id) }
        guard shown.placements.contains(where: { !GitHubMapping.isDone($0.status) }) else { return nil }
        // The version must describe the whole issue, because writes compare against all its items.
        return GitHubMapping.taskItem(shown, versionOverride: GitHubMapping.version(record))
    }

    static func projects(in records: [GitHubIssueRecord]) -> [ProjectInfo] {
        var seen: [String: ProjectInfo] = [:]
        for project in records.flatMap({ $0.placements.map(\.project) }) { seen[project.id] = project }
        return seen.values.sorted { $0.number < $1.number }
    }

    static func taskError(_ error: Error) -> TaskWriteError {
        switch error {
        case let error as TaskWriteError: error
        case GitHubAuthError.signedOut: .signedOut
        case GitHubAuthError.credentialsUnreadable: .failed(String(localized: "Anmeldung derzeit nicht lesbar.", bundle: .module))
        case GitHubAuthError.network: .offline
        case GitHubAuthError.server(let message): .failed(String(localized: "GitHub-Anmeldung: \(message)", bundle: .module))
        case GitHubAPIError.network: .offline
        case GitHubAPIError.graphQL(let message): .failed(message)
        case GitHubAPIError.http(let status): .failed(String(localized: "GitHub antwortet mit Fehler \(status).", bundle: .module))
        default: .failed(error.localizedDescription)
        }
    }
}

// MARK: Board moves (#355)

/// One move of a card on the board of a project (#355): the column field of the item and, for the Status field, the state of the issue.
public struct ProjectItemMove: Sendable, Equatable {
    public enum Value: Sendable, Equatable { case singleSelectOption(String), iteration(String) }

    public let projectID: String
    public let itemID: String
    public let issueID: String
    public let fieldID: String
    public let value: Value
    /// The value before the move, to take a half-written move back; `nil` when the item had none.
    public let previous: Value?
    /// `.close` or `.reopen`; `nil` writes the field only.
    public let stateChange: IssueStateChange?
    /// The value the workflow "Item reopened" of the project is expected to write (the start stage, "Ready"), for a move that reopens
    /// the issue; `nil` when it is not known. A move into this value is not watched, and only this value is replaced by the chosen one.
    public let workflowValue: Value?

    public init(projectID: String, itemID: String, issueID: String, fieldID: String, value: Value, previous: Value?,
                stateChange: IssueStateChange?, workflowValue: Value? = nil) {
        self.projectID = projectID
        self.itemID = itemID
        self.issueID = issueID
        self.fieldID = fieldID
        self.value = value
        self.previous = previous
        self.stateChange = stateChange
        self.workflowValue = workflowValue
    }
}

/// How a board move that reopens an issue watches the item for the workflow of the project (`GitHubTaskProvider.moveProjectItem`).
public struct WorkflowSettling: Sendable {
    /// Time between two reads of the item.
    public var interval: Duration
    /// How often the item is read at most.
    public var maxChecks: Int
    /// How often the chosen value is written again at most.
    public var maxCorrections: Int
    public var sleep: @Sendable (Duration) async throws -> Void

    public init(interval: Duration, maxChecks: Int, maxCorrections: Int, sleep: @escaping @Sendable (Duration) async throws -> Void) {
        self.interval = interval
        self.maxChecks = maxChecks
        self.maxCorrections = maxCorrections
        self.sleep = sleep
    }

    /// Ten reads 1.5 s apart (15 s) and two corrections at most: at most twelve requests per move.
    public static let standard = WorkflowSettling(interval: .milliseconds(1500), maxChecks: 10, maxCorrections: 2,
                                                  sleep: { try await Task.sleep(for: $0) })
    /// Reads without waiting, for tests.
    public static let immediate = WorkflowSettling(interval: .zero, maxChecks: 10, maxCorrections: 2, sleep: { _ in })
    /// Never watches, for tests whose transport answers a fixed sequence of requests.
    public static let off = WorkflowSettling(interval: .zero, maxChecks: 0, maxCorrections: 0, sleep: { _ in })
}

/// A move that was written half and could not be taken back.
public enum ProjectItemMoveError: Error, Equatable, Sendable {
    /// The issue is closed, but the field was not written.
    case closedButNotMoved
    /// The field was written, but the issue is still closed.
    case movedButStillClosed
}

extension GitHubTaskProvider {
    /// Writes the move in the order of rule 10 of the plan and takes a half-written move back: into "Done" the issue is closed first and
    /// the field written second, out of "Done" the field first and the issue reopened second, so a failing first step leaves nothing to
    /// take back and the state "open and Done" never exists. This deliberately does not follow the rule of
    /// `apply(_:to:expectedVersion:)` (#27: close only when "Done" in every writable project): a move on the board closes and reopens
    /// the issue directly. The method reads neither the catalog nor `records`; it works with the IDs it is given.
    /// A move that reopens the issue into another column than the one the workflow "Item reopened" sets then watches the item and
    /// writes the chosen value again when the workflow replaced it (`settle`), so the call returns up to
    /// `settling.maxChecks * settling.interval` later (usually right after the correction); the caller keeps the card locked until then. Throws `TaskWriteError`, or `ProjectItemMoveError` when taking the move back failed as well.
    public func moveProjectItem(_ move: ProjectItemMove) async throws {
        try beginWrite(move.issueID)
        defer { writes.remove(move.issueID) }
        let writer = GitHubWriter(api: api)
        func writeField(_ value: ProjectItemMove.Value?) async throws {
            if let value {
                try await writer.setFieldValue(projectID: move.projectID, itemID: move.itemID, fieldID: move.fieldID, value: value)
            } else {
                try await writer.clearFieldValue(projectID: move.projectID, itemID: move.itemID, fieldID: move.fieldID)
            }
        }
        do {
            switch move.stateChange {
            case nil:
                try await writeField(move.value)
            case .close?, .closeNotPlanned?:
                try await Self.changeState(writer, issueID: move.issueID, close: true, notPlanned: move.stateChange == .closeNotPlanned)
                do {
                    try await writeField(move.value)
                } catch {
                    do {
                        try await Self.changeState(writer, issueID: move.issueID, close: false)
                    } catch {
                        throw ProjectItemMoveError.closedButNotMoved
                    }
                    throw error
                }
            case .reopen?:
                try await writeField(move.value)
                do {
                    try await Self.changeState(writer, issueID: move.issueID, close: false)
                } catch {
                    do {
                        try await writeField(move.previous)
                    } catch {
                        throw ProjectItemMoveError.movedButStillClosed
                    }
                    throw error
                }
                // The workflow "Item reopened" of the project sets the status a few seconds after the reopening: see `settle`.
                await settle(writer, move)
            }
        } catch let error as ProjectItemMoveError {
            throw error
        } catch {
            throw Self.taskError(error)
        }
    }

    /// Watches the field of a reopened item and writes the chosen value again when the workflow "Item reopened" of the project has
    /// replaced it (#355 follow-up). GitHub runs that workflow a few seconds after the reopening (observed: 2 to 5 s) and writes the
    /// status the project configures ("Ready"), whatever the board move chose; the order of the two writes does not matter, because the
    /// workflow runs after both. The item is read `settling.maxChecks` times, `settling.interval` apart, and the chosen value is
    /// written again at most `settling.maxCorrections` times. Once a correction is confirmed by the next read, the watch ends.
    ///
    /// With a known `workflowValue`, a move into that value is not watched at all (nothing to correct), and only that value is
    /// replaced: any other value was written by someone else after the move (another device, the web), so the watch ends and keeps it.
    /// The move itself is written at this point: a failing read or write (offline, no right) ends the watch without an error, and the
    /// project shows what GitHub holds when it is read again. Only a move that reopened an issue is watched; a move into "Done" agrees
    /// with the workflow "Item closed".
    func settle(_ writer: GitHubWriter, _ move: ProjectItemMove) async {
        guard case .singleSelectOption = move.value, move.value != move.workflowValue else { return }
        var corrections = 0
        for _ in 0..<settling.maxChecks {
            do {
                try await settling.sleep(settling.interval)
                let current = try await writer.fieldValue(itemID: move.itemID, fieldID: move.fieldID)
                if current == move.value {
                    if corrections > 0 { return }
                    continue
                }
                if let expected = move.workflowValue, current != expected { return }
                guard corrections < settling.maxCorrections else { return }
                try await writer.setFieldValue(projectID: move.projectID, itemID: move.itemID, fieldID: move.fieldID, value: move.value)
                corrections += 1
            } catch {
                return
            }
        }
    }

    /// Starts `settle` for every project in which an editor write reopened the issue into another stage than the start stage
    /// (`GitHubMapping.reopenOption`, the stage the workflow "Item reopened" sets). The watch runs after the write returns, so saving an
    /// edit never waits for it; a later read shows the settled state.
    private func watchReopenedPlacements(_ chosen: [(placement: ProjectPlacement, option: String)], issueID: String, writer: GitHubWriter) {
        let moves = chosen.compactMap { entry -> ProjectItemMove? in
            let project = entry.placement.project
            guard let field = project.field(named: GitHubMapping.statusField), let optionID = field.options[entry.option],
                  let start = GitHubMapping.reopenOption(in: project), let startID = field.options[start], startID != optionID else { return nil }
            return ProjectItemMove(projectID: project.id, itemID: entry.placement.itemID, issueID: issueID, fieldID: field.id,
                                   value: .singleSelectOption(optionID), previous: nil, stateChange: .reopen,
                                   workflowValue: .singleSelectOption(startID))
        }
        guard !moves.isEmpty, settling.maxChecks > 0 else { return }
        backgroundSettles.removeAll { $0.isCancelled }
        backgroundSettles.append(Task { [weak self] in
            for move in moves { await self?.settle(writer, move) }
        })
    }

    /// Waits for the watches an editor write started (`watchReopenedPlacements`); for tests.
    func waitForBackgroundSettles() async {
        let tasks = backgroundSettles
        backgroundSettles.removeAll()
        for task in tasks { await task.value }
    }

    /// Closes or reopens the issue. When GitHub answers with a GraphQL error and the issue already has the target state (a workflow of
    /// the project or another person was faster), the step counts as done.
    private static func changeState(_ writer: GitHubWriter, issueID: String, close: Bool, notPlanned: Bool = false) async throws {
        do {
            if close {
                try await writer.closeIssue(id: issueID, notPlanned: notPlanned)
            } else {
                try await writer.reopenIssue(id: issueID)
            }
        } catch GitHubAPIError.graphQL(let message) {
            if let isOpen = try? await writer.issueIsOpen(id: issueID), isOpen == !close { return }
            throw GitHubAPIError.graphQL(message)
        }
    }
}
