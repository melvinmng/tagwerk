import Foundation
import TagwerkCore

enum JiraDocument {
    /// Plain paragraphs and hard breaks round-trip. Rich documents remain readable without losing unknown nodes on save.
    static func canEdit(_ value: JiraJSON) -> Bool {
        guard value != .null, value.text == nil else { return true }
        guard value["type"].text == "doc", let paragraphs = value["content"].values else { return false }
        return paragraphs.allSatisfy { paragraph in
            paragraph["type"].text == "paragraph" && paragraph["attrs"] == .null &&
                (paragraph["content"].values ?? []).allSatisfy { node in
                    (node["type"].text == "text" || node["type"].text == "hardBreak") &&
                        node["marks"] == .null && node["attrs"] == .null
                }
        }
    }

    static func plainText(_ value: JiraJSON) -> String? {
        if let text = value.text ?? value["text"].text { return text }
        switch value["type"].text {
        case "hardBreak": return "\n"
        case "mention", "emoji": return value["attrs"]["text"].text ?? value["attrs"]["shortName"].text
        case "inlineCard", "blockCard": return value["attrs"]["url"].text
        default:
            guard let children = value["content"].values else { return nil }
            let inline = ["paragraph", "heading", "codeBlock"].contains(value["type"].text ?? "")
            return children.compactMap(plainText).joined(separator: inline ? "" : "\n")
        }
    }

    static func make(_ text: String?) -> JiraJSON {
        guard let text, !text.isEmpty else { return .null }
        let paragraphs = text.components(separatedBy: .newlines).map { line -> JiraJSON in
            let content: [JiraJSON] = line.isEmpty ? [] : [.object(["type": .string("text"), "text": .string(line)])]
            return .object(["type": .string("paragraph"), "content": .array(content)])
        }
        return .object(["type": .string("doc"), "version": .integer(1), "content": .array(paragraphs)])
    }
}

struct JiraFields: Codable, Equatable, Sendable {
    var writable = Set<String>()
    var required: [String: String] = [:]
    var priorities: [JiraChoice] = []
    var explicitPriorities = false
    var requiredWithoutDefault = Set<String>()
    var numberFields = Set<String>()
    var additional: [JiraRequiredField] = []

    init(_ values: [String: JiraJSON]) {
        for (key, meta) in values {
            if meta["operations"].values?.contains(.string("set")) == true { writable.insert(key) }
            if meta["schema"]["type"].text == "number", JiraBoard.isEstimateID(key) { numberFields.insert(key) }
            if meta["required"].flag == true {
                required[key] = meta["name"].text ?? key
                if meta["hasDefaultValue"].flag != true { requiredWithoutDefault.insert(key) }
            }
        }
        additional = values.compactMap { JiraRequiredField(id: $0.key, field: $0.value) }.sorted { $0.id < $1.id }
        if let choices = values["priority"]?["allowedValues"].values {
            explicitPriorities = true
            priorities = choices.compactMap(JiraAPI.choice)
        }
    }

    func choices(defaults: [JiraChoice]) -> [JiraChoice] { explicitPriorities ? priorities : defaults }
    func permits(_ key: String) -> Bool { writable.contains(key) }

    var unsupported: [String] {
        let supported: Set<String> = ["summary", "description", "duedate", "priority", "labels", "timetracking",
                                      "assignee", "project", "issuetype", "parent"]
        return requiredWithoutDefault.subtracting(supported).subtracting(additional.map(\.id)).compactMap { required[$0] }.sorted()
    }

    func validate(_ changes: [String: JiraJSON], creating: Bool) throws {
        for (key, value) in changes {
            if creating && ["project", "issuetype"].contains(key) { continue }
            guard permits(key) else { throw JiraFailure.readOnly }
            if let name = required[key], value == .null || value == .array([]) { throw JiraFailure.required([name]) }
        }
        if creating {
            let missing = requiredWithoutDefault.subtracting(changes.keys).compactMap { required[$0] }.sorted()
            guard missing.isEmpty else { throw JiraFailure.required(missing) }
        }
    }
}

struct JiraTransition: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let target: String
    let status: String
    let done: Bool
    let needsForm: Bool
    let controls: [JiraRequiredField]
    let supportsEditor: Bool
    var label: String

    static func available(_ rows: [JiraJSON], expanded: Bool) -> [Self] {
        var seen = Set<String>()
        var results = rows.compactMap { row -> Self? in
            let destination = row["to"]
            guard row["isAvailable"].flag != false, let id = row["id"].numericID, seen.insert(id).inserted,
                  let target = destination["id"].numericID, let status = destination["name"].text,
                  let category = destination["statusCategory"]["key"].text else { return nil }
            let fields = row["fields"].fields
            let needsForm = (row["hasScreen"].flag == true && (!expanded || fields == nil)) ||
                (fields?.values.contains { $0["required"].flag == true && $0["hasDefaultValue"].flag != true } == true)
            let meta = JiraFields(fields ?? [:])
            let supported = !needsForm || (expanded && fields != nil && !meta.additional.isEmpty &&
                Set(meta.additional.map(\.id)) == meta.requiredWithoutDefault)
            let name = row["name"].text ?? status
            return JiraTransition(id: id, name: name, target: target, status: status, done: category == "done",
                                  needsForm: needsForm, controls: meta.additional, supportsEditor: supported, label: status)
        }
        // Different actions can have the same target. Never pick an arbitrary resolution or workflow branch.
        let counts = Dictionary(grouping: results, by: \.status)
        for index in results.indices where (counts[results[index].status]?.count ?? 0) > 1 {
            let item = results[index]
            results[index].label = "\(item.status) · \(item.name) (\(item.id))"
        }
        return results
    }

    static func unique(_ matches: [Self], usingEditor: Bool = false) throws -> Self {
        guard !matches.isEmpty else { throw JiraFailure.noTransition }
        guard matches.count == 1, let transition = matches.first else { throw JiraFailure.multipleTransitions }
        guard !transition.needsForm || (usingEditor && transition.supportsEditor) else { throw JiraFailure.transitionForm }
        return transition
    }
}

struct JiraRecord: Codable, Sendable {
    let id: String
    let key: String
    let project: JiraScope
    let title: String
    let notes: String?
    let richText: Bool
    let updated: String
    let created: Date?
    let closed: Date?
    let statusID: String
    let status: String
    let done: Bool
    let labels: [String]
    let due: DueDate?
    let estimate: Int?
    let priority: JiraChoice?
    var assignee: JiraChoice?
    let type: String?
    let isEpic: Bool
    var parent: EpicInfo?
    let parentKey: String?
    let blockers: [String]
    var blockerNames: [String]
    var blockerContactKeys: [String?]?
    let blocking: Int
    let children: ProjectSubIssueProgress?
    let milestone: String?
    var fields: JiraFields
    var transitions: [JiraTransition]
    var permissions: Set<String>?
    var memberships: [JiraScope] = []
    var boardEstimates: [BoardEstimate] = []

    var taskID: TaskID { TaskID(source: .jira, rawValue: "\(project.cloud):\(id)") }
    var version: String { "\(updated)|\(statusID)" }

    static func validKey(_ key: String) -> Bool {
        key.range(of: #"^[A-Za-z][A-Za-z0-9_]*-[0-9]+$"#, options: .regularExpression) != nil
    }

    static func blockingLinks(in issue: JiraJSON) -> [JiraJSON] {
        (issue["fields"]["issuelinks"].values ?? []).filter { $0["type"]["name"].text?.lowercased() == "blocks" }
    }

    init(_ issue: JiraJSON, site: JiraSite, boardFields: [JiraChoice] = [], blockerDetails: [String: JiraJSON] = [:]) throws {
        let data = issue["fields"]
        guard let id = issue["id"].numericID, let key = issue["key"].text,
              Self.validKey(key),
              let projectID = data["project"]["id"].numericID, let projectName = data["project"]["name"].text,
              let summary = data["summary"].text, let updated = data["updated"].text, !updated.isEmpty,
              let status = data["status"]["name"].text, let statusID = data["status"]["id"].numericID,
              let category = data["status"]["statusCategory"]["key"].text else { throw JiraFailure.invalidResponse }
        self.id = id
        self.key = key
        self.project = JiraScope(cloud: site.id, kind: .project, number: projectID, name: projectName, key: data["project"]["key"].text)
        self.title = summary
        self.updated = updated
        self.status = status
        self.statusID = statusID
        self.done = category == "done"
        notes = JiraDocument.plainText(data["description"])
        richText = !JiraDocument.canEdit(data["description"])
        created = Self.instant(data["created"].text)
        closed = Self.instant(data["resolutiondate"].text)
        labels = data["labels"].values?.compactMap(\.text) ?? []
        due = Self.day(data["duedate"].text)
        let seconds = data["timetracking"]["originalEstimateSeconds"].number ?? data["timeoriginalestimate"].number
        estimate = seconds.flatMap { $0 > 0 ? max(1, $0 / 60) : nil }
        priority = JiraAPI.choice(data["priority"])
        if let accountID = data["assignee"]["accountId"].text {
            assignee = JiraChoice(id: accountID, name: data["assignee"]["displayName"].text ?? String(localized: "Jira-Konto"))
        } else { assignee = nil }
        type = data["issuetype"]["name"].text
        isEpic = Self.epicType(data["issuetype"])
        let parentData = data["parent"]
        parentKey = parentData["key"].text
        if let parentID = parentData["id"].numericID, let parentKey {
            parent = EpicInfo(id: "\(site.id):\(parentID)", number: Int(parentKey.split(separator: "-").last ?? "") ?? 0,
                              title: parentData["fields"]["summary"].text ?? parentKey,
                              due: Self.day(parentData["fields"]["duedate"].text),
                              isEpic: Self.epicType(parentData["fields"]["issuetype"]))
        }
        let links = Self.blockingLinks(in: issue)
        var seen = Set<String>()
        var keys: [String] = []
        var people: [String] = []
        var contactKeys: [String?] = []
        for link in links {
            let stub = link["inwardIssue"]
            let detail = stub["id"].numericID.flatMap { blockerDetails[$0] }
            let blocker = detail.flatMap { $0["fields"]["status"]["statusCategory"]["key"].text == nil ? nil : $0 } ?? stub
            guard Self.isOpen(blocker), let key = blocker["key"].text ?? stub["key"].text,
                  Self.validKey(key), seen.insert(key).inserted else { continue }
            keys.append(key)
            let name = blocker["fields"]["assignee"]["displayName"].text?.trimmingCharacters(in: .whitespacesAndNewlines)
            people.append(name.flatMap { $0.isEmpty ? nil : $0 } ?? key)
            let account = blocker["fields"]["assignee"]["accountId"].text
            contactKeys.append(account.flatMap { RemoteContactAccount.jiraKey(cloud: site.id, accountID: $0) })
        }
        blockers = keys
        blockerNames = people
        blockerContactKeys = contactKeys
        blocking = links.map { $0["outwardIssue"] }.filter(Self.isOpen).count
        let subtasks = data["subtasks"].values ?? []
        children = subtasks.isEmpty ? nil : ProjectSubIssueProgress(total: subtasks.count, completed: subtasks.filter {
            $0["fields"]["status"]["statusCategory"]["key"].text == "done"
        }.count)
        milestone = data["fixVersions"].values?.compactMap { $0["name"].text }.first
        let metadata = JiraFields(issue["editmeta"]["fields"].fields ?? [:])
        fields = metadata
        boardEstimates = boardFields.compactMap { field in
            guard JiraBoard.isEstimateID(field.id), let raw = data.fields?[field.id] else { return nil }
            let value: Double?
            switch raw {
            case .integer(let number): value = Double(number)
            case .decimal(let number): value = number
            case .null: value = nil
            default: return nil
            }
            let editable = metadata.numberFields.contains(field.id) && metadata.permits(field.id)
            guard value != nil || editable else { return nil }
            return BoardEstimate(id: field.id, name: field.name, value: value, isWritable: editable)
        }
        transitions = site.canWrite ? JiraTransition.available(issue["transitions"].values ?? [], expanded: false) : []
        if !site.canWrite { permissions = [] }
    }

    private static func isOpen(_ issue: JiraJSON) -> Bool {
        guard let category = issue["fields"]["status"]["statusCategory"]["key"].text else { return false }
        return category != "done"
    }

    private static func epicType(_ type: JiraJSON) -> Bool {
        if let level = type["hierarchyLevel"].number { return level == 1 }
        return type["name"].text?.lowercased() == "epic"
    }

    static func day(_ text: String?) -> DueDate? {
        guard let text, text.count == 10 else { return nil }
        let fields = text.split(separator: "-").compactMap { Int($0) }
        guard fields.count == 3 else { return nil }
        let value = DueDate(year: fields[0], month: fields[1], day: fields[2])
        guard value.dayComponents().isValidDate(in: Calendar(identifier: .gregorian)) else { return nil }
        return value
    }

    static func instant(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    /// Keep the native ID for writes. Ranking a longer or shorter scale must never rewrite the stored priority.
    static func rank(_ id: String?, in choices: [JiraChoice]) -> Priority? {
        guard let id, let index = choices.firstIndex(where: { $0.id == id }) else { return nil }
        guard choices.count > 1 else { return .p3 }
        return Priority(rawValue: 1 + Int((4 * Double(index) / Double(choices.count - 1)).rounded()))
    }

    func item(site: JiraSite, priorities: [JiraChoice]) -> TaskItem {
        let mapping: [String: TaskField] = ["summary": .title, "description": .notes, "duedate": .due, "priority": .priority,
                                            "assignee": .assignees, "labels": .labels, "timetracking": .estimate, "parent": .parent]
        var editable: Set<TaskField> = site.canWrite ? Set(fields.writable.compactMap { mapping[$0] }) : []
        if let permissions {
            if !permissions.contains("EDIT_ISSUES") { editable.removeAll() }
            if !permissions.contains("SCHEDULE_ISSUES") { editable.remove(.due) }
            if !permissions.contains("ASSIGN_ISSUES") { editable.remove(.assignees) }
        }
        if richText { editable.remove(.notes) }
        let options = site.canWrite ? transitions.filter { !$0.needsForm }.map(\.label) : []
        if !options.isEmpty, permissions?.contains("TRANSITION_ISSUES") != false { editable.insert(.status) }
        let statusRow = SubContainerStatus(subContainerID: project.id, subContainerName: project.title, current: status,
                                           options: options, isWritable: editable.contains(.status))
        let targets = memberships.filter { $0.kind != .project }.map { TaskContainer(id: $0.id, name: $0.name, colorHex: nil) }
        var task = TaskItem(
            id: taskID, title: title, notes: notes, due: due,
            priority: Self.rank(priority?.id, in: priorities.isEmpty ? fields.priorities : priorities),
            estimateMinutes: estimate, isCompleted: done,
            container: TaskContainer(id: project.id, name: "Jira · \(project.name)", colorHex: nil),
            url: site.url.appending(path: "browse/\(key)"), version: version, editableFields: editable,
            subContainers: targets, labels: labels, epic: parent, isEpic: isEpic, assignees: assignee.map { [$0.id] } ?? [],
            statuses: [statusRow], blockerLogins: blockers.isEmpty ? nil : blockerNames,
            openBlockerReferences: blockers.isEmpty ? nil : blockers)
        task.blockerContactKeys = blockerContactKeys ?? []
        task.boardEstimates = boardEstimates.map { estimate in
            var value = estimate
            value.isWritable = site.canWrite && estimate.isWritable && permissions?.contains("EDIT_ISSUES") != false
            return value
        }
        task.priorityID = priority?.id
        task.priorityName = priority?.name
        task.parentKey = parentKey
        if let assignee { task.assigneeNames[assignee.id] = assignee.name }
        task.canToggleCompletion = editable.contains(.status) && (try? JiraTransition.unique(transitions.filter { $0.done != done })) != nil
        return task
    }
}
