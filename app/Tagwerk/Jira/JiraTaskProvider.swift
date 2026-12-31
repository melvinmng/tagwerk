import Foundation
import Observation
import TagwerkCore

/// Only a complete, current list replaces the cache. Reading a foreign card or a search hit never enrolls it.
@MainActor
@Observable
final class JiraTaskProvider: TaskProvider {
    let source = TaskSource.jira
    let api: JiraAPI
    let cache: JiraCache
    let inbox = JiraInbox()
    private(set) var account: JiraAccount
    private(set) var catalog: JiraCatalog
    private(set) var selection: Set<String>?
    private(set) var offlineSince: Date?
    private(set) var offlineReason: String?
    private(set) var scopeWarning: String?
    private(set) var records: [String: JiraRecord] = [:]
    private var listed = Set<String>()
    private var generation = 0
    private var fetchedAt: Date?
    private var directoryDate: Date?
    private var writes = Set<String>()
    @ObservationIgnored var onIssueAccessLost: ((TaskID) -> Void)?
    @ObservationIgnored var onSessionEnded: (() -> Void)?
    private(set) var accessRevision = 0
    private var revokedAt: [TaskID: Int] = [:]
    private let persistSelection: (Set<String>?) -> Void
    private let now: () -> Date

    init(api: JiraAPI, cache: JiraCache, selection: Set<String>? = nil,
         persistSelection: @escaping (Set<String>?) -> Void = { _ in }, now: @escaping () -> Date = Date.init) {
        self.api = api
        self.account = api.account
        self.cache = cache
        self.selection = selection
        self.persistSelection = persistSelection
        self.now = now
        let saved = cache.load()
        self.catalog = saved?.catalog ?? JiraCatalog()
        api.onExpired = { [weak self] in
            self?.clear()
            self?.onSessionEnded?()
        }
        if let saved, saved.selection == selection {
            remember(saved.records)
            fetchedAt = saved.fetchedAt
        }
    }

    var cachedTasks: [TaskItem] {
        listed.sorted().compactMap { records[$0] }.map(item)
    }

    func invalidateDirectory() { directoryDate = nil }

    func choose(_ ids: Set<String>?, persist: Bool = true) {
        if persist { persistSelection(ids) }
        guard selection != ids else { return }
        inbox.reset()
        generation += 1
        selection = ids
        scopeWarning = nil
        listed.removeAll()
        records.removeAll()
        directoryDate = nil
        fetchedAt = nil
        offlineSince = nil
        offlineReason = nil
    }

    func clear() {
        inbox.reset()
        api.session.invalidate()
        generation += 1
        cache.clear()
        revokedAt.removeAll()
        catalog = JiraCatalog()
        records.removeAll()
        listed.removeAll()
        directoryDate = nil
        fetchedAt = nil
    }

    func containers() async throws -> [TaskContainer] {
        guard account.site.canWrite else { return [] }
        return catalog.projects.map { TaskContainer(id: $0.id, name: $0.title, colorHex: nil) }
    }

    func record(for id: TaskID) -> JiraRecord? { id.source == .jira ? records[id.rawValue] : nil }

    func item(_ record: JiraRecord) -> TaskItem {
        record.item(site: account.site, priorities: catalog.priorities)
    }

    func issueID(_ id: TaskID) throws -> String {
        let parts = id.rawValue.split(separator: ":", omittingEmptySubsequences: false)
        guard id.source == .jira, parts.count == 2, parts[0] == account.site.id,
              let value = JiraJSON.string(String(parts[1])).numericID else { throw JiraFailure.invalidInput }
        return value
    }

    func isListed(_ item: TaskItem) -> Bool {
        item.id.source == .jira && listed.contains(item.id.rawValue)
    }

    func unlistedReason(_ item: TaskItem) -> UnlistedReason? {
        guard !isListed(item), !item.isCompleted else { return nil }
        return item.assignees?.contains(account.accountID) == true ? .noProject(others: []) : .handedOver
    }

    private func remember(_ values: [JiraRecord]) {
        records = Dictionary(values.map { ($0.taskID.rawValue, $0) }, uniquingKeysWith: { first, _ in first })
        listed = Set(records.keys)
    }

    private func persist() {
        guard let fetchedAt, api.session.active else { return }
        cache.store(JiraSnapshot(selection: selection, catalog: catalog, records: listed.compactMap { records[$0] },
                                 fetchedAt: fetchedAt))
    }

    private func scopes(in catalog: JiraCatalog) throws -> [JiraScope?] {
        guard let selection else { return [nil] }
        let selected = catalog.scopes.filter { selection.contains($0.id) }
        // Never widen a missing or empty selection to the whole instance.
        for id in selection.subtracting(selected.map(\.id)) {
            let parts = id.split(separator: ":")
            if parts.count == 3, let kind = JiraScope.Kind(rawValue: String(parts[1])), catalog.incomplete.contains(kind) {
                throw JiraFailure.incomplete
            }
        }
        return selected
    }

    func openTasks() async throws -> [TaskItem] {
        generation += 1
        let epoch = generation
        do {
            if account.accountID.isEmpty {
                let me = try await api.request("rest/api/3/myself")
                account = try await api.session.restoreIdentity(me)
            }
            // The assigned search is authoritative on every sync. A recent directory is
            // sufficient for automatic mode, but manual requests must validate their scopes.
            let reuse = selection == nil && directoryDate.map { (0..<300).contains(now().timeIntervalSince($0)) } == true
            var fresh = reuse ? catalog : try await api.catalog(previous: catalog)
            guard epoch == generation, api.session.active else { return cachedTasks }
            let targets = try scopes(in: fresh)
            for case let board? in targets where board.kind == .board {
                do {
                    let configuration = try await api.configuration(for: board)
                    fresh.estimatesByBoard[board.id] = JiraBoard.estimateField(configuration)
                } catch JiraFailure.expired { throw JiraFailure.expired }
                catch is CancellationError { throw CancellationError() }
                catch {
                    // A missing optional board metric cannot hide the issues that are still accessible.
                    continue
                }
            }
            var missing = targets.count != selection?.count && selection != nil
            var merged: [String: JiraRecord] = [:]
            for target in targets {
                do {
                    let page = try await api.search(scope: target, condition: JiraAPI.mine)
                    let details: [String: JiraJSON] = target?.kind == .board ? [:] : try await api.blockerDetails(for: page.issues)
                    for raw in page.issues {
                        var record = try JiraRecord(raw, site: account.site, blockerDetails: details)
                        guard !record.done, record.assignee?.id == account.accountID else { continue }
                        if let target, target.kind == .project, target.id != record.project.id { continue }
                        if let prior = merged[record.id] {
                            if record.fields.writable.isEmpty { record = prior }
                            record.memberships = prior.memberships
                        }
                        if let target, !record.memberships.contains(target) { record.memberships.append(target) }
                        merged[record.id] = record
                    }
                } catch let error as JiraFailure where target != nil && (error == .access || error == .missing) {
                    // A directory entry can outlive permission to list its issues.
                    fresh.scopes.removeAll { $0.id == target?.id }
                    missing = true
                }
            }
            try await enrich(&merged, catalog: fresh)
            try Task.checkCancellation()
            guard epoch == generation, api.session.active else { return cachedTasks }
            var known = Set(fresh.scopes.map(\.id))
            if selection == nil {
                // A new assignment may arrive before the next directory refresh.
                for project in merged.values.map(\.project).sorted(by: { $0.id < $1.id }) where known.insert(project.id).inserted {
                    fresh.scopes.append(project)
                }
            }
            if !reuse { directoryDate = fresh.incomplete.isEmpty ? now() : nil }
            for scope in catalog.scopes where !known.contains(scope.id) {
                cache.forgetBoard(scope.reference.key)
            }
            if Set(catalog.scopes) != Set(fresh.scopes) { inbox.reset() }
            catalog = fresh
            scopeWarning = missing ? String(localized: "Ein Teil deiner Jira-Auswahl ist nicht mehr verfügbar. Prüfe die Quellen.") : nil
            remember(Array(merged.values))
            fetchedAt = now()
            offlineSince = nil
            offlineReason = nil
            persist()
            return cachedTasks
        } catch is CancellationError {
            throw CancellationError()
        } catch JiraFailure.expired {
            throw TaskWriteError.signedOut
        } catch {
            guard epoch == generation, api.session.active else { return cachedTasks }
            if error as? JiraFailure == .access {
                inbox.reset()
                cache.clear()
                catalog = JiraCatalog()
                offlineSince = nil
                offlineReason = nil
                remember([])
                directoryDate = nil
                fetchedAt = nil
                throw TaskWriteError.failed(JiraFailure.access.message)
            }
            guard let fetchedAt else { throw JiraFailure.mapped(error) }
            offlineSince = fetchedAt
            offlineReason = (error as? JiraFailure)?.message
            return cachedTasks
        }
    }

    /// The Software representation can omit edit metadata and parent due dates. Hydrate those IDs in bounded batches.
    private func enrich(_ merged: inout [String: JiraRecord], catalog: JiraCatalog) async throws {
        var ids = Set(merged.values.filter { $0.memberships.contains { $0.kind == .board } }.map(\.id))
        ids.formUnion(merged.values.compactMap { $0.parent?.id.split(separator: ":").last.map(String.init) }
            .filter { merged[$0] == nil })
        let ordered = ids.sorted()
        var parents: [String: JiraRecord] = [:]
        for start in stride(from: 0, to: ordered.count, by: 50) {
            let batch = ordered[start..<min(start + 50, ordered.count)]
            let page = try await api.search(scope: nil, condition: "id in (\(batch.joined(separator: ",")))",
                                            boardFields: catalog.estimateFields)
            let details = try await api.blockerDetails(for: page.issues.filter { $0["id"].numericID.map { merged[$0] != nil } == true })
            for raw in page.issues {
                let scopes = raw["id"].numericID.flatMap { merged[$0]?.memberships } ?? []
                var record = try JiraRecord(raw, site: account.site, boardFields: catalog.estimates(for: scopes), blockerDetails: details)
                if let original = merged[record.id] {
                    record.memberships = original.memberships
                    merged[record.id] = !record.done && record.assignee?.id == account.accountID ? record : nil
                } else { parents[record.id] = record }
            }
        }
        for id in Array(merged.keys) {
            guard let parent = merged[id]?.parent, let number = parent.id.split(separator: ":").last.map(String.init),
                  let data = merged[number] ?? parents[number] else { continue }
            merged[id]?.parent = EpicInfo(id: parent.id, number: parent.number, title: data.title, due: data.due, isEpic: data.isEpic)
        }
    }

    /// Older in-flight reads and search results cannot restore a revoked issue. Other issues remain usable.
    func canUse(_ id: TaskID, since revision: Int) -> Bool {
        api.session.active && (revokedAt[id] ?? 0) <= revision
    }

    private func removeInaccessibleIssue(_ id: TaskID) {
        inbox.reset()
        generation += 1
        accessRevision += 1
        revokedAt[id] = accessRevision
        records[id.rawValue] = nil
        listed.remove(id.rawValue)
        for key in Array(records.keys) where records[key]?.parent?.id == id.rawValue { records[key]?.parent = nil }
        cache.removeIssueFromBoards(id.rawValue)
        persist()
        onIssueAccessLost?(id)
    }

    /// All mutations obtain their own current copy. A cached task is never a substitute for this check.
    func fresh(_ id: TaskID, transitions: Bool = true, permissions: Bool = true,
               resolvingBlockers: Bool = true, requireUnassigned: Bool = false) async throws -> JiraRecord {
        let number = try issueID(id)
        let revision = accessRevision
        var rights: Set<String>?
        if !account.site.canWrite {
            rights = []
        } else if permissions {
            do { rights = try await api.permissions(number) }
            catch JiraFailure.access { rights = [] }
            catch JiraFailure.missing { rights = [] }
        }
        var steps: [JiraTransition]?
        if !account.site.canWrite {
            steps = []
        } else if transitions {
            do { steps = try await api.transitions(number) }
            catch JiraFailure.access { steps = [] }
            catch JiraFailure.missing { steps = [] }
        }
        // Read the version last so that metadata requests do not extend the window for concurrent edits.
        let placements = records[id.rawValue]?.memberships
        let boardFields = placements.map { catalog.estimates(for: $0) } ?? catalog.estimateFields
        let response: JiraJSON
        do {
            response = try await api.issue(number, boardFields: boardFields)
        } catch let failure as JiraFailure where failure == .access || failure == .missing {
            // Only a definitive denial of the issue itself revokes its content. A forbidden field is not enough.
            removeInaccessibleIssue(id)
            throw failure
        }
        if requireUnassigned, response["fields"].fields?["assignee"] != .null { throw JiraFailure.changed }
        // Keep pre-write version checks adjacent to the write. Resolve names only for displayed results.
        let details: [String: JiraJSON] = resolvingBlockers ? try await api.blockerDetails(for: [response]) : [:]
        guard canUse(id, since: revision) else { throw JiraFailure.missing }
        var record = try JiraRecord(response, site: account.site, boardFields: boardFields, blockerDetails: details)
        guard record.taskID == id else { throw JiraFailure.invalidResponse }
        if let steps { record.transitions = steps }
        record.permissions = rights
        if let previous = records[id.rawValue] {
            record.memberships = previous.memberships
            if let parent = previous.parent, record.parent?.id == parent.id, record.parent?.due == nil { record.parent = parent }
        }
        return record
    }

    func task(id: TaskID) async throws -> TaskItem? {
        do {
            let record = try await fresh(id)
            records[id.rawValue] = record
            return item(record)
        } catch JiraFailure.network {
            if let record = record(for: id) { return item(record) }
            throw TaskWriteError.failed(JiraFailure.network.message)
        } catch { throw JiraFailure.mapped(error) }
    }

    private func checkWritable() throws {
        guard api.session.active else { throw TaskWriteError.signedOut }
        guard offlineSince == nil, !account.accountID.isEmpty else { throw TaskWriteError.offline }
        guard account.site.canWrite else { throw TaskWriteError.failed(JiraFailure.access.message) }
    }

    /// The search index may lag a write. Reconcile only the modified ID against dynamic filters and boards.
    private func memberships(of record: JiraRecord, in ids: Set<String>) async throws -> [JiraScope] {
        var matches: [JiraScope] = []
        for scope in catalog.scopes where ids.contains(scope.id) {
            if scope.kind == .project {
                if record.project.id == scope.id { matches.append(scope) }
            } else {
                let page = try await api.search(scope: scope, condition: "id = \(record.id)", limit: 1,
                                                reconcile: record.id, expand: false)
                if page.issues.contains(where: { $0["id"].numericID == record.id }) { matches.append(scope) }
            }
        }
        return matches
    }

    private func adopt(_ record: JiraRecord) async throws -> TaskItem {
        let revision = accessRevision
        let mine = !record.done && record.assignee?.id == account.accountID
        var value = record
        var selected: Set<String>?
        repeat {
            selected = selection
            if mine, let selected {
                value.memberships = try await memberships(of: record, in: selected)
            } else {
                value.memberships = []
            }
            guard canUse(record.taskID, since: revision) else { throw JiraFailure.missing }
            // Only repeat the membership read if a filter changed. Never replay the original write.
        } while selected != selection
        generation += 1
        records[value.taskID.rawValue] = value
        if mine && (selected == nil || !value.memberships.isEmpty) { listed.insert(value.taskID.rawValue) }
        else { listed.remove(value.taskID.rawValue) }
        persist()
        return item(value)
    }

    /// A board administrator can change the estimation field without modifying the issue version.
    private func verifyEstimates(_ changes: [BoardEstimate]) async throws {
        for change in changes {
            let boards = catalog.scopes.filter { catalog.estimatesByBoard[$0.id]?.id == change.id }
            var matches = false
            for board in boards {
                let config = try await api.configuration(for: board)
                if JiraBoard.estimateField(config)?.id == change.id { matches = true; break }
            }
            guard matches else { throw JiraFailure.changed }
        }
    }

    func assignFromInbox(_ row: JiraRecord, to person: String) async throws {
        guard !person.isEmpty else { throw JiraFailure.invalidInput }
        var edit = TaskEdit()
        edit.assignees = .set(AssigneeChange(add: [person]))
        let actual = try await writeFromInbox(row, edit: edit)
        guard actual.assignees == [person] else { throw JiraFailure.unknownWrite }
    }

    func transitionFromInbox(_ row: JiraRecord, action: JiraTransition, inputs: [String: String]) async throws {
        var edit = TaskEdit()
        edit.statusChanges[row.project.id] = action.label
        edit.transitionID = action.id
        edit.transitionFields = inputs
        _ = try await writeFromInbox(row, edit: edit, action: action)
    }

    private func writeFromInbox(_ row: JiraRecord, edit: TaskEdit, action: JiraTransition? = nil) async throws -> TaskItem {
        try checkWritable()
        guard let scope = row.memberships.first, inbox.contains(row),
              writes.insert(row.taskID.rawValue).inserted else { throw JiraFailure.changed }
        defer { writes.remove(row.taskID.rawValue) }
        let revision = inbox.revision
        let page = try await api.search(scope: scope, condition: "id = \(row.id) AND \(JiraInbox.condition)",
                                        limit: 1, expand: false)
        guard page.issues.first?["id"].numericID == row.id, inbox.revision == revision,
              inbox.contains(row), api.session.active else { throw JiraFailure.changed }
        let before = try await fresh(row.taskID, transitions: action != nil, resolvingBlockers: false, requireUnassigned: true)
        try Task.checkCancellation()
        try checkWritable()
        guard inbox.revision == revision, inbox.contains(row), before.version == row.version,
              before.assignee == nil, !before.done else { throw JiraFailure.changed }
        if let action {
            guard action.supportsEditor, before.transitions.contains(action),
                  before.permissions?.contains("TRANSITION_ISSUES") == true else { throw JiraFailure.changed }
        }
        let plan = try JiraWrite.edit(edit, current: before, site: account.site, priorities: catalog.priorities)
        // An interrupted write has an unknown outcome. Never offer the stale row for a second attempt.
        defer { inbox.reset() }
        return try await perform(plan, on: before)
    }

    func apply(_ edit: TaskEdit, to id: TaskID, expectedVersion: String?) async throws -> TaskItem {
        try checkWritable()
        guard writes.insert(id.rawValue).inserted else { throw TaskWriteError.failed(JiraFailure.changed.message) }
        defer { writes.remove(id.rawValue) }
        do {
            try await verifyEstimates(edit.boardEstimates)
            let before = try await fresh(id, resolvingBlockers: false)
            if let expectedVersion, expectedVersion != before.version {
                records[id.rawValue] = before
                throw TaskWriteError.conflict(current: item(before))
            }
            let plan = try JiraWrite.edit(edit, current: before, site: account.site, priorities: catalog.priorities)
            if let transition = plan.transition, let displayed = records[id.rawValue],
               !edit.statusChanges.isEmpty, let old = displayed.transitions.first(where: { $0.label == transition.label }),
               old.id != transition.id || old.target != transition.target { throw JiraFailure.changed }
            return try await perform(plan, on: before)
        } catch JiraFailure.changed {
            if let current = try? await fresh(id) { throw TaskWriteError.conflict(current: item(current)) }
            throw TaskWriteError.failed(JiraFailure.changed.message)
        } catch { throw JiraFailure.mapped(error) }
    }

    func perform(_ plan: JiraWrite, on before: JiraRecord) async throws -> TaskItem {
        let path = "rest/api/3/issue/\(before.id)"
        if !plan.fields.isEmpty {
            _ = try await api.request(path, method: "PUT", body: .object(["fields": .object(plan.fields)]), write: true)
        }
        if let transition = plan.transition {
            do {
                if !plan.fields.isEmpty {
                    let refreshed = try await fresh(before.taskID, resolvingBlockers: false)
                    guard refreshed.statusID == before.statusID, refreshed.transitions.contains(transition),
                          refreshed.permissions?.contains("TRANSITION_ISSUES") == true else { throw JiraFailure.changed }
                }
                var body: [String: JiraJSON] = ["transition": .object(["id": .string(transition.id)])]
                if !plan.transitionFields.isEmpty { body["fields"] = .object(plan.transitionFields) }
                _ = try await api.request(path + "/transitions", method: "POST", body: .object(body), write: true)
            } catch where !plan.fields.isEmpty {
                throw JiraFailure.partialWrite
            }
        }
        do {
            let actual = try await fresh(before.taskID)
            if let requested = plan.fields["duedate"] {
                let confirmed = actual.due.map { JiraJSON.string(TaskActivityRules.dueText($0)) } ?? .null
                guard requested == confirmed else { throw JiraFailure.unknownWrite }
            }
            let result = try await adopt(actual)
            if let transition = plan.transition, actual.statusID != transition.target { throw JiraFailure.unknownWrite }
            return result
        } catch { throw JiraFailure.unknownWrite }
    }

    func create(_ draft: TaskDraft) async throws -> TaskItem {
        try await create(draft, beforeWrite: {})
    }

    func create(_ draft: TaskDraft, beforeWrite: () throws -> Void) async throws -> TaskItem {
        try checkWritable()
        do {
            guard let project = catalog.projects.first(where: { $0.id == draft.containerID }),
                  let type = try await api.types(project: project.number).first(where: { $0.id == draft.issueTypeID }) else {
                throw JiraFailure.invalidInput
            }
            try await verifyEstimates(draft.boardEstimates)
            let fields = try await api.createFields(project: project.number, type: type.id)
            let values = try JiraWrite.create(draft, project: project, type: type, meta: fields,
                                              account: account, priorities: catalog.priorities,
                                              boardFields: catalog.estimateFields)
            let result = try await api.request("rest/api/3/issue", method: "POST",
                                               body: .object(["fields": .object(values)]), write: true) {
                try checkWritable()
                try beforeWrite()
            }
            guard let number = result["id"].numericID else { throw JiraFailure.unknownWrite }
            do {
                let id = TaskID(source: .jira, rawValue: "\(account.site.id):\(number)")
                return try await adopt(fresh(id))
            } catch { throw JiraFailure.created(result["key"].text ?? number) }
        } catch JiraFailure.created(let key) {
            // A confirmed POST is never a failed form validation. The sheet can close without sending it again.
            throw JiraFailure.created(key)
        } catch JiraFailure.unknownWrite {
            throw JiraFailure.unknownWrite
        } catch { throw JiraFailure.mapped(error) }
    }

    /// A generic delete has no safe Jira equivalent. Completion always goes through an explicit transition.
    func delete(_ id: TaskID, expectedVersion: String?) async throws {
        throw TaskWriteError.failed(String(localized: "Verwende den passenden Statusübergang in Jira."))
    }

    func addComment(_ body: String, to id: TaskID) async throws {
        _ = try await comment(to: id, body: body, expectedVersion: record(for: id)?.version)
    }

    func comment(to id: TaskID, body: String, expectedVersion: String?) async throws -> TaskItem? {
        try checkWritable()
        guard writes.insert(id.rawValue).inserted else { throw TaskWriteError.failed(JiraFailure.changed.message) }
        defer { writes.remove(id.rawValue) }
        do {
            let before = try await fresh(id, transitions: false, resolvingBlockers: false)
            guard before.permissions?.contains("ADD_COMMENTS") == true else { throw JiraFailure.access }
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw JiraFailure.invalidInput }
            _ = try await api.request("rest/api/3/issue/\(before.id)/comment", method: "POST",
                                      body: .object(["body": JiraDocument.make(body)]), write: true)
            // A successful POST is conclusive. A failed readback must never invite sending the same comment twice.
            guard let after = try? await fresh(id), let updated = try? await adopt(after) else { return nil }
            let unchanged = TaskEdit.diff(from: item(before), to: updated).isEmpty
            return before.version == expectedVersion && unchanged ? updated : nil
        } catch { throw JiraFailure.mapped(error) }
    }

    func searchOnline(_ input: String, excluding loaded: Set<TaskID>) async throws -> [TaskItem] {
        guard let condition = JiraAPI.searchCondition(input) else { return [] }
        let revision = accessRevision
        let page = try await api.search(scope: nil, condition: condition, limit: 100)
        return try page.issues.compactMap {
            let record = try JiraRecord($0, site: account.site)
            guard canUse(record.taskID, since: revision), !loaded.contains(record.taskID) else { return nil }
            return item(record)
        }
    }

    func closedIssueDates(in interval: DateInterval) async throws -> [Date] {
        // Jira evaluates JQL dates in the account's timezone. Expand both ends and apply the exact interval on device.
        let calendar = Calendar(identifier: .gregorian)
        let lower = TaskActivityRules.dayText(PlanDay(date: interval.start.addingTimeInterval(-172800), calendar: calendar))
        let upper = TaskActivityRules.dayText(PlanDay(date: interval.end.addingTimeInterval(172800), calendar: calendar))
        let condition = "assignee = currentUser() AND statusCategory = Done AND resolved >= \"\(lower)\" AND resolved < \"\(upper)\""
        var dates: [String: Date] = [:]
        for scope in try scopes(in: catalog) {
            let page = try await api.search(scope: scope, condition: condition, expand: false, requestedFields: ["resolutiondate"])
            for raw in page.issues {
                if let id = raw["id"].numericID, let date = JiraRecord.instant(raw["fields"]["resolutiondate"].text),
                   date >= interval.start, date < interval.end { dates[id] = date }
            }
        }
        return dates.values.sorted()
    }
}
