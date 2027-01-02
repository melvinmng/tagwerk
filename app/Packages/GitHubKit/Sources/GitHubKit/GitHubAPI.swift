import Foundation
import TagwerkCore

/// Errors of GitHub API calls.
public enum GitHubAPIError: Error, Equatable, Sendable {
    /// No connection; callers fall back to the cache.
    case network(String)
    case http(Int)
    case graphQL(String)
    case decoding(String)
    /// A repository name that is not "owner/name", or a path that leaves the repository.
    case invalidRepository
}

/// Authenticated access to the GitHub GraphQL and REST APIs.
public struct GitHubAPI: Sendable {
    static let graphQLURL = URL(string: "https://api.github.com/graphql")!
    static let restBaseURL = URL(string: "https://api.github.com")!

    private let transport: HTTPTransport
    private let tokens: TokenManager
    private var boundSession: Int?
    private var beforeRetry: (@Sendable () async throws -> Void)?
    private var beforeSend: (@MainActor @Sendable () throws -> Void)?

    public init(transport: HTTPTransport, tokens: TokenManager) {
        self.transport = transport
        self.tokens = tokens
    }

    /// Keep a multi-request operation on one sign-in. Only the writer's copy has a dispatch check.
    func inSession(_ session: Int, beforeRetry: (@Sendable () async throws -> Void)? = nil,
                   beforeSend: (@MainActor @Sendable () throws -> Void)? = nil) -> Self {
        var copy = self
        copy.boundSession = session
        copy.beforeRetry = beforeRetry
        copy.beforeSend = beforeSend
        return copy
    }

    // MARK: Reading

    public func viewerLogin() async throws -> String {
        try await viewerProjects(maxPages: 1).login
    }

    /// Discover projects from the viewer and their assigned issues. Search for
    /// unassigned work only on these boards or in an explicit project selection.
    public func openProjectIssues(selectedProjectIDs: Set<String>? = nil, knownProjectIDs: Set<String> = []) async throws
        -> (login: String, projects: [ProjectInfo], issues: [GitHubIssueRecord], viewerID: String?, unplaced: [GitHubIssueRecord]) {
        let (login, ownProjects) = try await viewerProjects()
        var projectsByID = Dictionary(ownProjects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var issues = [String: GitHubIssueRecord]()
        var unplaced = [String: GitHubIssueRecord]()
        var viewerID: String?
        var cursor: String?
        for _ in 0..<100 {
            let data: ProjectsQuery.SearchData = try await query(
                ProjectsQuery.assignedIssues, variables: CursorVariables(cursor: cursor), allowPartial: true
            )
            if let viewer = data.viewer {
                guard viewer.login == login, !viewer.id.isEmpty, viewerID == nil || viewer.id == viewerID else {
                    throw TaskWriteError.accessDenied
                }
                viewerID = viewer.id
            }
            for case let node? in data.search.nodes {
                // A stale search hit must never expand discovery to another person's boards.
                guard let assignees = node.content.assignees,
                      AssigneeRules.contains(assignees.nodes.map(\.login), login), node.content.state == "OPEN" else { continue }
                guard let record = Self.record(node, projects: projectsByID) else {
                    // Report what the query can see. A hidden project is not proof that none exists.
                    guard data.viewer != nil, node.content.assignees != nil,
                          node.projectItems?.nodes.isEmpty == true,
                          let candidate = node.content.record(placements: []), candidate.isOpen,
                          AssigneeRules.contains(candidate.assignees, login) else { continue }
                    unplaced[candidate.issueID] = candidate
                    continue
                }
                for placement in record.placements { projectsByID[placement.project.id] = placement.project }
                issues[record.issueID] = record
            }
            guard data.search.pageInfo.hasNextPage, let next = data.search.pageInfo.endCursor, next != cursor else { break }
            cursor = next
        }

        // Retain a selected team board when its last personal assignment is removed.
        let scope = selectedProjectIDs ?? Set(projectsByID.keys).union(knownProjectIDs)
        let boards = try await unassignedIssueIDs(in: scope, missing: scope.subtracting(projectsByID.keys),
                                                  login: login, viewerID: viewerID)
        for project in boards.projects { projectsByID[project.id] = project }
        let candidates = boards.ids.sorted()
        for start in stride(from: 0, to: candidates.count, by: 50) {
            let batch = Array(candidates[start...].prefix(50))
            let data: ProjectsQuery.Nodes<ProjectsQuery.IssueData.IssueNode?> = try await query(
                ProjectsQuery.issueNodes, variables: ["ids": batch], allowPartial: true
            )
            for case let node? in data.nodes {
                // A concurrent handover or project move can change the answer
                // between the board read and this fresh, versioned issue read.
                guard let id = node.content.id, batch.contains(id) else { continue }
                issues[id] = nil
                unplaced[id] = nil
                guard let record = Self.record(node, projects: projectsByID), record.isOpen,
                      record.assignees.isEmpty || AssigneeRules.contains(record.assignees, login),
                      record.placements.contains(where: { scope.contains($0.project.id) }) else { continue }
                for placement in record.placements where scope.contains(placement.project.id) {
                    projectsByID[placement.project.id] = placement.project
                }
                issues[id] = record
            }
        }
        // The later board lookup can observe a revocation during the assigned search.
        // Never reinterpret a revoked placement as a projectless personal issue.
        for id in boards.revoked { projectsByID[id] = nil }
        if !boards.revoked.isEmpty {
            for id in Array(issues.keys) {
                issues[id]?.placements.removeAll { boards.revoked.contains($0.project.id) }
                if issues[id]?.placements.isEmpty == true { issues[id] = nil }
            }
        }
        let projects = projectsByID.values.sorted { ($0.number, $0.id) < ($1.number, $1.id) }
        return (login, projects, issues.values.sorted { $0.issueID < $1.issueID }, viewerID,
                unplaced.values.filter { issues[$0.issueID] == nil }.sorted { $0.issueID < $1.issueID })
    }

    private static func record(_ node: ProjectsQuery.IssueData.IssueNode, projects: [String: ProjectInfo]) -> GitHubIssueRecord? {
        guard node.content.assignees != nil else { return nil }
        let placements = (node.projectItems?.nodes ?? []).compactMap { item -> ProjectPlacement? in
            guard !item.isArchived, let reference = item.project, reference.node?.closed != true,
                  let project = projects[reference.id] ?? reference.node?.info else { return nil }
            return item.placement(in: project)
        }
        guard !placements.isEmpty else { return nil }
        return node.content.record(placements: placements)
    }

    private struct BoardPage: Encodable, Sendable {
        let ids: [String]
        let cursor: String?
        var includeMetadata = false
    }

    private struct BoardSnapshot {
        var ids = Set<String>()
        var projects = [ProjectInfo]()
        var revoked = Set<String>()
    }

    private func unassignedIssueIDs(in scope: Set<String>, missing: Set<String>, login: String,
                                    viewerID: String?) async throws -> BoardSnapshot {
        let projects = scope.sorted()
        var pages = stride(from: 0, to: projects.count, by: 50).map {
            let ids = Array(projects[$0...].prefix(50))
            return BoardPage(ids: ids, cursor: nil, includeMetadata: !missing.isDisjoint(with: ids))
        }
        var cursors = [String: Set<String>]()
        var snapshot = BoardSnapshot()
        while let page = pages.popLast() {
            try Task.checkCancellation()
            let data: ProjectsQuery.UnassignedData = try await query(ProjectsQuery.unassignedItems, variables: page, allowPartial: true)
            if let viewer = data.viewer, viewer.login != login || (viewerID != nil && viewer.id != viewerID) {
                throw TaskWriteError.accessDenied
            }
            // nodes(ids:) uses null placeholders for inaccessible nodes.
            if data.nodes.count == page.ids.count {
                snapshot.revoked.formUnion(Set(page.ids).subtracting(data.nodes.compactMap { $0?.id }))
            }
            for case let board? in data.nodes where page.ids.contains(board.id) {
                guard !board.closed else { snapshot.revoked.insert(board.id); continue }
                if missing.contains(board.id), let info = board.metadata?.info { snapshot.projects.append(info) }
                for case let card? in board.items.nodes where !card.isArchived {
                    guard let issue = card.content, issue.state == "OPEN", issue.repository?.isArchived == false,
                          let id = issue.id else { continue }
                    snapshot.ids.insert(id)
                }
                let info = board.items.pageInfo
                if info.hasNextPage, let next = info.endCursor, cursors[board.id, default: []].insert(next).inserted {
                    pages.append(BoardPage(ids: [board.id], cursor: next))
                }
            }
        }
        return snapshot
    }

    /// Fresh state of one issue with its items in open projects, or `nil` if it is gone.
    public func issue(nodeID: String) async throws -> GitHubIssueRecord? {
        try await issue(nodeID: nodeID, labelViewer: nil)
    }

    /// Check the viewer and label completeness in the same response as the issue.
    func issue(nodeID: String, labelViewer: (id: String?, login: String)?) async throws -> GitHubIssueRecord? {
        let document = labelViewer == nil ? ProjectsQuery.issueNode : ProjectsQuery.labelIssueNode
        let data: ProjectsQuery.IssueData = try await query(document, variables: ["id": nodeID])
        guard let node = data.node else { return nil }
        if let labelViewer {
            guard let viewer = data.viewer, !viewer.id.isEmpty, viewer.login == labelViewer.login,
                  labelViewer.id == nil || viewer.id == labelViewer.id else { throw TaskWriteError.accessDenied }
            guard let labels = node.content.labels, labels.totalCount == labels.nodes.count else {
                throw GitHubAPIError.decoding("Incomplete issue labels")
            }
        }
        let placements = (node.projectItems?.nodes ?? []).compactMap { item -> ProjectPlacement? in
            guard !item.isArchived, let project = item.project?.node, !project.closed else { return nil }
            return item.placement(in: project.info)
        }
        return node.content.record(placements: placements)
    }

    // MARK: Transport

    /// Runs a GraphQL document and decodes its `data` member.
    /// With `allowPartial`, errors next to usable data (e.g. one node of an organization that has not
    /// approved the app) are ignored; the affected nodes arrive as `null` and are skipped.
    func query<Result: Decodable, Variables: Encodable & Sendable>(_ document: String, variables: Variables,
                                                                   allowPartial: Bool = false) async throws -> Result {
        let body = try JSONEncoder().encode(GraphQLRequest(query: document, variables: variables))
        let session = if let boundSession { boundSession } else { await tokens.session }
        let data = try await send(method: "POST", url: Self.graphQLURL, body: body, querySession: session)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope: GraphQLResponse<Result>
        do {
            envelope = try decoder.decode(GraphQLResponse<Result>.self, from: data)
        } catch {
            throw GitHubAPIError.decoding(String(describing: error))
        }
        if let limit = envelope.errors?.first(where: { $0.type == "RATE_LIMITED" }) {
            tokens.budget.recordSecondaryLimit(session: session, now: tokens.now())
            throw GitHubAPIError.graphQL(limit.message)
        }
        if allowPartial, let result = envelope.data { return result }
        if let message = envelope.errors?.first?.message { throw GitHubAPIError.graphQL(message) }
        guard let result = envelope.data else { throw GitHubAPIError.decoding("missing data") }
        return result
    }

    /// Runs a GraphQL document without variables.
    func query<Result: Decodable>(_ document: String) async throws -> Result {
        try await query(document, variables: [String: String]())
    }

    /// Every repository the viewer can access (own, collaborator and organization repositories), most recently
    /// pushed first. Follows the REST pages until a page is shorter than `pageSize`; `maxPages` is only a guard
    /// against a response that never ends. A failing page fails the whole call, so a cached full list is never
    /// replaced by a silently truncated one.
    public func accessibleRepositories(pageSize: Int = 100, maxPages: Int = 100) async throws -> [String] {
        struct Repository: Decodable { let full_name: String }
        var names: [String] = []
        var seen = Set<String>()
        for page in 1...max(maxPages, 1) {
            let data = try await rest("GET", "user/repos", query: [
                URLQueryItem(name: "affiliation", value: "owner,collaborator,organization_member"),
                URLQueryItem(name: "sort", value: "pushed"),
                URLQueryItem(name: "per_page", value: String(pageSize)),
                URLQueryItem(name: "page", value: String(page)),
            ])
            let repositories: [Repository]
            do {
                repositories = try JSONDecoder().decode([Repository].self, from: data)
            } catch {
                throw GitHubAPIError.decoding(String(describing: error))
            }
            // The order by push time can shift between two requests; a repository must not be listed twice.
            for repository in repositories where seen.insert(repository.full_name).inserted {
                names.append(repository.full_name)
            }
            if repositories.count < pageSize { break }
        }
        return names
    }

    /// Repositories can have more than one page of assignable people.
    public func assignableUsers(repository: String) async throws -> [String] {
        struct User: Decodable { let login: String }
        let path = "repos/\(try Self.checked(repository))/assignees"
        var names = [String]()
        var seen = Set<String>()
        var page = 1
        while true {
            try Task.checkCancellation()
            var parameters = [URLQueryItem(name: "per_page", value: "100")]
            if page > 1 { parameters.append(URLQueryItem(name: "page", value: String(page))) }
            let data = try await rest("GET", path, query: parameters)
            let users: [User]
            do { users = try JSONDecoder().decode([User].self, from: data) }
            catch { throw GitHubAPIError.decoding(String(describing: error)) }
            let previous = names.count
            for user in users where seen.insert(user.login.lowercased()).inserted { names.append(user.login) }
            guard users.count == 100, names.count > previous else { return names }
            page += 1
        }
    }

    /// Sends a REST request with an optional JSON body and returns the response body.
    @discardableResult
    func rest(_ method: String, _ path: String, query: [URLQueryItem] = [],
              body: (any Encodable & Sendable)? = nil, component: String? = nil) async throws -> Data {
        var url = Self.restBaseURL.appending(path: path)
        if let component {
            guard !component.isEmpty, component != ".", component != ".." else { throw GitHubAPIError.invalidRepository }
            url.append(component: component)
        }
        if !query.isEmpty { url.append(queryItems: query) }
        let data = try body.map { try JSONEncoder().encode($0) }
        return try await send(method: method, url: url, body: data)
    }

    /// The viewer's open projects, all pages. `maxPages` only guards against a response that never ends; a failing
    /// page fails the whole call, so a cached full list is never replaced by a silently truncated one.
    func viewerProjects(maxPages: Int = 50, expectedViewerID: String? = nil,
                        writeTargets: Set<String> = []) async throws -> (login: String, projects: [ProjectInfo]) {
        var login = ""
        var viewerID = expectedViewerID
        var missing = writeTargets
        var nodes: [ProjectsQuery.ProjectNode] = []
        var cursor: String?
        for _ in 0..<max(maxPages, 1) {
            let data: ProjectsQuery.ViewerData = try await query(ProjectsQuery.viewerProjects,
                                                                 variables: CursorVariables(cursor: cursor))
            guard !data.viewer.login.isEmpty, login.isEmpty || login == data.viewer.login,
                  viewerID == nil || viewerID == data.viewer.id else { throw TaskWriteError.accessDenied }
            login = data.viewer.login
            viewerID = data.viewer.id
            let page = data.viewer.projectsV2
            // A missing permission on a live response is not a grant, even for legacy catalogs.
            for node in page.nodes where writeTargets.contains(node.id) {
                guard !node.closed, node.viewerCanUpdate == true else { throw TaskWriteError.accessDenied }
                missing.remove(node.id)
            }
            nodes += page.nodes
            // A page that claims a successor without a new cursor would repeat itself forever.
            guard let info = page.pageInfo, info.hasNextPage, let next = info.endCursor, next != cursor else { break }
            cursor = next
        }
        guard missing.isEmpty else { throw TaskWriteError.notFound }
        let projects = nodes.filter { !$0.closed }.map(\.info).sorted { $0.number < $1.number }
        return (login, projects)
    }

    /// Adds authentication; after HTTP 401 refreshes the token once and retries.
    private func send(method: String, url: URL, body: Data?, querySession: Int? = nil) async throws -> Data {
        let session = if let current = querySession ?? boundSession { current } else { await tokens.session }
        let token = try await authToken { try await tokens.validAccessToken(in: session) }
        let (data, response) = try await perform(method: method, url: url, body: body, token: token, session: session)
        guard response.statusCode == 401 else { return try check(data, response) }
        let fresh = try await authToken {
            let refreshed = try await tokens.handleUnauthorized(failedToken: token, in: session)
            guard let beforeRetry else { return refreshed }
            try await beforeRetry()
            // The verification request may itself have rotated the credential or lost the session.
            return try await tokens.validAccessToken(in: session)
        }
        let (retryData, retryResponse) = try await perform(method: method, url: url, body: body, token: fresh, session: session)
        return try check(retryData, retryResponse)
    }

    private func authToken(_ fetch: () async throws -> String) async throws -> String {
        do {
            return try await fetch()
        } catch GitHubAuthError.network(let message) {
            throw GitHubAPIError.network(message)
        }
    }

    private func perform(method: String, url: URL, body: Data?, token: String, session: Int) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let graphQL = url == Self.graphQLURL
        guard !tokens.budget.blocked(graphQL: graphQL, now: tokens.now()) else { throw GitHubAPIError.http(429) }
        try await beforeSend?()
        do {
            let (data, response) = try await transport.send(request)
            tokens.budget.record(response, graphQL: graphQL, session: session, now: tokens.now())
            return (data, response)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw GitHubAPIError.network(error.localizedDescription)
        }
    }

    private func check(_ data: Data, _ response: HTTPURLResponse) throws -> Data {
        if response.statusCode == 403,
           response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" || response.value(forHTTPHeaderField: "Retry-After") != nil {
            throw GitHubAPIError.http(429)
        }
        guard (200..<300).contains(response.statusCode) else { throw GitHubAPIError.http(response.statusCode) }
        return data
    }

    private struct GraphQLRequest<Variables: Encodable>: Encodable {
        let query: String
        let variables: Variables
    }

    private struct GraphQLResponse<Result: Decodable>: Decodable {
        struct Message: Decodable { let message: String; let type: String? }
        let data: Result?
        let errors: [Message]?
    }

    private struct CursorVariables: Encodable, Sendable {
        let cursor: String?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(cursor, forKey: .cursor)
        }

        enum CodingKeys: String, CodingKey { case cursor }
    }
}
