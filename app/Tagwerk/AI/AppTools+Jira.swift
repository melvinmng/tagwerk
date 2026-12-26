import AIKit
import Foundation
import TagwerkCore

extension AppTools {
    /// A short-lived handle keeps account IDs out of conversations. Names alone never identify a person.
    struct JiraCandidate {
        let account: String
        let issue: TaskID
        let version: String?
        let person: JiraChoice
    }

    var jira: JiraTaskProvider? { taskList.provider(for: .jira) as? JiraTaskProvider }

    static var jiraDefinitions: [ToolDefinition] {
        let projectID = string("Site-scoped project id returned by list_jira_targets")
        return [
            tool("list_jira_targets", "Lists Jira Cloud projects. Pass the selected project_id to list its issue types and both project_id and issue_type to check required fields and allowed priority names. Call before creating an issue.", [
                "query": string("Optional project name or key", nullable: true),
                "project_id": string(nullable: true), "issue_type": string(nullable: true)
            ]),
            tool("search_jira", "Searches Jira online by issue key or words only when the user requests it. Includes completed and unassigned issues. Only tasks in list_tasks can be edited.", [
                "query": string()
            ]),
            tool("read_jira_related", "Only on request, show visible children and siblings of this Jira issue. No changes or enrollment in the task list.", ["id": taskID]),
            tool("read_jira_comments", "Returns up to 15 recent comments for one listed Jira task when needed.", ["id": taskID]),
            tool("list_jira_assignees", "Only on a request to reassign a listed Jira issue, find assignable people by name. Ask when ambiguous. Never infer identity from a name.", [
                "id": taskID, "query": string()
            ]),
            tool("create_jira_issue", "Creates one Jira Cloud issue. Use the exact project, type and priority from list_jira_targets. Needs individual confirmation. A date cannot contain a time. Leave optional fields null unless requested.", [
                "project_id": projectID, "issue_type": string(), "title": string(), "notes": string(nullable: true),
                "due": string("YYYY-MM-DD", nullable: true), "priority": string(nullable: true),
                "minutes": integer(nullable: true), "parent": string("Issue key", nullable: true),
                "labels": strings(nullable: true)
            ]),
            tool("transition_jira_issue", "Use an exact workflow action listed by get_task. Needs confirmation. Do not guess workflow steps.", [
                "id": taskID, "transition": string()
            ]),
            tool("assign_jira_issue", "Replace the single assignee of a listed Jira task. Use both name and candidate from the last list_jira_assignees for this issue. Handing it over removes its future time blocks. Needs individual confirmation.", [
                "id": taskID, "candidate": string(), "name": string()
            ])
        ]
    }

    func runJira(_ name: String, _ args: Arguments) async throws -> String {
        guard let source = jira, source.api.session.active else { throw ToolError(JiraFailure.expired.message) }
        do {
            switch name {
            case "list_jira_targets": return try await jiraTargets(args, source: source)
            case "search_jira":
                let hits = try await source.searchOnline(args.require("query"), excluding: [])
                let items = hits.prefix(Self.maxSearchResults).map { task in
                    var item = Self.summary(task)
                    item["completed"] = task.isCompleted
                    item["url"] = task.url?.absoluteString
                    return item
                }
                return Self.json(["issues": items, "more": hits.count > items.count])
            case "create_jira_issue": return try await createJiraIssue(args, source: source)
            default: break
            }

            let item = try task(args.require("id"))
            guard item.id.source == .jira, let record = source.record(for: item.id) else { throw JiraFailure.invalidInput }
            switch name {
            case "read_jira_related":
                return try await jiraRelated(record, source: source)
            case "read_jira_comments":
                let result = try await source.api.request("rest/api/3/issue/\(record.id)/comment", query: [
                    .init(name: "orderBy", value: "-created"), .init(name: "maxResults", value: "15")
                ])
                guard let comments = result["comments"].values else { throw JiraFailure.invalidResponse }
                return Self.json(["comments": comments.prefix(15).reversed().map { row in
                    ["author": row["author"]["displayName"].text ?? "",
                     "body": String((JiraDocument.plainText(row["body"]) ?? "").prefix(800))]
                }])
            case "list_jira_assignees":
                jiraCandidates.removeAll()
                let choices = try await source.api.assignable(project: record.project.key ?? record.project.number,
                                                              issue: record.key, query: args.require("query"))
                guard jira === source else { throw JiraFailure.expired }
                let names = Dictionary(grouping: choices, by: { $0.name.lowercased() })
                let unique = choices.filter { names[$0.name.lowercased()]?.count == 1 }
                let results = unique.prefix(20).map { person in
                    let handle = UUID().uuidString
                    jiraCandidates[handle] = JiraCandidate(account: source.account.namespace, issue: item.id,
                                                           version: item.version, person: person)
                    return ["name": person.name, "candidate": handle]
                }
                return Self.json(["assignees": results, "ambiguous": unique.count != choices.count])
            case "assign_jira_issue":
                let handle = try args.require("candidate")
                let candidateName = try args.require("name")
                guard let candidate = jiraCandidates.removeValue(forKey: handle),
                      candidate.account == source.account.namespace, candidate.issue == item.id,
                      candidate.person.name == candidateName, candidate.version == item.version else { throw JiraFailure.changed }
                var edit = TaskEdit()
                edit.assignees = .set(AssigneeChange(add: [candidate.person.id], remove: item.assignees ?? []))
                return try await jiraResult(taskList.applyReturning(edit, to: item.id), source: source)
            case "transition_jira_issue":
                let action = try args.require("transition")
                guard item.statuses.contains(where: { $0.isWritable && $0.options.contains(action) }) else {
                    throw JiraFailure.noTransition
                }
                var edit = TaskEdit()
                edit.statusChanges[record.project.id] = action
                return try await jiraResult(taskList.applyReturning(edit, to: item.id), source: source)
            default: throw JiraFailure.invalidInput
            }
        } catch let failure as JiraFailure {
            throw ToolError(failure.message)
        }
    }

    /// Keep relationship reads scoped to an existing task. Only return the titles and status needed for context.
    private func jiraRelated(_ record: JiraRecord, source: JiraTaskProvider) async throws -> String {
        func related(to key: String) async throws -> [String: Any] {
            guard JiraRecord.validKey(key) else { throw JiraFailure.invalidInput }
            let page = try await source.api.search(scope: nil, condition: "parent = \(key)", limit: 21, expand: false)
            let others = page.issues.filter { $0["id"].numericID != record.id }
            let rows = try others.prefix(20).map { raw -> [String: Any] in
                let child = try JiraRecord(raw, site: source.account.site)
                return ["key": child.key, "title": child.title, "status": child.status, "completed": child.done]
            }
            return ["issues": rows, "more": page.truncated || others.count > 20]
        }
        var result: [String: Any] = ["children": try await related(to: record.key)]
        if let key = record.parentKey {
            result["parent"] = key
            result["siblings"] = try await related(to: key)
        }
        guard jira === source else { throw JiraFailure.expired }
        return Self.json(result)
    }

    private func jiraTargets(_ args: Arguments, source: JiraTaskProvider) async throws -> String {
        guard let id = args.string("project_id") else {
            let query = args.string("query")
            let projects = source.catalog.projects.filter { project in
                query.map { project.title.localizedStandardContains($0) } ?? true
            }
            return Self.json(["projects": projects.prefix(50).map { ["id": $0.id, "name": $0.title] },
                              "more": projects.count > 50])
        }
        guard let project = source.catalog.projects.first(where: { $0.id == id }) else { throw JiraFailure.missing }
        let types = try await source.api.types(project: project.number)
        guard let typeName = args.string("issue_type") else {
            return Self.json(["types": types.map(\.name)])
        }
        let type = try uniqueJiraChoice(typeName, in: types)
        let fields = try await source.api.createFields(project: project.number, type: type.id)
        let priorities = fields.permits("priority") ? fields.choices(defaults: source.catalog.priorities).map(\.name) : []
        return Self.json(["fields": fields.writable.sorted(), "priorities": priorities, "requires_parent": type.isSubtask,
                          "required": fields.requiredWithoutDefault.sorted(), "unsupported": fields.unsupported])
    }

    private func uniqueJiraChoice(_ name: String, in choices: [JiraChoice]) throws -> JiraChoice {
        let matches = choices.filter { $0.name == name }
        guard matches.count == 1, let match = matches.first else { throw JiraFailure.invalidInput }
        return match
    }

    private func createJiraIssue(_ args: Arguments, source: JiraTaskProvider) async throws -> String {
        let id = try args.require("project_id")
        guard let project = source.catalog.projects.first(where: { $0.id == id }) else { throw JiraFailure.missing }
        let types = try await source.api.types(project: project.number)
        let type = try uniqueJiraChoice(args.require("issue_type"), in: types)
        var draft = TaskDraft(title: try args.require("title"), notes: args.string("notes"), due: try args.due("due"), containerID: id)
        draft.issueTypeID = type.id
        draft.parentKey = args.string("parent")
        draft.estimateMinutes = args.int("minutes")
        draft.labels = args.strings("labels")
        if let name = args.string("priority") {
            let fields = try await source.api.createFields(project: project.number, type: type.id)
            draft.priorityID = try uniqueJiraChoice(name, in: fields.choices(defaults: source.catalog.priorities)).id
        }
        guard jira === source else { throw JiraFailure.expired }
        return try await jiraResult(taskList.createReturning(draft, in: .jira), source: source)
    }

    private func jiraResult(_ task: TaskItem, source: JiraTaskProvider) -> String {
        var result = Self.summary(task)
        result["completed"] = task.isCompleted
        result["url"] = task.url?.absoluteString
        return Self.json(["ok": true, "task": result, "listed": source.isListed(task)])
    }
}
