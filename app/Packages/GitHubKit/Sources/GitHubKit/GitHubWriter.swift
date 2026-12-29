import Foundation
import TagwerkCore

/// Closing or reopening an issue.
public enum IssueStateChange: Sendable, Equatable {
    case close, reopen
    /// Closed as "not planned" – Tagwerk's "delete" for issues, which are never deleted on GitHub.
    case closeNotPlanned
}

/// Value of a project field. Single-select values are given by option name.
public enum ProjectFieldValue: Sendable, Equatable {
    case date(DueDate)
    case singleSelect(String)
    case number(Double)
}

/// Writes issue fields (REST) and project fields (GraphQL).
struct GitHubWriter: Sendable {
    let api: GitHubAPI

    /// One PATCH with only the given fields. `body: .some(nil)` clears the description.
    func updateIssue(_ record: GitHubIssueRecord, title: String?, body: String??, labels: [String]?,
                     state: IssueStateChange?) async throws {
        let patch = IssuePatch(title: title, body: body, labels: labels, state: state)
        guard !patch.isEmpty else { return }
        let repository = try GitHubAPI.checked(record.repository)
        try await api.rest("PATCH", "repos/\(repository)/issues/\(record.number)", body: patch)
    }

    /// Sets or clears (`nil`) a field of one project item. Projects without the field are skipped,
    /// as are single-select values without a matching option.
    func setField(_ placement: ProjectPlacement, fieldName: String, value: ProjectFieldValue?) async throws {
        guard let field = placement.project.field(named: fieldName) else { return }
        guard let value else {
            let _: Ignored = try await api.query(Self.clearMutation, variables: FieldTarget(
                project: placement.project.id, item: placement.itemID, field: field.id))
            return
        }
        let encoded: FieldValue
        switch value {
        case .date(let due):
            encoded = .date(String(format: "%04d-%02d-%02d", due.year, due.month, due.day))
        case .number(let number):
            encoded = .number(number)
        case .singleSelect(let optionName):
            guard let optionID = field.options[optionName] else { return }
            encoded = .option(optionID)
        }
        let _: Ignored = try await api.query(Self.updateMutation, variables: FieldUpdate(
            project: placement.project.id, item: placement.itemID, field: field.id, value: encoded))
    }

    /// Creates an issue assigned to `assignees` (may be empty) and returns its node ID.
    func createIssue(repository: String, title: String, body: String?, assignees: [String], labels: [String] = []) async throws -> String {
        struct NewIssue: Encodable, Sendable {
            let title: String
            let body: String?
            let assignees: [String]
            let labels: [String]?
        }
        struct Created: Decodable { let node_id: String }
        let checkedRepository = try GitHubAPI.checked(repository)
        let data = try await api.rest("POST", "repos/\(checkedRepository)/issues",
                                      body: NewIssue(title: title, body: body, assignees: assignees, labels: labels.isEmpty ? nil : labels))
        do {
            return try JSONDecoder().decode(Created.self, from: data).node_id
        } catch {
            throw GitHubAPIError.decoding(String(describing: error))
        }
    }

    /// Adds people to the assignees of an issue; the existing assignees stay.
    func addAssignees(_ record: GitHubIssueRecord, logins: [String]) async throws {
        let repository = try GitHubAPI.checked(record.repository)
        try await api.rest("POST", "repos/\(repository)/issues/\(record.number)/assignees", body: AssigneeList(assignees: logins))
    }

    /// Removes people from the assignees of an issue; everyone else stays.
    func removeAssignees(_ record: GitHubIssueRecord, logins: [String]) async throws {
        let repository = try GitHubAPI.checked(record.repository)
        try await api.rest("DELETE", "repos/\(repository)/issues/\(record.number)/assignees", body: AssigneeList(assignees: logins))
    }

    private struct AssigneeList: Encodable, Sendable { let assignees: [String] }

    /// Adds an issue to a project and returns the new item ID.
    func addToProject(projectID: String, contentID: String) async throws -> String {
        struct Variables: Encodable, Sendable { let project: String; let content: String }
        struct Result: Decodable {
            struct Payload: Decodable { struct Item: Decodable { let id: String }; let item: Item }
            let addProjectV2ItemById: Payload
        }
        let result: Result = try await api.query(Self.addMutation, variables: Variables(project: projectID, content: contentID))
        return result.addProjectV2ItemById.item.id
    }

    func addComment(_ record: GitHubIssueRecord, body: String) async throws {
        let repository = try GitHubAPI.checked(record.repository)
        try await api.rest("POST", "repos/\(repository)/issues/\(record.number)/comments", body: ["body": body])
    }

    // MARK: Board moves (#355)

    /// Writes a field of a project item by IDs, without a `ProjectPlacement`.
    func setFieldValue(projectID: String, itemID: String, fieldID: String, value: ProjectItemMove.Value) async throws {
        let encoded: FieldValue
        switch value {
        case .singleSelectOption(let id): encoded = .option(id)
        case .iteration(let id): encoded = .iteration(id)
        }
        let _: Ignored = try await api.query(Self.updateMutation, variables: FieldUpdate(
            project: projectID, item: itemID, field: fieldID, value: encoded))
    }

    /// Clears a field of a project item by IDs.
    func clearFieldValue(projectID: String, itemID: String, fieldID: String) async throws {
        let _: Ignored = try await api.query(Self.clearMutation, variables: FieldTarget(project: projectID, item: itemID, field: fieldID))
    }

    /// Closes an issue (GraphQL, by node ID) as completed or as not planned.
    func closeIssue(id: String, notPlanned: Bool = false) async throws {
        let _: Ignored = try await api.query(notPlanned ? Self.closeNotPlannedMutation : Self.closeMutation, variables: ["id": id])
    }

    func reopenIssue(id: String) async throws {
        let _: Ignored = try await api.query(Self.reopenMutation, variables: ["id": id])
    }

    /// Whether the issue is open now; `nil` when GitHub does not report a state.
    func issueIsOpen(id: String) async throws -> Bool? {
        struct Data: Decodable {
            struct Node: Decodable { let state: String? }
            let node: Node?
        }
        let data: Data = try await api.query(Self.issueStateQuery, variables: ["id": id])
        return data.node?.state.map { $0 == "OPEN" }
    }

    /// The value one field of a project item holds now (an option or an iteration); `nil` when the field has no value or the item is gone.
    func fieldValue(itemID: String, fieldID: String) async throws -> ProjectItemMove.Value? {
        struct Data: Decodable {
            struct Item: Decodable { let fieldValues: ProjectsQuery.Nodes<ProjectsQuery.FieldValueNode> }
            let node: Item?
        }
        let data: Data = try await api.query(Self.itemFieldValuesQuery, variables: ["id": itemID])
        for node in data.node?.fieldValues.nodes ?? [] where node.field?.id == fieldID {
            if let optionID = node.optionId { return .singleSelectOption(optionID) }
            if let iterationID = node.iterationId { return .iteration(iterationID) }
        }
        return nil
    }

    static let closeMutation = """
    mutation($id: ID!) { closeIssue(input: {issueId: $id, stateReason: COMPLETED}) { issue { id } } }
    """

    static let closeNotPlannedMutation = """
    mutation($id: ID!) { closeIssue(input: {issueId: $id, stateReason: NOT_PLANNED}) { issue { id } } }
    """

    static let reopenMutation = """
    mutation($id: ID!) { reopenIssue(input: {issueId: $id}) { issue { id } } }
    """

    static let itemFieldValuesQuery = """
    query($id: ID!) { node(id: $id) { ... on ProjectV2Item { fieldValues(first: 50) { nodes {
      ... on ProjectV2ItemFieldSingleSelectValue { optionId field { ... on ProjectV2FieldCommon { id } } }
      ... on ProjectV2ItemFieldIterationValue { iterationId field { ... on ProjectV2FieldCommon { id } } }
    } } } } }
    """

    static let issueStateQuery = """
    query($id: ID!) { node(id: $id) { ... on Issue { state } } }
    """

    // MARK: GraphQL

    static let updateMutation = """
    mutation($project: ID!, $item: ID!, $field: ID!, $value: ProjectV2FieldValue!) {
      updateProjectV2ItemFieldValue(input: {projectId: $project, itemId: $item, fieldId: $field, value: $value}) {
        projectV2Item { id }
      }
    }
    """

    static let addMutation = """
    mutation($project: ID!, $content: ID!) {
      addProjectV2ItemById(input: {projectId: $project, contentId: $content}) { item { id } }
    }
    """

    static let clearMutation = """
    mutation($project: ID!, $item: ID!, $field: ID!) {
      clearProjectV2ItemFieldValue(input: {projectId: $project, itemId: $item, fieldId: $field}) {
        projectV2Item { id }
      }
    }
    """

    struct Ignored: Decodable {}

    struct FieldTarget: Encodable, Sendable {
        let project: String
        let item: String
        let field: String
    }

    struct FieldUpdate: Encodable, Sendable {
        let project: String
        let item: String
        let field: String
        let value: FieldValue
    }

    enum FieldValue: Encodable, Sendable {
        case date(String), option(String), number(Double), iteration(String)

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: Key.self)
            switch self {
            case .date(let text): try container.encode(text, forKey: .date)
            case .option(let id): try container.encode(id, forKey: .singleSelectOptionId)
            case .number(let number): try container.encode(number, forKey: .number)
            case .iteration(let id): try container.encode(id, forKey: .iterationId)
            }
        }

        enum Key: String, CodingKey { case date, singleSelectOptionId, number, iterationId }
    }

    /// PATCH body that contains only the fields being changed.
    struct IssuePatch: Encodable, Sendable {
        let title: String?
        let body: String??
        let labels: [String]?
        let state: IssueStateChange?

        var isEmpty: Bool { title == nil && body == nil && labels == nil && state == nil }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: Key.self)
            try container.encodeIfPresent(title, forKey: .title)
            if let body {
                if let text = body { try container.encode(text, forKey: .body) } else { try container.encodeNil(forKey: .body) }
            }
            try container.encodeIfPresent(labels, forKey: .labels)
            switch state {
            case .close?:
                try container.encode("closed", forKey: .state)
                try container.encode("completed", forKey: .stateReason)
            case .closeNotPlanned?:
                try container.encode("closed", forKey: .state)
                try container.encode("not_planned", forKey: .stateReason)
            case .reopen?:
                try container.encode("open", forKey: .state)
            case nil:
                break
            }
        }

        enum Key: String, CodingKey {
            case title, body, labels, state
            case stateReason = "state_reason"
        }
    }
}
