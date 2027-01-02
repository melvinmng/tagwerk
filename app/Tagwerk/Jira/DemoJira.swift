#if DEBUG && targetEnvironment(simulator)
import Foundation
import TagwerkCore

/// In-memory Jira Cloud fixture for the simulator. The app exercises the production API, mapper and write paths.
enum DemoJira {
    struct MemoryOnly: JiraCredentialStore {
        func load() throws -> JiraCredentials? { nil }
        func save(_ value: JiraCredentials) throws {}
        func delete() throws {}
    }

    static let scopes: Set<String> = [
        "read:jira-user", "read:jira-work", "write:jira-work", "read:board-scope:jira-software",
        "read:project:jira", "read:issue-details:jira", "read:board-scope.admin:jira-software"
    ]
    static let site = JiraSite(id: "11111111-2222-3333-4444-555555555555", name: "Team",
                               url: URL(string: "https://team.example.invalid")!, grant: JiraGrant(scopes: scopes))!
    static let account = JiraAccount(site: site, accountID: "test-user", displayName: "Alex")

    @MainActor
    static func provider(transport: any JiraTransport = Service(), cache: JiraCache? = nil,
                         selection: Set<String>? = nil, account: JiraAccount = DemoJira.account) -> JiraTaskProvider {
        let oauth = JiraOAuth(origin: "https://broker.example.invalid", transport: transport)
        let token = JiraToken(access: "fixture", refresh: "fixture", expires: .distantFuture, issuer: oauth.base!)
        let session = JiraSession(credentials: JiraCredentials(account: account, token: token), store: MemoryOnly(), oauth: oauth)
        return JiraTaskProvider(api: JiraAPI(session: session, transport: transport),
                                cache: cache ?? JiraCache(account: account, directory: nil), selection: selection)
    }

    actor Service: JiraTransport {
        private var issues: [String: JiraJSON]
        private var revision = 1
        private let delayedInbox = ProcessInfo.processInfo.arguments.contains("-TagwerkUITestJiraDelayedInbox")
        private let deniedClaim = ProcessInfo.processInfo.arguments.contains("-TagwerkUITestJiraDeniedClaim")
        private let allowsDueDateOnCreate: Bool

        init(due: PlanDay? = nil, blocked: Bool = false, allowsDueDateOnCreate: Bool = true, inbox: Bool = false) {
            self.allowsDueDateOnCreate = allowsDueDateOnCreate
            var changes = due.map { ["duedate": JiraJSON.string(TaskActivityRules.dayText($0))] } ?? [:]
            if blocked {
                let person: JiraJSON = .object(["accountId": .string("other"), "displayName": .string("Kim Berger")])
                let blocker = Self.issue(id: "81", changes: ["assignee": person])
                changes["issuelinks"] = .array([.object(["type": .object(["name": .string("Blocks")]), "inwardIssue": blocker])])
            }
            issues = ["42": Self.issue(changes: changes)]
            if inbox {
                issues["81"] = Self.issue(id: "81", changes: ["assignee": .null, "summary": .string("Testvorgang")])
            }
        }

        static let project = JiraJSON.object(["id": .string("10"), "key": .string("APP"), "name": .string("Entwicklung")])
        static let person = JiraJSON.object(["accountId": .string("test-user"), "displayName": .string("Alex")])
        static let type = JiraJSON.object(["id": .string("1"), "name": .string("Aufgabe"), "hierarchyLevel": .integer(0)])
        static let priorities = ["Hoch", "Normal", "Niedrig"].enumerated().map { index, name in
            JiraJSON.object(["id": .string(String(index + 1)), "name": .string(name)])
        }
        static let metadata: [String: JiraJSON] = {
            let keys = ["summary", "description", "duedate", "priority", "assignee", "parent", "labels", "timetracking", "customfield_12001"]
            return Dictionary(uniqueKeysWithValues: keys.map { key in
                var field: [String: JiraJSON] = ["fieldId": .string(key), "operations": .array([.string("set")]),
                                                  "name": .string(key), "required": .bool(key == "summary")]
                if key == "priority" { field["allowedValues"] = .array(priorities) }
                if key == "customfield_12001" { field["schema"] = .object(["type": .string("number")]) }
                return (key, .object(field))
            })
        }()
        static let rights = ["EDIT_ISSUES", "SCHEDULE_ISSUES", "ASSIGN_ISSUES", "ADD_COMMENTS", "TRANSITION_ISSUES"]

        static func status(done: Bool) -> JiraJSON {
            .object(["id": .string(done ? "2" : "1"), "name": .string(done ? "Fertig" : "Offen"),
                     "statusCategory": .object(["key": .string(done ? "done" : "new")])])
        }

        static func actions(done: Bool) -> JiraJSON {
            .array([.object(["id": .string(done ? "31" : "21"), "name": .string(done ? "Wieder öffnen" : "Abschließen"),
                             "to": status(done: !done), "hasScreen": .bool(false)])])
        }

        static func issue(id: String = "42", done: Bool = false, revision: Int = 1, changes: [String: JiraJSON] = [:]) -> JiraJSON {
            var fields: [String: JiraJSON] = [
                "summary": .string("Beispielvorgang"), "description": JiraDocument.make("Prüfung der Ansicht"),
                "project": project, "issuetype": type, "assignee": person, "priority": priorities[1], "labels": .array([.string("App")]),
                "timetracking": .object(["originalEstimateSeconds": .integer(1800)]), "customfield_12001": .decimal(3.5),
                "created": .string("2026-01-01T10:00:00.000+0000")
            ]
            fields.merge(changes) { _, value in value }
            fields["status"] = status(done: done)
            fields["updated"] = .string("2026-01-02T10:00:00.\(String(format: "%03d", revision))+0000")
            fields["resolutiondate"] = done ? fields["updated"] : .null
            fields["project"] = project
            fields["issuetype"] = type
            if fields["assignee"]?["accountId"].text == "test-user" { fields["assignee"] = person }
            if let id = fields["priority"]?["id"].text { fields["priority"] = priorities.first { $0["id"].text == id } }
            if let minutes = fields["timetracking"]?["originalEstimate"].text, let value = Int(minutes.dropLast()) {
                fields["timetracking"] = .object(["originalEstimateSeconds": .integer(value * 60)])
            }
            return .object(["id": .string(id), "key": .string("APP-\(id)"), "fields": .object(fields),
                            "editmeta": .object(["fields": .object(metadata)]), "transitions": actions(done: done)])
        }

        func send(_ request: URLRequest) async throws -> JiraReply {
            let path = request.url?.path ?? ""
            let method = request.httpMethod ?? "GET"
            let payload = try request.httpBody.map { try JSONDecoder().decode(JiraJSON.self, from: $0) } ?? .null
            func reply(_ value: JiraJSON, _ code: Int = 200) throws -> JiraReply {
                try JiraReply(status: code, data: JSONEncoder().encode(value))
            }
            func page(_ values: [JiraJSON]) throws -> JiraReply {
                try reply(.object(["values": .array(values), "isLast": .bool(true)]))
            }
            if path.hasSuffix("/myself") { return try reply(Self.person) }
            if path.hasSuffix("/project/search") { return try page([Self.project]) }
            if path.hasSuffix("/board") { return try page([.object(["id": .integer(10), "name": .string("Sprint")])]) }
            if path.hasSuffix("/filter/search") { return try page([.object(["id": .string("10"), "name": .string("Wichtig")])]) }
            if path.hasSuffix("/issuetypes") { return try page([Self.type]) }
            if path.hasSuffix("/issuetypes/1") {
                let fields = Self.metadata.filter { allowsDueDateOnCreate || $0.key != "duedate" }
                return try page(Array(fields.values))
            }
            if path.hasSuffix("/assignable/search") { return try reply(.array([Self.person])) }
            if path.hasSuffix("/mypermissions") {
                let allowed = Self.rights.map { ($0, JiraJSON.object(["havePermission": .bool(true)])) }
                return try reply(.object(["permissions": .object(Dictionary(uniqueKeysWithValues: allowed))]))
            }
            if path.hasSuffix("/statuses") { return try reply(.array([])) }
            if path.hasSuffix("/configuration") {
                let columns = [false, true].map { done in
                    JiraJSON.object(["name": Self.status(done: done)["name"], "statuses": .array([Self.status(done: done)])])
                }
                let measure = JiraJSON.object(["fieldId": .string("customfield_12001"), "displayName": .string("Story Points")])
                return try reply(.object(["columnConfig": .object(["columns": .array(columns)]),
                                          "estimation": .object(["type": .string("field"), "field": measure])]))
            }
            if path.hasSuffix("/search/jql") || path.hasSuffix("/board/10/issue") {
                let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems
                let jql = payload["jql"].text ?? query?.first { $0.name == "jql" }?.value ?? ""
                if delayedInbox && jql.contains("assignee IS EMPTY") && !jql.contains("id = ") {
                    try await Task.sleep(for: .seconds(3))
                }
                // A scoped preflight requests one specific issue before applying maxResults.
                let matches = issues.values.filter { issue in
                    let fields = issue["fields"]
                    if jql.contains("assignee IS EMPTY"), fields["assignee"] != .null { return false }
                    if jql.contains("statusCategory != Done"), fields["status"]["id"].text == "2" { return false }
                    if jql.hasPrefix("(id = "), let id = issue["id"].text {
                        return jql.hasPrefix("(id = \(id) ") || jql.hasPrefix("(id = \(id))")
                    }
                    return true
                }
                return try reply(.object(["issues": .array(matches), "isLast": .bool(true)]))
            }
            if path.hasSuffix("/api/3/issue"), method == "POST" {
                let id = String(42 + issues.count)
                issues[id] = Self.issue(id: id, changes: payload["fields"].fields ?? [:])
                return try reply(.object(["id": .string(id), "key": .string("APP-\(id)")]), 201)
            }
            guard let id = path.split(separator: "/").last(where: { Int($0) != nil }).map(String.init),
                  let original = issues[id], var fields = original["fields"].fields else { return try reply(.null, 404) }
            if method == "GET" {
                if path.hasSuffix("/transitions") { return try reply(.object(["transitions": original["transitions"]])) }
                return try reply(original)
            }
            if method == "PUT", id == "81", payload["fields"]["assignee"] != .null, delayedInbox {
                try await Task.sleep(for: .seconds(3))
                if deniedClaim { return try reply(.null, 403) }
            }
            var done = fields["status"]?["id"].text == "2"
            if method == "PUT" { fields.merge(payload["fields"].fields ?? [:]) { _, new in new } }
            else if method == "POST", path.hasSuffix("/transitions") {
                guard payload["transition"]["id"].text == (done ? "31" : "21") else { return try reply(.null, 400) }
                done.toggle()
            } else if !path.hasSuffix("/comment") { return try reply(.null, 405) }
            revision += 1
            issues[id] = Self.issue(id: id, done: done, revision: revision, changes: fields)
            return try reply(.null)
        }
    }
}
#endif
