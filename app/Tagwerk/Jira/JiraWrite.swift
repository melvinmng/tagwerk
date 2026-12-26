import Foundation
import TagwerkCore

/// Preflight every part before the first side effect. Jira treats an edit and a workflow action as distinct writes.
struct JiraWrite {
    var fields: [String: JiraJSON] = [:]
    var transition: JiraTransition?
    var transitionFields: [String: JiraJSON] = [:]

    static func edit(_ edit: TaskEdit, current: JiraRecord, site: JiraSite, priorities: [JiraChoice]) throws -> Self {
        var result = Self()
        guard edit.containerID.isUnchanged, edit.recurrence.isUnchanged, edit.targetSubContainerIDs == nil else {
            throw JiraFailure.readOnly
        }
        let task = current.item(site: site, priorities: priorities)
        func requireField(_ field: TaskField) throws {
            guard task.editableFields.contains(field) else { throw JiraFailure.readOnly }
        }
        if case .set(let title) = edit.title {
            try requireField(.title)
            result.fields["summary"] = try summary(title)
        }
        if case .set(let notes) = edit.notes {
            try requireField(.notes)
            result.fields["description"] = JiraDocument.make(notes)
        }
        if case .set(let due) = edit.due {
            try requireField(.due)
            result.fields["duedate"] = try date(due)
        }
        if !edit.priorityID.isUnchanged || !edit.priority.isUnchanged {
            try requireField(.priority)
            let choices = current.fields.choices(defaults: priorities)
            if case .set(let id) = edit.priorityID {
                result.fields["priority"] = try priority(id: id, choices: choices)
            } else if case .set(let rank) = edit.priority {
                result.fields["priority"] = try priority(rank: rank, choices: choices, scale: priorities)
            }
        }
        if case .set(let minutes) = edit.estimateMinutes {
            try requireField(.estimate)
            result.fields["timetracking"] = try estimate(minutes)
        }
        for change in edit.boardEstimates {
            guard task.boardEstimates.contains(where: { $0.id == change.id && $0.isWritable }),
                  result.fields[change.id] == nil else { throw JiraFailure.readOnly }
            result.fields[change.id] = try boardValue(change, fields: current.fields)
        }
        if case .set(let labels) = edit.labels {
            try requireField(.labels)
            result.fields["labels"] = try labelList(labels)
        }
        if case .set(let parent) = edit.parentKey {
            try requireField(.parent)
            result.fields["parent"] = try parentValue(parent, ownKey: current.key)
        }
        if case .set(let change) = edit.assignees {
            try requireField(.assignees)
            var assignees = task.assignees?.filter { !change.remove.contains($0) } ?? []
            assignees.append(contentsOf: change.add.filter { !assignees.contains($0) })
            result.fields["assignee"] = try assignee(assignees)
        }
        try current.fields.validate(result.fields, creating: false)
        if edit.transitionID == nil && !edit.transitionFields.isEmpty { throw JiraFailure.invalidInput }
        if let transitionID = edit.transitionID {
            guard !edit.statusChanges.isEmpty, current.transitions.contains(where: { $0.id == transitionID }) else {
                throw JiraFailure.changed
            }
        }
        if !edit.statusChanges.isEmpty || !edit.isCompleted.isUnchanged {
            guard current.permissions?.contains("TRANSITION_ISSUES") != false else { throw JiraFailure.access }
            var matches = current.transitions
            if !edit.statusChanges.isEmpty {
                guard edit.statusChanges.count == 1, let label = edit.statusChanges[current.project.id] else {
                    throw JiraFailure.noTransition
                }
                matches = matches.filter { $0.label == label }
            }
            if let transitionID = edit.transitionID {
                matches = matches.filter { $0.id == transitionID }
                guard !matches.isEmpty else { throw JiraFailure.changed }
            }
            if case .set(let done) = edit.isCompleted {
                if done == current.done && edit.statusChanges.isEmpty { return result }
                matches = matches.filter { $0.done == done }
            }
            let action = try JiraTransition.unique(matches, usingEditor: edit.transitionID != nil)
            result.transitionFields = try JiraRequiredField.encode(edit.transitionFields, for: action.controls)
            result.transition = action
        }
        return result
    }

    static func create(_ draft: TaskDraft, project: JiraScope, type: JiraChoice, meta: JiraFields,
                       account: JiraAccount, priorities: [JiraChoice], boardFields: [JiraChoice] = []) throws -> [String: JiraJSON] {
        guard project.cloud == account.site.id, project.kind == .project, project.id == draft.containerID,
              draft.recurrence == nil, draft.startStatus == nil, draft.subContainerIDs.isEmpty else { throw JiraFailure.invalidInput }
        var values: [String: JiraJSON] = [
            "project": .object(["id": .string(project.number)]),
            "issuetype": .object(["id": .string(type.id)]), "summary": try summary(draft.title)
        ]
        if let text = draft.notes, !text.isEmpty { values["description"] = JiraDocument.make(text) }
        if let due = draft.due { values["duedate"] = try date(due) }
        if let minutes = draft.estimateMinutes { values["timetracking"] = try estimate(minutes) }
        for estimate in draft.boardEstimates where estimate.value != nil {
            guard boardFields.contains(where: { $0.id == estimate.id }), values[estimate.id] == nil else {
                throw JiraFailure.readOnly
            }
            values[estimate.id] = try boardValue(estimate, fields: meta)
        }
        if !draft.labels.isEmpty { values["labels"] = try labelList(draft.labels) }
        if let parent = draft.parentKey { values["parent"] = try parentValue(parent) }
        else if type.isSubtask { throw JiraFailure.required([String(localized: "Übergeordneter Vorgang")]) }
        if let id = draft.priorityID {
            values["priority"] = try priority(id: id, choices: meta.choices(defaults: priorities))
        } else if let rank = draft.priority {
            values["priority"] = try priority(rank: rank, choices: meta.choices(defaults: priorities), scale: priorities)
        }
        if let people = draft.assignees { values["assignee"] = try assignee(people) }
        else if meta.permits("assignee") { values["assignee"] = try assignee([account.accountID]) }
        let extra = try JiraRequiredField.encode(draft.creationFields, for: meta.additional)
        guard Set(extra.keys).isDisjoint(with: values.keys) else { throw JiraFailure.invalidInput }
        values.merge(extra) { existing, _ in existing }
        try meta.validate(values, creating: true)
        return values
    }

    private static func boardValue(_ estimate: BoardEstimate, fields: JiraFields) throws -> JiraJSON {
        guard JiraBoard.isEstimateID(estimate.id), fields.numberFields.contains(estimate.id),
              fields.permits(estimate.id) else { throw JiraFailure.readOnly }
        guard let value = estimate.value else { return .null }
        guard value.isFinite && value >= 0 else { throw JiraFailure.invalidInput }
        return .decimal(value)
    }

    private static func summary(_ text: String) throws -> JiraJSON {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 255, !value.contains(where: \.isNewline) else { throw JiraFailure.invalidInput }
        return .string(value)
    }

    private static func date(_ date: DueDate?) throws -> JiraJSON {
        guard let date else { return .null }
        guard !date.hasTime, date.dayComponents().isValidDate(in: Calendar(identifier: .gregorian)) else {
            throw JiraFailure.invalidInput
        }
        return .string(TaskActivityRules.dueText(date))
    }

    private static func priority(id: String?, choices: [JiraChoice]) throws -> JiraJSON {
        guard let id else { return .null }
        guard choices.contains(where: { $0.id == id }) else { throw JiraFailure.invalidInput }
        return .object(["id": .string(id)])
    }

    private static func priority(rank: Priority?, choices: [JiraChoice], scale: [JiraChoice]) throws -> JiraJSON {
        guard let rank else { return .null }
        let matches = choices.filter { JiraRecord.rank($0.id, in: scale.isEmpty ? choices : scale) == rank }
        guard matches.count == 1, let match = matches.first else { throw JiraFailure.invalidInput }
        return try priority(id: match.id, choices: choices)
    }

    private static func labelList(_ labels: [String]) throws -> JiraJSON {
        guard labels.allSatisfy({ !$0.isEmpty && !$0.contains(where: \.isWhitespace) }) else { throw JiraFailure.invalidInput }
        return .array(labels.map(JiraJSON.string))
    }

    private static func parentValue(_ key: String?, ownKey: String? = nil) throws -> JiraJSON {
        guard let key, !key.isEmpty else { return .null }
        let value = key.uppercased()
        guard value != ownKey, value.range(of: #"^[A-Z][A-Z0-9_]*-[0-9]+$"#, options: .regularExpression) != nil else {
            throw JiraFailure.invalidInput
        }
        return .object(["key": .string(value)])
    }

    private static func estimate(_ minutes: Int?) throws -> JiraJSON {
        if let minutes, minutes < 1 { throw JiraFailure.invalidInput }
        return .object(["originalEstimate": minutes.map { .string("\($0)m") } ?? .null])
    }

    private static func assignee(_ ids: [String]) throws -> JiraJSON {
        guard ids.count <= 1, ids.first?.isEmpty != true else { throw JiraFailure.invalidInput }
        return ids.first.map { .object(["accountId": .string($0)]) } ?? .null
    }
}
