import Foundation
import Observation

/// An in-memory view of unassigned work. Never seed the task cache or project statistics from it.
@MainActor
@Observable
final class JiraInbox {
    static let condition = "assignee IS EMPTY AND statusCategory != Done"
    private(set) var rows: [JiraRecord] = []
    private(set) var revision = 0
    private(set) var isLoading = false
    private(set) var failure: JiraFailure?
    private(set) var fetchedAt: Date?
    private(set) var filter: String?
    @ObservationIgnored private var refresh: (id: UUID, task: Task<Void, Never>)?
    private var remaining: [JiraScope] = []
    private var cursor: String?
    private var visited = Set<String>()
    private var excluded = Set<String>()

    var hasMore: Bool { !remaining.isEmpty }
    var isOffline: Bool { failure == .network }

    func count(at date: Date) -> Int? {
        guard let fetchedAt, (0..<300).contains(date.timeIntervalSince(fetchedAt)), !hasMore, !isLoading,
              failure == nil, filter == nil else { return nil }
        return rows.count
    }

    func contains(_ row: JiraRecord) -> Bool {
        !isLoading && failure == nil && rows.contains { $0.taskID == row.taskID && $0.version == row.version && $0.memberships == row.memberships }
    }

    func reset() {
        refresh = nil
        revision += 1
        rows = []
        filter = nil
        remaining = []
        cursor = nil
        visited = []
        excluded = []
        isLoading = false
        failure = nil
        fetchedAt = nil
    }

    static func scopes(_ provider: JiraTaskProvider) -> [JiraScope] {
        provider.catalog.scopes.filter { provider.selection?.contains($0.id) ?? true }
    }

    /// The unassigned query is independent of the assigned task snapshot. Filter,
    /// directory and account changes invalidate the page, including its cursor.
    func refreshForNavigation(_ source: JiraTaskProvider, filter requested: String? = nil,
                              manual: Bool = false, now: Date = Date()) async {
        guard source.inbox === self, source.api.session.active, !source.account.accountID.isEmpty else { reset(); return }
        if filter != requested {
            reset()
            filter = requested
        }
        if let refresh { await refresh.task.value; return }
        if !manual, failure == nil, let fetchedAt,
           (0..<TaskListModel.navigationAge).contains(now.timeIntervalSince(fetchedAt)) { return }
        let id = UUID()
        let task = Task {
            guard self.refresh?.id == id else { return }
            await self.load(source, filter: requested)
            if self.refresh?.id == id { self.refresh = nil }
        }
        refresh = (id, task)
        await task.value
    }

    func load(_ source: JiraTaskProvider, filter requested: String? = nil, more: Bool = false) async {
        guard source.inbox === self, source.api.session.active, !source.account.accountID.isEmpty else { reset(); return }
        let choices = Self.scopes(source)
        let automatic = requested == nil && source.selection == nil
        let targets = choices.filter { scope in requested.map { $0 == scope.id } ?? (!automatic || scope.kind == .project) }
        if automatic && source.catalog.unavailable.contains(.project) {
            reset()
            failure = source.catalog.incomplete.contains(.project) ? .incomplete : .access
            return
        }
        if requested == nil, let selection = source.selection, targets.count != selection.count {
            reset()
            failure = .incomplete
            return
        }
        guard !targets.isEmpty else { reset(); return }
        if more {
            guard !isLoading, hasMore, filter == requested else { return }
        } else {
            if filter != requested { reset() }
            remaining = targets
            filter = requested
            cursor = nil
            visited = []
            excluded = []
        }
        revision += 1
        let request = revision
        let account = source.account
        let selection = source.selection
        isLoading = true
        failure = nil
        defer { if request == revision { isLoading = false } }
        var pending = remaining
        var token = cursor
        var seen = visited
        var omitted = excluded
        var items = Dictionary(uniqueKeysWithValues: (more ? rows : []).map { ($0.id, $0) })
        do {
            // Bound work even for a directory with many empty boards.
            for _ in 0..<4 {
                guard let target = pending.first else { break }
                // Search only catalogued projects. Boards and saved filters remain independent opt-in scopes.
                let batch = Array(pending.prefix(automatic ? 50 : 1))
                let page = try await source.api.inboxPage(in: batch, after: token)
                try Task.checkCancellation()
                guard revision == request, source.api.session.active, source.account == account,
                      source.selection == selection else { return }
                for raw in page.issues {
                    var item = try JiraRecord(raw, site: account.site)
                    guard raw["fields"].fields?["assignee"] == .null, !item.done, item.assignee == nil else {
                        omitted.insert(item.id)
                        items[item.id] = nil
                        continue
                    }
                    guard !omitted.contains(item.id) else { continue }
                    let membership: JiraScope
                    if target.kind == .project {
                        guard let project = batch.first(where: { $0.id == item.project.id }) else { continue }
                        membership = project
                    } else { membership = target }
                    item.memberships = items[item.id]?.memberships ?? []
                    if !item.memberships.contains(membership) { item.memberships.append(membership) }
                    items[item.id] = item
                }
                if page.truncated {
                    guard let next = page.nextPageToken, !next.isEmpty, seen.insert(next).inserted else {
                        throw JiraFailure.incomplete
                    }
                    token = next
                    break
                }
                token = nil
                seen = []
                pending.removeFirst(batch.count)
                if items.count >= 50 { break }
            }
            rows = items.values.sorted { ($0.project.title, $0.key) < ($1.project.title, $1.key) }
            remaining = pending
            cursor = token
            visited = seen
            excluded = omitted
            fetchedAt = Date()
        } catch {
            guard revision == request else { return }
            if error is CancellationError || Task.isCancelled { reset(); return }
            let reason = error as? JiraFailure ?? .network
            if reason != .network && reason != .rateLimit {
                reset()
                filter = requested
            }
            failure = reason
        }
    }
}

extension JiraAPI {
    func inboxPage(in scopes: [JiraScope], after token: String?) async throws -> JiraPage {
        guard let first = scopes.first else { throw JiraFailure.invalidInput }
        let fields = ["assignee", "project", "summary", "updated", "status"]
        if scopes.count == 1 {
            return try await search(scope: first, condition: JiraInbox.condition, limit: 50,
                                    expand: false, requestedFields: fields, after: token)
        }
        guard scopes.allSatisfy({ $0.kind == .project && $0.cloud == account.site.id &&
            JiraJSON.string($0.number).numericID != nil }) else { throw JiraFailure.invalidInput }
        let ids = scopes.map(\.number).joined(separator: ",")
        return try await search(scope: nil, condition: "project in (\(ids)) AND \(JiraInbox.condition)",
                                limit: 50, expand: false, requestedFields: fields, after: token)
    }
}

extension JiraInbox {
    /// An assigned-task sync cannot confirm that there is no unassigned work.
    /// Keep a manual check available without querying boards in the background.
    func entry(at now: Date, lastSync: Date?, live: Bool) -> InboxEntry {
        let current = fetchedAt.map { (lastSync ?? .distantPast) <= $0 } == true
        let confirmed = live && current && count(at: now) != nil
        return InboxEntry(count: filter == nil ? rows.count : 0, confirmed: confirmed)
    }
}
