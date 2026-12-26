import Foundation
import TagwerkCore

enum JiraBoard {
    struct Column: Equatable {
        let name: String
        let statuses: [String]
        var id: String { statuses.sorted().joined(separator: ",") }
    }

    static func isEstimateID(_ key: String) -> Bool {
        key.range(of: #"^customfield_[0-9]+$"#, options: .regularExpression) != nil
    }

    static func estimateField(_ config: JiraJSON) -> JiraChoice? {
        let estimation = config["estimation"]
        guard estimation["type"].text == "field", let id = estimation["field"]["fieldId"].text, isEstimateID(id),
              let name = estimation["field"]["displayName"].text, !name.isEmpty else { return nil }
        return JiraChoice(id: id, name: name)
    }

    static func columns(_ config: JiraJSON) -> [Column] {
        let values = config["columnConfig"]["columns"].values ?? []
        var used = Set<String>()
        return values.compactMap { row in
            guard let name = row["name"].text else { return nil }
            let ids = (row["statuses"].values ?? []).compactMap { $0["id"].numericID }.filter { used.insert($0).inserted }
            return ids.isEmpty ? nil : Column(name: name, statuses: ids)
        }
    }

    static func statusColumns(projectStatuses: JiraJSON, records: [JiraRecord]) -> [Column] {
        var seen = Set<String>()
        var result: [Column] = []
        func add(_ id: String, _ name: String) {
            if seen.insert(id).inserted { result.append(Column(name: name, statuses: [id])) }
        }
        for type in projectStatuses.values ?? [] {
            for status in type["statuses"].values ?? [] {
                if let id = status["id"].numericID, let name = status["name"].text { add(id, name) }
            }
        }
        for record in records {
            add(record.statusID, record.status)
            for transition in record.transitions { add(transition.target, transition.status) }
        }
        return result
    }

    static func layout(columns: [Column], canMove: Bool, estimateField: JiraChoice? = nil) -> ProjectBoardLayout {
        // A Jira column can contain several statuses. Only the server's target category decides completion.
        let field = ProjectBoardColumnField(id: "jira.status", name: "Status", kind: .singleSelect, isStatus: false,
                                            options: columns.map { .init(id: $0.id, name: $0.name) })
        var cardFields: [ProjectBoardCardField] = [
            .init(kind: .repository, name: String(localized: "Projekt")),
            .init(kind: .assignees, name: String(localized: "Zuweisung")),
            .init(kind: .issueType, name: String(localized: "Typ")),
            .init(kind: .value, name: String(localized: "Priorität"), fieldID: "jira.priority"),
            .init(kind: .value, name: String(localized: "Übergeordnet"), fieldID: "jira.parent"),
            .init(kind: .subIssuesProgress, name: String(localized: "Unteraufgaben")),
            .init(kind: .milestone, name: String(localized: "Version")),
            .init(kind: .labels, name: "Labels"),
            .init(kind: .due, name: String(localized: "Fällig")),
            .init(kind: .estimate, name: String(localized: "Aufwand"))
        ]
        if let estimateField {
            cardFields.append(.init(kind: .value, name: estimateField.name, fieldID: estimateField.id))
        }
        return ProjectBoardLayout(kind: .field(field), canMove: canMove, cardFields: cardFields)
    }

    static func fact(_ record: JiraRecord, site: JiraSite, columns: [Column], priorities: [JiraChoice],
                     loaded: Set<TaskID>) -> ProjectItemFact {
        var values: [ProjectCardValue] = []
        if let column = columns.first(where: { $0.statuses.contains(record.statusID) }) {
            values.append(.init(fieldID: "jira.status", content: .option(id: column.id, name: column.name, color: nil)))
        }
        if let priority = record.priority { values.append(.init(fieldID: "jira.priority", content: .text(priority.name))) }
        if let key = record.parentKey { values.append(.init(fieldID: "jira.parent", content: .text(key))) }
        for estimate in record.boardEstimates {
            if let value = estimate.value { values.append(.init(fieldID: estimate.id, content: .number(value))) }
        }
        let task = record.item(site: site, priorities: priorities)
        var fact = ProjectItemFact(
            id: task.id.rawValue, title: "\(record.key) \(record.title)", createdAt: record.created,
            closedAt: record.done ? record.closed : nil, state: record.done ? .completed : .open,
            due: record.due, status: record.status, assignees: record.assignee.map { [$0.name] } ?? [],
            url: task.url, openBlockedByCount: record.blockers.count, openBlockingCount: record.blocking,
            taskKey: loaded.contains(task.id) ? task.id.key : nil, estimateMinutes: record.estimate, projectItemID: record.id,
            priorityRank: task.priority?.rawValue, values: values, repository: record.project.title,
            labels: record.labels, milestone: record.milestone, issueType: record.type, subIssues: record.children)
        fact.sourceVersion = record.version
        fact.allowedColumnIDs = Set(columns.compactMap { column in
            guard site.canWrite, record.permissions?.contains("TRANSITION_ISSUES") != false else { return nil }
            let matches = record.transitions.filter { column.statuses.contains($0.target) }
            return matches.count == 1 && matches.first?.needsForm == false ? column.id : nil
        })
        return fact
    }
}

extension JiraTaskProvider {
    var projectReferences: [ProjectProgressReference] {
        // With the default "assigned to me" selection, load progress for active projects only.
        // Search and creation still offer the full catalog, including projects with no assigned tasks.
        let active = Set(cachedTasks.map { $0.container.id })
        return catalog.scopes.filter { selection?.contains($0.id) ?? active.contains($0.id) }.map(\.reference)
    }

    func projectFacts(_ reference: ProjectProgressReference, loaded: Set<TaskID>, now: Date) async throws -> ProjectFactsLoad {
        guard let scope = catalog.scopes.first(where: { $0.id == reference.id }) else { throw JiraFailure.missing }
        let revision = accessRevision
        let configuration = scope.kind == .board ? try await api.configuration(for: scope) : JiraJSON.null
        let estimation = JiraBoard.estimateField(configuration)
        let boardFields = estimation.map { [$0] } ?? []
        let page = try await api.search(scope: scope, condition: "", limit: 1000, boardFields: boardFields)
        var rows: [String: JiraRecord] = [:]
        for issue in page.issues {
            let record = try JiraRecord(issue, site: account.site, boardFields: boardFields)
            rows[record.id] = record
        }
        var columns = JiraBoard.columns(configuration)
        var statuses = JiraJSON.null
        if scope.kind == .board {
            let ids = Array(rows.keys).sorted()
            for start in stride(from: 0, to: ids.count, by: 50) {
                let batch = ids[start..<min(start + 50, ids.count)]
                let data = try await api.search(scope: nil, condition: "id in (\(batch.joined(separator: ",")))",
                                                boardFields: boardFields)
                for raw in data.issues {
                    let record = try JiraRecord(raw, site: account.site, boardFields: boardFields)
                    if rows[record.id] != nil { rows[record.id] = record }
                }
            }
        } else if scope.kind == .project {
            do { statuses = try await api.request("rest/api/3/project/\(scope.number)/statuses") }
            catch JiraFailure.access { statuses = .null }
        }
        guard revision == accessRevision, api.session.active else { throw CancellationError() }
        let records = rows.values.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        let boardName = columns.isEmpty ? nil : scope.name
        if columns.isEmpty { columns = JiraBoard.statusColumns(projectStatuses: statuses, records: records) }
        let facts = records.map { JiraBoard.fact($0, site: account.site, columns: columns, priorities: catalog.priorities, loaded: loaded) }
        var layout = JiraBoard.layout(columns: columns, canMove: facts.contains { $0.allowedColumnIDs?.isEmpty == false },
                                     estimateField: estimation)
        layout.viewName = boardName
        return ProjectFactsLoad(facts: facts, isTruncated: page.truncated, fetchedAt: now, layout: layout)
    }

    func moveCard(_ move: ProjectBoardMove, in reference: ProjectProgressReference,
                  tasks: TaskListModel, now: Date) async throws {
        guard case .option(let option) = move.to, move.fact.allowedColumnIDs?.contains(option) == true else {
            throw JiraFailure.noTransition
        }
        let id = TaskID(source: .jira, rawValue: move.fact.id)
        let current = try await fresh(id, resolvingBlockers: false)
        guard current.version == move.fact.sourceVersion else { throw JiraFailure.changed }
        let statuses = Set(option.split(separator: ",").map(String.init))
        let step = try JiraTransition.unique(current.transitions.filter { statuses.contains($0.target) })
        var edit = TaskEdit()
        edit.transitionID = step.id
        edit.statusChanges[current.project.id] = step.label
        let updated = try await apply(edit, to: id, expectedVersion: current.version)
        if tasks.items.contains(where: { $0.id == id }) {
            tasks.didSave(updated, wasCompleted: current.done)
        } else {
            let changes = TaskActivityRules.entries(before: item(current), after: updated, at: now)
            tasks.onActivity?(changes.map { entry in
                var copy = entry
                if !copy.projectKeys.contains(reference.key) { copy.projectKeys.append(reference.key) }
                return copy
            })
            if isListed(updated) { await tasks.reload(only: [.jira]) }
        }
    }
}

extension ProjectProgressSources {
    /// Keep the native source closures intact, including their provider-specific operations and the simulator demo.
    @MainActor
    func includingJira(taskList: TaskListModel) -> ProjectProgressSources {
        var combined = self
        let connected: @MainActor () -> JiraTaskProvider? = { [weak taskList] in taskList?.provider(for: .jira) as? JiraTaskProvider }
        combined.jiraCache = { connected()?.cache }
        combined.catalog = {
            var result = await catalog()
            if let source = connected() {
                result.jiraConnected = true
                result.references += source.projectReferences
            }
            return result
        }
        combined.facts = { reference in
            guard reference.kind == .jira else { return try await facts(reference) }
            guard let source = connected() else { throw ProjectLoadFailure.jira(.expired) }
            guard source.offlineSince == nil else { throw ProjectLoadFailure.jira(.network) }
            do {
                return try await source.projectFacts(reference, loaded: Set(taskList.items.map(\.id)), now: taskList.now())
            } catch let failure as JiraFailure {
                throw ProjectLoadFailure.jira(failure)
            }
        }
        combined.move = { reference, movement, layout in
            guard reference.kind == .jira else { return try await move(reference, movement, layout) }
            guard let source = connected() else { throw ProjectMoveFailure.notAllowed }
            do {
                try await source.moveCard(movement, in: reference, tasks: taskList, now: taskList.now())
            } catch let failure as JiraFailure {
                throw ProjectMoveFailure.jira(failure.message)
            } catch TaskWriteError.failed(let message) {
                throw ProjectMoveFailure.jira(message)
            } catch TaskWriteError.conflict {
                throw ProjectMoveFailure.jira(JiraFailure.changed.message)
            }
        }
        return combined
    }
}
