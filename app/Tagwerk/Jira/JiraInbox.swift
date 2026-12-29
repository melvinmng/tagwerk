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

    func load(_ source: JiraTaskProvider, filter requested: String? = nil, more: Bool = false) async {
        guard source.inbox === self, source.api.session.active, !source.account.accountID.isEmpty else { reset(); return }
        let choices = Self.scopes(source)
        // The global preference covers only personal tasks. An unassigned search always needs a real scope.
        let targets = choices.filter { scope in requested.map { $0 == scope.id } ?? (source.selection != nil) }
        guard !targets.isEmpty else { reset(); return }
        if requested == nil, targets.count != source.selection?.count {
            reset()
            failure = .incomplete
            return
        }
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
                let page = try await source.api.search(scope: target, condition: Self.condition, limit: 50,
                                                       expand: false, requestedFields: [
                                                        "assignee", "project", "summary", "updated", "status"
                                                       ], after: token)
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
                    if target.kind == .project && item.project.id != target.id { continue }
                    item.memberships = items[item.id]?.memberships ?? []
                    if !item.memberships.contains(target) { item.memberships.append(target) }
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
                pending.removeFirst()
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
            if reason != .network { reset() }
            failure = reason
        }
    }
}
