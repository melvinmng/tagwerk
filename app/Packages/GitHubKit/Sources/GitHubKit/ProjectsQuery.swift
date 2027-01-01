import Foundation
import TagwerkCore

/// GraphQL documents and response shapes for reading projects and issues.
enum ProjectsQuery {
    static let fieldsSelection = """
    dueField: field(name: "\(GitHubMapping.dueField)") { ... on ProjectV2FieldCommon { id name dataType } }
    fields(first: 30) { nodes {
      ... on ProjectV2FieldCommon { id name dataType }
      ... on ProjectV2SingleSelectField { options { id name } }
    } }
    """

    static let fieldValuesSelection = """
    dueValue: fieldValueByName(name: "\(GitHubMapping.dueField)") { ... on ProjectV2ItemFieldDateValue { date } }
    fieldValues(first: 20) { nodes {
      ... on ProjectV2ItemFieldDateValue { date field { ... on ProjectV2FieldCommon { name } } }
      ... on ProjectV2ItemFieldSingleSelectValue { name field { ... on ProjectV2FieldCommon { name } } }
      ... on ProjectV2ItemFieldNumberValue { number field { ... on ProjectV2FieldCommon { name } } }
    } }
    """

    /// The field values of the items of a project as the board reads them (#355): every field type of the project with the IDs and the
    /// colour of the option. Used by `projectItems` only; the task list keeps the cheaper `fieldValuesSelection`.
    static let boardFieldValuesSelection = """
    dueValue: fieldValueByName(name: "\(GitHubMapping.dueField)") { ... on ProjectV2ItemFieldDateValue { date } }
    fieldValues(first: 50) { nodes {
      ... on ProjectV2ItemFieldDateValue { date field { ... on ProjectV2FieldCommon { id name } } }
      ... on ProjectV2ItemFieldSingleSelectValue { name optionId color field { ... on ProjectV2FieldCommon { id name } } }
      ... on ProjectV2ItemFieldNumberValue { number field { ... on ProjectV2FieldCommon { id name } } }
      ... on ProjectV2ItemFieldTextValue { text field { ... on ProjectV2FieldCommon { id name } } }
      ... on ProjectV2ItemFieldIterationValue { title iterationId field { ... on ProjectV2FieldCommon { id name } } }
    } }
    """

    private static let issueFields = """
    id number title body state updatedAt url stateReason viewerCanClose viewerCanReopen viewerCanAssign
    repository { nameWithOwner }
    assignees(first: 10) { nodes { login } }
    issueDependenciesSummary { blockedBy }
    blockedBy(first: 100) { nodes { state number title repository { nameWithOwner } assignees(first: 10) { nodes { login } } } }
    parent { id number title labels(first: 20) { nodes { name } }
      projectItems(first: 5) { nodes { fieldValues(first: 20) { nodes {
        ... on ProjectV2ItemFieldDateValue { date field { ... on ProjectV2FieldCommon { name } } }
      } } } } }
    """

    /// One page of the viewer's open projects; the cursor is `null` for the first page.
    static let viewerProjects = """
    query($cursor: String) { viewer { id login projectsV2(first: 100, after: $cursor, query: "is:open") {
      pageInfo { hasNextPage endCursor }
      nodes {
        id number title closed viewerCanUpdate
        repositories(first: 100) { nodes { nameWithOwner } }
        \(fieldsSelection)
      }
    } } }
    """

    static let issueSelection = """
    \(issueFields)
    labels(first: 20) { nodes { name } }
    """

    private static let issueWithProjects = """
    \(issueSelection)
    \(projectItemsSelection)
    """

    private static let projectItemsSelection = """
    projectItems(first: 20) { nodes {
      id updatedAt isArchived
      project { id number title closed viewerCanUpdate \(fieldsSelection) }
      \(fieldValuesSelection)
    } }
    """

    /// Assigned issues can reveal shared projects that the viewer does not own.
    static let assignedIssues = """
    query($cursor: String) {
      viewer { id login }
      search(query: "is:issue is:open assignee:@me archived:false", type: ISSUE, first: 50, after: $cursor) {
        pageInfo { hasNextPage endCursor }
        nodes { ... on Issue { \(issueWithProjects) } }
      }
    }
    """

    static let issueNode = """
    query($id: ID!) { node(id: $id) { __typename ... on Issue { \(issueWithProjects) } } }
    """

    static let labelIssueNode = """
    query($id: ID!) {
      viewer { id login }
      node(id: $id) { __typename ... on Issue {
        \(issueFields)
        labels(first: 100) { totalCount nodes { name } }
        \(projectItemsSelection)
      } }
    }
    """

    /// Never run an unscoped no:assignee search. Each board has its own cursor.
    /// Request only IDs first so a card on multiple boards needs just one full read.
    static let unassignedItems = """
    query($ids: [ID!]!, $cursor: String, $includeMetadata: Boolean!) {
      viewer { id login }
      nodes(ids: $ids) { ... on ProjectV2 {
        id closed
        ... @include(if: $includeMetadata) { number title viewerCanUpdate \(fieldsSelection) }
        items(first: 100, after: $cursor, query: "is:issue is:open no:assignee") {
          pageInfo { hasNextPage endCursor }
          nodes { isArchived content { ... on Issue { id state repository { isArchived } } } }
        }
      } }
    }
    """

    static let issueNodes = """
    query($ids: [ID!]!) { nodes(ids: $ids) { __typename ... on Issue { \(issueWithProjects) } } }
    """

    struct UnassignedData: Decodable {
        struct Board: Decodable {
            struct Page: Decodable {
                struct Card: Decodable {
                    struct Content: Decodable {
                        struct Repository: Decodable { let isArchived: Bool }
                        let id: String?
                        let state: String?
                        let repository: Repository?
                    }
                    let isArchived: Bool
                    let content: Content?
                }
                let nodes: [Card?]
                let pageInfo: PageInfo
            }
            let id: String
            let closed: Bool
            let items: Page
            let metadata: ProjectNode?

            private enum CodingKeys: CodingKey { case id, closed, items, fields }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                id = try values.decode(String.self, forKey: .id)
                closed = try values.decode(Bool.self, forKey: .closed)
                items = try values.decode(Page.self, forKey: .items)
                metadata = values.contains(.fields) ? try ProjectNode(from: decoder) : nil
            }
        }
        let viewer: SearchData.Identity?
        let nodes: [Board?]
    }

    // MARK: Response shapes

    struct Nodes<Element: Decodable>: Decodable {
        let nodes: [Element]
    }

    struct FieldNode: Decodable {
        struct Option: Decodable { let id: String; let name: String }
        let id: String?
        let name: String?
        let options: [Option]?
        let dataType: String?
    }

    struct ProjectNode: Decodable {
        let id: String
        let number: Int
        let title: String
        let closed: Bool
        let viewerCanUpdate: Bool?
        let fields: Nodes<FieldNode>
        let dueField: FieldNode?
        let repositories: Nodes<IssueContent.Repository>?

        var info: ProjectInfo {
            var available = fields.nodes
            if let dueField, !available.contains(where: { $0.name == GitHubMapping.dueField }) {
                available.append(dueField)
            }
            return ProjectInfo(
                id: id, number: number, title: title,
                fields: available.compactMap { node in
                    guard let id = node.id, let name = node.name else { return nil }
                    if name == GitHubMapping.dueField && (node.dataType != "DATE" || viewerCanUpdate != true) { return nil }
                    return ProjectField(id: id, name: name,
                                        orderedOptions: (node.options ?? []).map { ProjectFieldOption(id: $0.id, name: $0.name) })
                },
                repositories: repositories?.nodes.map(\.nameWithOwner) ?? [],
                canWrite: viewerCanUpdate ?? true
            )
        }
    }

    struct FieldValueNode: Decodable {
        struct FieldName: Decodable { let id: String?; let name: String? }
        let date: String?
        let name: String?
        let number: Double?
        let field: FieldName?
        // Only `boardFieldValuesSelection` asks for these.
        let optionId: String?
        let color: String?
        let iterationId: String?
        let title: String?
        let text: String?

        /// The value as a field of the project with its IDs; `nil` for a node of another type or without a field.
        var fieldRecord: ProjectItemFieldRecord? {
            guard let fieldID = field?.id, let fieldName = field?.name else { return nil }
            let content: ProjectItemFieldRecord.Content
            if let optionId, let name {
                content = .option(id: optionId, name: name, color: color)
            } else if let iterationId, let title {
                content = .iteration(id: iterationId, title: title)
            } else if let number {
                content = .number(number)
            } else if let due = date.flatMap(ProjectsQuery.dueDate) {
                content = .date(due)
            } else if let text {
                content = .text(text)
            } else {
                return nil
            }
            return ProjectItemFieldRecord(fieldID: fieldID, fieldName: fieldName, content: content)
        }
    }

    struct IssueContent: Decodable {
        struct Repository: Decodable { let nameWithOwner: String }
        struct Dependencies: Decodable { let blockedBy: Int? }
        struct Blocker: Decodable {
            let number: Int?
            let title: String?
            let repository: Repository?
            let state: String
            let assignees: Nodes<Login>?
        }
        let blockerLogins: [String]?
        let openBlockerReferences: [String]?
        struct Login: Decodable { let login: String }
        struct Label: Decodable { let name: String }
        struct IssueLabels: Decodable {
            let totalCount: Int?
            let nodes: [Label]
        }
        let __typename: String

        struct ParentNode: Decodable {
            struct Item: Decodable { let fieldValues: Nodes<FieldValueNode> }
            let id: String
            let number: Int
            let title: String
            let labels: Nodes<Label>?
            let projectItems: Nodes<Item>?

            var parent: ParentIssue {
                let due = (projectItems?.nodes ?? [])
                    .flatMap(\.fieldValues.nodes)
                    .first { $0.field?.name == GitHubMapping.dueField && $0.date != nil }
                    .flatMap { $0.date.flatMap(ProjectsQuery.dueDate) }
                return ParentIssue(id: id, number: number, title: title, labels: labels?.nodes.map(\.name) ?? [], due: due)
            }
        }

        enum CodingKeys: String, CodingKey {
            case stateReason, viewerCanClose, viewerCanReopen, viewerCanAssign
            case __typename, id, number, title, body, state, updatedAt, url, repository, assignees, labels, parent, blockedBy, issueDependenciesSummary
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            // Search results of other types decode as empty objects; issue fields carry the type implicitly.
            __typename = try container.decodeIfPresent(String.self, forKey: .__typename)
                ?? (container.contains(.number) ? "Issue" : "Other")
            id = try container.decodeIfPresent(String.self, forKey: .id)
            number = try container.decodeIfPresent(Int.self, forKey: .number)
            title = try container.decodeIfPresent(String.self, forKey: .title)
            body = try container.decodeIfPresent(String.self, forKey: .body)
            state = try container.decodeIfPresent(String.self, forKey: .state)
            stateReason = try container.decodeIfPresent(String.self, forKey: .stateReason)
            viewerCanClose = try container.decodeIfPresent(Bool.self, forKey: .viewerCanClose)
            viewerCanReopen = try container.decodeIfPresent(Bool.self, forKey: .viewerCanReopen)
            viewerCanAssign = try container.decodeIfPresent(Bool.self, forKey: .viewerCanAssign)
            updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
            url = try container.decodeIfPresent(URL.self, forKey: .url)
            repository = try container.decodeIfPresent(Repository.self, forKey: .repository)
            assignees = try container.decodeIfPresent(Nodes<Login>.self, forKey: .assignees)
            let summary = try container.decodeIfPresent(Dependencies.self, forKey: .issueDependenciesSummary)
            let blockers = try container.decodeIfPresent(Nodes<Blocker?>.self, forKey: .blockedBy)
            let open = blockers?.nodes.compactMap { $0 }.filter { $0.state == "OPEN" } ?? []
            let references = open.compactMap { blocker -> String? in
                guard let number = blocker.number, let title = blocker.title else { return nil }
                return "\(blocker.repository?.nameWithOwner ?? "")#\(number) · \(title)"
            }
            openBlockerReferences = references.isEmpty ? nil : references
            var seen = Set<String>()
            let logins = open.flatMap { $0.assignees?.nodes.map(\.login) ?? [] }
            blockerLogins = open.isEmpty && (summary?.blockedBy ?? 0) == 0 ? nil
                : logins.filter { seen.insert($0.lowercased()).inserted }.sorted { $0.lowercased() < $1.lowercased() }
            labels = try container.decodeIfPresent(IssueLabels.self, forKey: .labels)
            parent = try container.decodeIfPresent(ParentNode.self, forKey: .parent)
        }
        let id: String?
        let number: Int?
        let title: String?
        let body: String?
        let state: String?
        let stateReason: String?
        let viewerCanClose: Bool?
        let viewerCanReopen: Bool?
        let viewerCanAssign: Bool?
        let updatedAt: Date?
        let url: URL?
        let repository: Repository?
        let assignees: Nodes<Login>?
        let labels: IssueLabels?
        let parent: ParentNode?

        func record(placements: [ProjectPlacement]) -> GitHubIssueRecord? {
            guard __typename == "Issue", let id, let number, let title, let state, let updatedAt, let url,
                  let repository else { return nil }
            var record = GitHubIssueRecord(
                issueID: id, number: number, repository: repository.nameWithOwner, title: title,
                body: body.flatMap { $0.isEmpty ? nil : $0 }, isOpen: state == "OPEN", url: url, updatedAt: updatedAt,
                labels: labels?.nodes.map(\.name) ?? [], assignees: assignees?.nodes.map(\.login) ?? [],
                placements: placements, parent: parent?.parent, blockerLogins: blockerLogins, openBlockerReferences: openBlockerReferences
            )
            record.stateReason = stateReason
            record.viewerCanClose = viewerCanClose ?? false
            record.viewerCanReopen = viewerCanReopen ?? false
            record.viewerCanAssign = viewerCanAssign ?? false
            return record
        }
    }

    struct ItemNode: Decodable {
        let id: String
        let updatedAt: Date
        let isArchived: Bool
        let fieldValues: Nodes<FieldValueNode>
        let dueValue: FieldValueNode?
        let content: IssueContent?
        let project: ProjectReference?

        func placement(in project: ProjectInfo) -> ProjectPlacement {
            var placement = ProjectPlacement(project: project, itemID: id, itemUpdatedAt: updatedAt,
                                             status: nil, priority: nil, due: nil, estimateMinutes: nil)
            for value in fieldValues.nodes {
                switch value.field?.name {
                case GitHubMapping.statusField?: placement.status = value.name
                case GitHubMapping.priorityField?: placement.priority = value.name.flatMap(GitHubMapping.priority(fromOption:))
                case GitHubMapping.dueField?: placement.due = value.date.flatMap(ProjectsQuery.dueDate)
                case let name? where value.number != nil:
                    if let minutes = GitHubMapping.estimateMinutes(fieldName: name, value: value.number!) {
                        placement.estimateMinutes = minutes
                    }
                default: break
                }
            }
            // The named field may be beyond the first page of populated field values.
            if let date = dueValue?.date { placement.due = ProjectsQuery.dueDate(date) }
            return placement
        }
    }

    /// A project as referenced from an item: the ID always, the full node when queried.
    struct ProjectReference: Decodable {
        let id: String
        let node: ProjectNode?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            node = container.contains(.fields) ? try ProjectNode(from: decoder) : nil
        }

        enum CodingKeys: String, CodingKey { case id, fields }
    }

    struct PageInfo: Decodable {
        let hasNextPage: Bool
        let endCursor: String?
    }

    struct ViewerData: Decodable {
        struct Viewer: Decodable {
            struct Page: Decodable {
                /// Absent in cached or hand-written responses: such a response is the only page.
                let pageInfo: PageInfo?
                let nodes: [ProjectNode]
            }
            let id: String?
            let login: String
            let projectsV2: Page
        }
        let viewer: Viewer
    }

    struct SearchData: Decodable {
        struct Identity: Decodable { let id: String; let login: String }
        let viewer: Identity?
        struct Search: Decodable { let pageInfo: PageInfo; let nodes: [IssueData.IssueNode?] }
        let search: Search
    }

    struct IssueData: Decodable {
        let viewer: SearchData.Identity?
        struct IssueNode: Decodable {
            let content: IssueContent
            let projectItems: Nodes<ItemNode>?

            init(from decoder: Decoder) throws {
                content = try IssueContent(from: decoder)
                guard content.__typename == "Issue" else {
                    projectItems = nil
                    return
                }
                let container = try decoder.container(keyedBy: CodingKeys.self)
                projectItems = try container.decodeIfPresent(Nodes<ItemNode>.self, forKey: .projectItems)
            }

            enum CodingKeys: String, CodingKey { case projectItems }
        }
        let node: IssueNode?
    }

    /// Parses a project date value "YYYY-MM-DD" as a date without time.
    static func dueDate(_ text: String) -> DueDate? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return DueDate(year: parts[0], month: parts[1], day: parts[2])
    }
}
