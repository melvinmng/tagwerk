import Foundation
import TagwerkCore

/// One issue of a GitHub Project or repository as the project progress reads it (#332): every issue of the project, whoever it is
/// assigned to. Pull requests and draft issues are not read.
public struct ProjectItemRecord: Sendable, Equatable {
    public let issueID: String
    public let number: Int
    public let repository: String
    public let title: String
    public let url: URL
    public let state: ProjectItemState
    public let createdAt: Date?
    public let closedAt: Date?
    public let updatedAt: Date?
    public let assignees: [String]
    /// The Status of the item in the project; `nil` for the issues of a repository.
    public let status: String?
    public let due: DueDate?
    /// The estimate of the item in minutes (project field "Estimate (h)" or "Estimate (MDs)"); `nil` when the project has none.
    public let estimateMinutes: Int?
    /// Open issues that block this one (native dependency "Blocked by").
    public let openBlockedByCount: Int
    /// Open issues that wait for this one (native dependency "Blocking").
    public let openBlockingCount: Int
    /// The item sits on the board but is archived there. It still counts: completing an issue in Tagwerk can leave an archived item.
    public let isArchived: Bool
    /// Node ID of the item in the project; `nil` for the issues of a repository.
    public let itemID: String?
    /// The option of the field "Priority" (name and ID); `nil` without a value or a field.
    public let priority: String?
    public let priorityOptionID: String?
    /// The values of the fields of the project that belong to the item, in the order GitHub returns them.
    public let fieldValues: [ProjectItemFieldRecord]
    public let labels: [String]
    public let milestone: String?
    public let issueType: String?
    public let parentNumber: Int?
    public let parentTitle: String?
    /// `nil` when the issue has no sub-issues.
    public let subIssuesTotal: Int?
    public let subIssuesCompleted: Int?
    public let linkedPullRequests: [Int]
    /// `viewerCanClose` and `viewerCanReopen` of the issue.
    public let viewerCanClose: Bool
    public let viewerCanReopen: Bool

    public init(issueID: String, number: Int, repository: String, title: String, url: URL, state: ProjectItemState,
                createdAt: Date?, closedAt: Date?, updatedAt: Date? = nil, assignees: [String] = [], status: String? = nil,
                due: DueDate? = nil, estimateMinutes: Int? = nil, openBlockedByCount: Int = 0, openBlockingCount: Int = 0,
                isArchived: Bool = false, itemID: String? = nil, priority: String? = nil, priorityOptionID: String? = nil,
                fieldValues: [ProjectItemFieldRecord] = [], labels: [String] = [], milestone: String? = nil,
                issueType: String? = nil, parentNumber: Int? = nil, parentTitle: String? = nil, subIssuesTotal: Int? = nil,
                subIssuesCompleted: Int? = nil, linkedPullRequests: [Int] = [], viewerCanClose: Bool = false,
                viewerCanReopen: Bool = false) {
        self.issueID = issueID
        self.number = number
        self.repository = repository
        self.title = title
        self.url = url
        self.state = state
        self.createdAt = createdAt
        self.closedAt = closedAt
        self.updatedAt = updatedAt
        self.assignees = assignees
        self.status = status
        self.due = due
        self.estimateMinutes = estimateMinutes
        self.openBlockedByCount = openBlockedByCount
        self.openBlockingCount = openBlockingCount
        self.isArchived = isArchived
        self.itemID = itemID
        self.priority = priority
        self.priorityOptionID = priorityOptionID
        self.fieldValues = fieldValues
        self.labels = labels
        self.milestone = milestone
        self.issueType = issueType
        self.parentNumber = parentNumber
        self.parentTitle = parentTitle
        self.subIssuesTotal = subIssuesTotal
        self.subIssuesCompleted = subIssuesCompleted
        self.linkedPullRequests = linkedPullRequests
        self.viewerCanClose = viewerCanClose
        self.viewerCanReopen = viewerCanReopen
    }
}

/// The value of one field of the project for one item.
public struct ProjectItemFieldRecord: Sendable, Equatable {
    public enum Content: Sendable, Equatable {
        /// A single-select value; `color` is the name of the colour as GitHub spells it ("BLUE").
        case option(id: String, name: String, color: String?)
        case iteration(id: String, title: String)
        case number(Double)
        case date(DueDate)
        case text(String)
    }

    /// Node ID and name of the project field.
    public let fieldID: String
    public let fieldName: String
    public let content: Content

    public init(fieldID: String, fieldName: String, content: Content) {
        self.fieldID = fieldID
        self.fieldName = fieldName
        self.content = content
    }
}

/// The issues of one project and whether the read stopped at the page limit.
public struct ProjectItems: Sendable, Equatable {
    public let items: [ProjectItemRecord]
    /// More pages were announced than `maxPages` allows: the oldest or last items are missing.
    public let isTruncated: Bool

    public init(items: [ProjectItemRecord], isTruncated: Bool) {
        self.items = items
        self.isTruncated = isTruncated
    }
}

extension ProjectsQuery {
    /// The fields of an issue that the progress needs. `issueDependenciesSummary.blockedBy` and `.blocking` count the *open*
    /// issues (the totals count all), which is what blocked means: a closed blocker no longer blocks.
    static let progressIssueSelection = """
    id number title url state stateReason createdAt closedAt updatedAt viewerCanClose viewerCanReopen
    repository { nameWithOwner }
    assignees(first: 10) { nodes { login } }
    issueDependenciesSummary { blockedBy blocking }
    labels(first: 10) { nodes { name } }
    milestone { title }
    issueType { name }
    parent { number title }
    subIssuesSummary { total completed }
    closedByPullRequestsReferences(first: 5) { nodes { number } }
    """

    /// One page of the items of a project; `$id` is the node ID of the project.
    static let projectItems = """
    query($id: ID!, $cursor: String) { node(id: $id) { ... on ProjectV2 {
      items(first: 100, after: $cursor) {
        pageInfo { hasNextPage endCursor }
        nodes {
          id
          isArchived
          \(boardFieldValuesSelection)
          content { __typename ... on Issue { \(progressIssueSelection) } }
        }
      }
    } } }
    """

    /// One page of the issues of a repository, newest first.
    static let repositoryIssues = """
    query($owner: String!, $name: String!, $cursor: String) { repository(owner: $owner, name: $name) {
      issues(first: 100, after: $cursor, orderBy: { field: CREATED_AT, direction: DESC }) {
        pageInfo { hasNextPage endCursor }
        nodes { \(progressIssueSelection) }
      }
    } }
    """

    struct ProgressIssue: Decodable {
        struct Summary: Decodable { let blockedBy: Int?; let blocking: Int? }
        let __typename: String?
        let id: String?
        let number: Int?
        let title: String?
        let url: URL?
        let state: String?
        let stateReason: String?
        let createdAt: Date?
        let closedAt: Date?
        let updatedAt: Date?
        let repository: IssueContent.Repository?
        let assignees: Nodes<IssueContent.Login>?
        let issueDependenciesSummary: Summary?
        let viewerCanClose: Bool?
        let viewerCanReopen: Bool?
        let labels: Nodes<IssueContent.Label>?
        let milestone: Milestone?
        let issueType: IssueType?
        let parent: Parent?
        let subIssuesSummary: SubIssues?
        let closedByPullRequestsReferences: Nodes<PullRequestNumber>?

        struct Milestone: Decodable { let title: String }
        struct IssueType: Decodable { let name: String }
        struct Parent: Decodable { let number: Int; let title: String }
        struct SubIssues: Decodable { let total: Int; let completed: Int }
        struct PullRequestNumber: Decodable { let number: Int }

        /// Issues only; a pull request or draft issue has no `number` in this selection and a node without a type is read as an issue.
        func record(item: ProgressItem?) -> ProjectItemRecord? {
            if let __typename, __typename != "Issue" { return nil }
            guard let id, let number, let title, let url, let state, let repository else { return nil }
            let itemState: ProjectItemState
            if state == "OPEN" {
                itemState = .open
            } else {
                // The rule of `ClosedIssue.isCompleted`: no reason (older issues) and "completed" count as done.
                itemState = (stateReason == nil || stateReason == "COMPLETED") ? .completed : .closedNotPlanned
            }
            var status: String?
            var due: DueDate?
            var estimateMinutes: Int?
            var priority: String?
            var priorityOptionID: String?
            var fieldValues: [ProjectItemFieldRecord] = []
            for value in item?.fieldValues.nodes ?? [] {
                if let fieldRecord = value.fieldRecord { fieldValues.append(fieldRecord) }
                switch value.field?.name {
                case GitHubMapping.statusField?: status = value.name
                case GitHubMapping.priorityField?:
                    priority = value.name
                    priorityOptionID = value.optionId
                case GitHubMapping.dueField?: due = value.date.flatMap(ProjectsQuery.dueDate)
                case let name? where value.number != nil:
                    if let minutes = GitHubMapping.estimateMinutes(fieldName: name, value: value.number ?? 0) { estimateMinutes = minutes }
                default: break
                }
            }
            return ProjectItemRecord(
                issueID: id, number: number, repository: repository.nameWithOwner, title: title, url: url, state: itemState,
                createdAt: createdAt, closedAt: itemState == .open ? nil : closedAt, updatedAt: updatedAt,
                assignees: assignees?.nodes.map(\.login) ?? [], status: status, due: due, estimateMinutes: estimateMinutes,
                openBlockedByCount: issueDependenciesSummary?.blockedBy ?? 0,
                openBlockingCount: issueDependenciesSummary?.blocking ?? 0, isArchived: item?.isArchived ?? false,
                itemID: item?.id, priority: priority, priorityOptionID: priorityOptionID, fieldValues: fieldValues,
                labels: labels?.nodes.map(\.name) ?? [], milestone: milestone?.title, issueType: issueType?.name,
                parentNumber: parent?.number, parentTitle: parent?.title,
                // An issue without sub-issues reports a total of 0.
                subIssuesTotal: (subIssuesSummary?.total ?? 0) > 0 ? subIssuesSummary?.total : nil,
                subIssuesCompleted: (subIssuesSummary?.total ?? 0) > 0 ? subIssuesSummary?.completed : nil,
                linkedPullRequests: closedByPullRequestsReferences?.nodes.map(\.number) ?? [],
                viewerCanClose: viewerCanClose ?? false, viewerCanReopen: viewerCanReopen ?? false)
        }
    }

    struct ProgressItem: Decodable {
        /// Optional so that hand-written responses without an item ID still decode.
        let id: String?
        let isArchived: Bool
        let fieldValues: Nodes<FieldValueNode>
        let content: ProgressIssue?

        enum CodingKeys: String, CodingKey { case id, isArchived, fieldValues, content }
    }

    struct ProjectItemsData: Decodable {
        struct Project: Decodable {
            struct Page: Decodable { let pageInfo: PageInfo; let nodes: [ProgressItem?] }
            let items: Page
        }
        let node: Project?
    }

    struct RepositoryIssuesData: Decodable {
        struct Repository: Decodable {
            struct Page: Decodable { let pageInfo: PageInfo; let nodes: [ProgressIssue?] }
            let issues: Page
        }
        let repository: Repository?
    }
}

private struct ProjectItemsVariables: Encodable, Sendable {
    let id: String
    let cursor: String?
}

private struct RepositoryIssuesVariables: Encodable, Sendable {
    let owner: String
    let name: String
    let cursor: String?
}

extension GitHubAPI {
    /// Pages of 100: a project of 10,000 issues is far beyond a personal project, and the limit only guards against a response that
    /// never ends. A project that exceeds it is reported as truncated.
    public static let projectItemsMaxPages = 100

    /// Every issue of the project `projectID` (node ID), assigned to anyone, archived items included. Follows the cursor until the
    /// last page; a failing page fails the whole call, so a partial history is never shown as complete. Throws `GitHubAPIError`.
    public func projectItems(projectID: String, maxPages: Int = GitHubAPI.projectItemsMaxPages) async throws -> ProjectItems {
        var records: [ProjectItemRecord] = []
        var cursor: String?
        var truncated = false
        for page in 0..<max(maxPages, 1) {
            let data: ProjectsQuery.ProjectItemsData = try await query(
                ProjectsQuery.projectItems, variables: ProjectItemsVariables(id: projectID, cursor: cursor), allowPartial: true)
            guard let items = data.node?.items else { throw GitHubAPIError.decoding("missing node") }
            for item in items.nodes.compactMap({ $0 }) {
                if let record = item.content?.record(item: item) { records.append(record) }
            }
            guard items.pageInfo.hasNextPage, let next = items.pageInfo.endCursor, next != cursor else { break }
            cursor = next
            if page == max(maxPages, 1) - 1 { truncated = true }
        }
        return ProjectItems(items: Self.uniqueByIssue(records), isTruncated: truncated)
    }

    /// Every issue of the repository ("owner/name"), newest first, with the same rules as `projectItems`.
    public func repositoryIssues(_ repository: String, maxPages: Int = GitHubAPI.projectItemsMaxPages) async throws -> ProjectItems {
        let parts = try Self.checked(repository).split(separator: "/").map(String.init)
        var records: [ProjectItemRecord] = []
        var cursor: String?
        var truncated = false
        for page in 0..<max(maxPages, 1) {
            let data: ProjectsQuery.RepositoryIssuesData = try await query(
                ProjectsQuery.repositoryIssues,
                variables: RepositoryIssuesVariables(owner: parts[0], name: parts[1], cursor: cursor), allowPartial: true)
            guard let issues = data.repository?.issues else { throw GitHubAPIError.decoding("missing repository node") }
            records += issues.nodes.compactMap { $0?.record(item: nil) }
            guard issues.pageInfo.hasNextPage, let next = issues.pageInfo.endCursor, next != cursor else { break }
            cursor = next
            if page == max(maxPages, 1) - 1 { truncated = true }
        }
        return ProjectItems(items: Self.uniqueByIssue(records), isTruncated: truncated)
    }

    /// An issue can sit in a project twice (a moved item); it counts once.
    private static func uniqueByIssue(_ records: [ProjectItemRecord]) -> [ProjectItemRecord] {
        var seen = Set<String>()
        return records.filter { seen.insert($0.issueID).inserted }
    }
}
