import Foundation
import TagwerkCore

struct JiraScope: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Hashable, CaseIterable, Sendable { case project, board, filter }

    let cloud: String
    let kind: Kind
    let number: String
    let name: String
    var key: String?

    var id: String { "\(cloud):\(kind.rawValue):\(number)" }
    var title: String { key.map { "\($0) · \(name)" } ?? name }

    var reference: ProjectProgressReference {
        let name: String = switch kind {
        case .project: title
        case .board: String(localized: "Board · \(title)")
        case .filter: String(localized: "Filter · \(title)")
        }
        return ProjectProgressReference(kind: .jira, id: id, title: name)
    }
}

struct JiraChoice: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    var isSubtask = false
    var level: Int?
}

struct JiraCatalog: Codable, Sendable {
    var scopes: [JiraScope] = []
    var priorities: [JiraChoice] = []
    var estimatesByBoard: [String: JiraChoice] = [:]
    var estimateFields: [JiraChoice] { estimates(for: scopes) }

    func estimates(for memberships: [JiraScope]) -> [JiraChoice] {
        var seen = Set<String>()
        return memberships.compactMap { estimatesByBoard[$0.id] }.filter { seen.insert($0.id).inserted }
    }
    var unavailable: [JiraScope.Kind] = []
    var incomplete: Set<JiraScope.Kind> = []

    var projects: [JiraScope] { scopes.filter { $0.kind == .project } }
}

struct JiraPage: Sendable {
    var issues: [JiraJSON] = []
    var truncated = false
    var nextPageToken: String?
}

@MainActor
final class JiraAPI {
    let session: JiraSession
    private var retryAt = Date.distantPast
    var onExpired: (() -> Void)?
    private let transport: any JiraTransport
    var account: JiraAccount { session.account }

    init(session: JiraSession, transport: any JiraTransport) {
        self.session = session
        self.transport = transport
    }

    /// Sends only to the API gateway for the connected cloud. A rejected bearer token can be refreshed once.
    func request(_ path: String, query: [URLQueryItem] = [], method: String = "GET",
                 body: JiraJSON? = nil, write: Bool = false, beforeSend: () throws -> Void = {}) async throws -> JiraJSON {
        do {
            return try await send(path, query: query, method: method, body: body, write: write, beforeSend: beforeSend)
        } catch JiraFailure.expired {
            // Search, comments and board reads can discover revocation ahead of the task-list refresh.
            if session.active {
                session.invalidate()
                onExpired?()
            }
            throw JiraFailure.expired
        }
    }

    private func send(_ path: String, query: [URLQueryItem], method: String, body: JiraJSON?, write: Bool,
                      beforeSend: () throws -> Void) async throws -> JiraJSON {
        let endpoint = account.site.endpoint
        let isRead = method == "GET" || (method == "POST" && path == "rest/api/3/search/jql")
        guard account.site.canWrite || (isRead && !write) else { throw JiraFailure.access }
        guard path.hasPrefix("rest/"), !path.contains(".."), !path.contains("%") else { throw JiraFailure.invalidInput }
        let url = endpoint.appending(path: path).appending(queryItems: query)
        var access = try await session.access()
        for attempt in 0...1 {
            try Task.checkCancellation()
            guard session.active else { throw CancellationError() }
            let request = try URLRequest.jira(url, method: method, token: access, body: body)
            let response: JiraReply
            guard Date() >= retryAt else { throw JiraFailure.rateLimit }
            try beforeSend()
            do { response = try await transport.send(request) }
            catch is CancellationError { throw CancellationError() }
            catch { throw write ? JiraFailure.unknownWrite : JiraFailure.network }
            guard session.active else { throw CancellationError() }
            if response.status == 429 {
                retryAt = max(retryAt, response.retryAt ?? Date().addingTimeInterval(60))
            }
            if response.status == 401, attempt == 0 {
                access = try await session.access(rejected: access)
                continue
            }
            if write, response.status >= 500 { throw JiraFailure.unknownWrite }
            let value: JiraJSON
            do { value = try await response.checked() }
            catch JiraFailure.invalidResponse where write { throw JiraFailure.unknownWrite }
            guard session.active else { throw CancellationError() }
            return value
        }
        throw JiraFailure.expired
    }

    /// Metadata uses offsets. Respect server page limits, and fail closed on a malformed or repeated page.
    func pages(_ path: String, key: String = "values", query: [URLQueryItem] = []) async throws -> [JiraJSON] {
        var all: [JiraJSON] = []
        var previous: [JiraJSON]?
        for _ in 0..<200 {
            let result = try await request(path, query: query + [
                .init(name: "startAt", value: String(all.count)), .init(name: "maxResults", value: "100")
            ])
            let page = result[key].values ?? result["values"].values
            guard let page, page != previous, result["startAt"].number.map({ $0 == all.count }) ?? true else {
                throw JiraFailure.incomplete
            }
            all += page
            if result["isLast"].flag == true || result["total"].number.map({ all.count >= $0 }) == true { return all }
            if result["isLast"].flag == nil && result["total"].number == nil &&
                page.count < (result["maxResults"].number ?? 100) { return all }
            guard !page.isEmpty else { throw JiraFailure.incomplete }
            previous = page
        }
        throw JiraFailure.incomplete
    }

    func catalog(previous: JiraCatalog) async throws -> JiraCatalog {
        var catalog = JiraCatalog()
        for kind in JiraScope.Kind.allCases {
            if kind == .board && !account.site.canReadBoards {
                catalog.unavailable.append(kind)
                continue
            }
            let path: String = switch kind {
            case .project: "rest/api/3/project/search"
            case .filter: "rest/api/3/filter/search"
            case .board: "rest/agile/1.0/board"
            }
            do {
                let rows = try await pages(path)
                var seen = Set<String>()
                for row in rows {
                    guard let id = row["id"].numericID, let name = row["name"].text,
                          seen.insert(id).inserted else { continue }
                    catalog.scopes.append(JiraScope(cloud: account.site.id, kind: kind, number: id,
                                                    name: name, key: row["key"].text))
                }
            } catch JiraFailure.expired { throw JiraFailure.expired }
            catch is CancellationError { throw CancellationError() }
            catch JiraFailure.network { throw JiraFailure.network }
            catch {
                // Jira Software can be missing on a Platform site. Projects and saved filters remain usable.
                catalog.unavailable.append(kind)
                if error as? JiraFailure != .access && error as? JiraFailure != .missing {
                    catalog.incomplete.insert(kind)
                    catalog.scopes += previous.scopes.filter { $0.kind == kind }
                }
            }
        }
        // The global priority search requires manage:jira-configuration. Use the issue and creation screens' allowed values.
        return catalog
    }

    nonisolated static func choice(_ row: JiraJSON) -> JiraChoice? {
        guard let id = row["id"].numericID, let name = row["name"].text else { return nil }
        return JiraChoice(id: id, name: name, isSubtask: row["subtask"].flag == true, level: row["hierarchyLevel"].number)
    }

    static let issueFields = [
        "project", "summary", "description", "issuetype", "parent", "priority", "duedate", "status",
        "updated", "created", "resolutiondate", "labels", "assignee", "timetracking", "timeoriginalestimate",
        "issuelinks", "subtasks", "fixVersions"
    ]
    private static func fields(including boardFields: [JiraChoice]) -> [String] {
        issueFields + boardFields.map(\.id).filter(JiraBoard.isEstimateID)
    }

    /// The estimation field is configured per board. Its display name is not an identifier.
    func configuration(for board: JiraScope) async throws -> JiraJSON {
        guard board.kind == .board, board.cloud == account.site.id,
              JiraJSON.string(board.number).numericID != nil else { throw JiraFailure.invalidInput }
        guard account.site.canReadBoardConfiguration else { return .null }
        do { return try await request("rest/agile/1.0/board/\(board.number)/configuration") }
        catch JiraFailure.access { return .null }
        catch JiraFailure.missing { return .null }
    }

    static let mine = "assignee = currentUser() AND statusCategory != Done"

    /// Board membership comes from the enhanced Software endpoint, including its subfilter and column mapping.
    /// Project and filter IDs are numeric. Untrusted text is never accepted as a JQL fragment from the search UI.
    func search(scope: JiraScope?, condition: String, limit: Int? = nil,
                reconcile: String? = nil, expand: Bool = true, boardFields: [JiraChoice] = [],
                requestedFields: [String]? = nil, after: String? = nil) async throws -> JiraPage {
        let fields = requestedFields ?? Self.fields(including: boardFields)
        var clauses = condition.isEmpty ? [] : ["(\(condition))"]
        var board: String?
        if let scope {
            guard scope.cloud == account.site.id, JiraJSON.string(scope.number).numericID != nil else {
                throw JiraFailure.invalidInput
            }
            switch scope.kind {
            case .board:
                guard account.site.canReadBoards else { throw JiraFailure.access }
                board = scope.number
            case .filter: clauses.append("filter = \(scope.number)")
            case .project: clauses.append("project = \(scope.number)")
            }
        }
        let jql = clauses.joined(separator: " AND ")
        guard board != nil || !jql.isEmpty else { throw JiraFailure.invalidInput }
        var result = JiraPage()
        var token = after
        var visited = Set([after].compactMap { $0 })
        for _ in 0..<200 {
            let count = min(100, (limit ?? Int.max) - result.issues.count)
            let response: JiraJSON
            if let board {
                var query: [URLQueryItem] = [
                    .init(name: "maxResults", value: String(count)),
                    .init(name: "fields", value: fields.joined(separator: ","))
                ]
                if !jql.isEmpty { query.append(.init(name: "jql", value: jql)) }
                if let token { query.append(.init(name: "nextPageToken", value: token)) }
                if let reconcile { query.append(.init(name: "reconcileIssues", value: reconcile)) }
                response = try await request("rest/software/1.0/board/\(board)/issue", query: query)
            } else {
                var body: [String: JiraJSON] = [
                    "jql": .string(jql), "maxResults": .integer(count), "fields": .array(fields.map(JiraJSON.string))
                ]
                if expand { body["expand"] = .string("editmeta,transitions") }
                if let token { body["nextPageToken"] = .string(token) }
                if let reconcile, let id = Int(reconcile) { body["reconcileIssues"] = .array([.integer(id)]) }
                response = try await request("rest/api/3/search/jql", method: "POST", body: .object(body))
            }
            guard let issues = response["issues"].values else { throw JiraFailure.invalidResponse }
            result.issues += issues.prefix(count)
            token = response["nextPageToken"].text
            if let limit, result.issues.count >= limit {
                result.truncated = issues.count > count || token != nil || response["isLast"].flag == false
                result.nextPageToken = token
                return result
            }
            guard let next = token, !next.isEmpty else {
                guard response["isLast"].flag != false else { throw JiraFailure.incomplete }
                return result
            }
            guard visited.insert(next).inserted else { throw JiraFailure.incomplete }
        }
        throw JiraFailure.incomplete
    }

    /// Link stubs often omit the assignee. Only look up incoming blockers, never the entire linked project.
    func blockerDetails(for issues: [JiraJSON]) async throws -> [String: JiraJSON] {
        var ids = Set<String>()
        for issue in issues {
            for link in JiraRecord.blockingLinks(in: issue) {
                let blocker = link["inwardIssue"]
                let category = blocker["fields"]["status"]["statusCategory"]["key"].text
                guard category != "done", let id = blocker["id"].numericID,
                      category == nil || blocker["fields"].fields?["assignee"] == nil else { continue }
                ids.insert(id)
            }
        }
        let ordered = ids.sorted()
        var result: [String: JiraJSON] = [:]
        for start in stride(from: 0, to: ordered.count, by: 50) {
            try Task.checkCancellation()
            let batch = ordered[start..<min(start + 50, ordered.count)]
            do {
                let page = try await search(scope: nil, condition: "id in (\(batch.joined(separator: ",")))",
                                            limit: batch.count, expand: false, requestedFields: ["status", "assignee"])
                for issue in page.issues {
                    if let id = issue["id"].numericID, batch.contains(id) { result[id] = issue }
                }
            } catch JiraFailure.expired { throw JiraFailure.expired }
            catch is CancellationError { throw CancellationError() }
            catch {
                // A failed optional lookup must not discard the known issue keys or the whole task list.
                break
            }
        }
        return result
    }

    func issue(_ id: String, boardFields: [JiraChoice] = []) async throws -> JiraJSON {
        guard JiraJSON.string(id).numericID != nil else { throw JiraFailure.invalidInput }
        return try await request("rest/api/3/issue/\(id)", query: [
            .init(name: "fields", value: Self.fields(including: boardFields).joined(separator: ",")),
            .init(name: "expand", value: "editmeta,transitions")
        ])
    }

    func transitions(_ id: String) async throws -> [JiraTransition] {
        let value = try await request("rest/api/3/issue/\(id)/transitions",
                                      query: [.init(name: "expand", value: "transitions.fields")])
        guard let transitions = value["transitions"].values else { throw JiraFailure.invalidResponse }
        return JiraTransition.available(transitions, expanded: true)
    }

    func permissions(_ id: String) async throws -> Set<String> {
        let query = [
            URLQueryItem(name: "issueId", value: id),
            URLQueryItem(name: "permissions", value: "EDIT_ISSUES,ASSIGN_ISSUES,ADD_COMMENTS,SCHEDULE_ISSUES,TRANSITION_ISSUES")
        ]
        let result = try await request("rest/api/3/mypermissions", query: query)
        guard let values = result["permissions"].fields else { throw JiraFailure.invalidResponse }
        return Set(values.compactMap { $1["havePermission"].flag == true ? $0 : nil })
    }

    func types(project: String) async throws -> [JiraChoice] {
        guard JiraJSON.string(project).numericID != nil else { throw JiraFailure.invalidInput }
        return try await pages("rest/api/3/issue/createmeta/\(project)/issuetypes", key: "issueTypes").compactMap(Self.choice)
    }

    func createFields(project: String, type: String) async throws -> JiraFields {
        guard JiraJSON.string(project).numericID != nil, JiraJSON.string(type).numericID != nil else { throw JiraFailure.invalidInput }
        let values = try await pages("rest/api/3/issue/createmeta/\(project)/issuetypes/\(type)", key: "fields")
        var fields: [String: JiraJSON] = [:]
        for field in values {
            if let key = field["fieldId"].text ?? field["key"].text { fields[key] = field }
        }
        return JiraFields(fields)
    }

    func assignable(project: String, issue: String?, query: String) async throws -> [JiraChoice] {
        var params = [URLQueryItem(name: "maxResults", value: "100")]
        if let issue { params.append(.init(name: "issueKey", value: issue)) }
        else { params.append(.init(name: "project", value: project)) }
        if !query.isEmpty { params.append(.init(name: "query", value: query)) }
        let result = try await request("rest/api/3/user/assignable/search", query: params)
        guard let users = result.values else { throw JiraFailure.invalidResponse }
        var seen = Set<String>()
        return users.compactMap { user in
            guard let id = user["accountId"].text, !id.isEmpty, let name = user["displayName"].text,
                  user["active"].flag != false, seen.insert(id).inserted else { return nil }
            return JiraChoice(id: id, name: name)
        }
    }

    /// Treat special Lucene characters as word boundaries. Exact keys are validated separately.
    nonisolated static func searchCondition(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.range(of: #"^[a-zA-Z][a-zA-Z0-9_]*-[0-9]+$"#, options: .regularExpression) != nil {
            return "key = \"\(text.uppercased())\""
        }
        let words = String(text.prefix(160)).split { !$0.isLetter && !$0.isNumber }
        guard !words.isEmpty else { return nil }
        return "text ~ \"\\\"\(words.joined(separator: " "))\\\"\""
    }
}
