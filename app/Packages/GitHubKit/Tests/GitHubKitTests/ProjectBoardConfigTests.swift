import Foundation
import Testing
@testable import GitHubKit

struct ProjectBoardConfigTests {
    let transport = StubTransport()

    private func makeAPI() -> GitHubAPI {
        let credentials = GitHubCredentials(accessToken: "gho_valid", refreshToken: "ghr", accessExpiresAt: nil, refreshExpiresAt: nil)
        let client = DeviceFlowClient(clientID: "client", transport: transport, sleep: { _ in }, now: { fixedNow })
        let tokens = TokenManager(store: MemoryCredentialStore(credentials), client: client, now: { fixedNow })
        return GitHubAPI(transport: transport, tokens: tokens)
    }

    private static let statusField = #"{"id":"F_status","name":"Status","dataType":"SINGLE_SELECT","options":[{"id":"O_back","name":"Backlog","color":"GRAY"},{"id":"O_ready","name":"Ready","color":"BLUE"},{"id":"O_done","name":"Done","color":"GREEN"}]}"#
    private static let sprintField = #"{"id":"F_sprint","name":"Sprint","dataType":"ITERATION","configuration":{"iterations":[{"id":"IT_5","title":"Sprint 5"},{"id":"IT_6","title":"Sprint 6"}],"completedIterations":[{"id":"IT_4","title":"Sprint 4"}]}}"#
    private static let dueField = #"{"id":"F_due","name":"Due date","dataType":"DATE"}"#

    private static func view(_ number: Int, _ name: String, layout: String, column: String? = nil, fields: [String] = []) -> String {
        let group = column.map { #"{"id":"\#($0)","name":"x","dataType":"SINGLE_SELECT"}"# } ?? ""
        let visible = fields.map { #"{"id":"\#($0)","name":"x","dataType":"TEXT"}"# }.joined(separator: ",")
        return #"{"id":"V_\#(number)","number":\#(number),"name":"\#(name)","layout":"\#(layout)","verticalGroupByFields":{"nodes":[\#(group)]},"fields":{"nodes":[\#(visible)]}}"#
    }

    private static func response(canUpdate: Bool = true, fields: [String], views: [String]) -> String {
        #"{"data":{"node":{"viewerCanUpdate":\#(canUpdate),"fields":{"nodes":[\#(fields.joined(separator: ","))]},"views":{"nodes":[\#(views.joined(separator: ","))]}}}}"#
    }

    @Test func readsFieldsWithOptionColoursAndDataTypes() async throws {
        transport.enqueueJSON("/graphql", Self.response(fields: [Self.statusField, Self.dueField, "{}", "null"], views: []))
        let config = try await makeAPI().projectBoardConfig(projectID: "PVT_1")
        #expect(config.fields.map(\.id) == ["F_status", "F_due"], "a node outside the fragments is skipped")
        let status = try #require(config.field(id: "F_status"))
        #expect(status.dataType == "SINGLE_SELECT")
        #expect(status.options == [
            ProjectBoardConfig.Option(id: "O_back", name: "Backlog", color: "GRAY"),
            ProjectBoardConfig.Option(id: "O_ready", name: "Ready", color: "BLUE"),
            ProjectBoardConfig.Option(id: "O_done", name: "Done", color: "GREEN"),
        ])
        #expect(config.field(id: "F_due")?.dataType == "DATE" && config.field(id: "F_due")?.options.isEmpty == true)
        let body = try #require(transport.requests.last?.bodyString)
        #expect(body.contains(#""id":"PVT_1""#))
    }

    @Test func readsOpenIterationsAsOptions() async throws {
        transport.enqueueJSON("/graphql", Self.response(fields: [Self.sprintField], views: []))
        let sprint = try #require(try await makeAPI().projectBoardConfig(projectID: "PVT_1").fields.first)
        #expect(sprint.dataType == "ITERATION")
        #expect(sprint.options == [ProjectBoardConfig.Option(id: "IT_5", name: "Sprint 5"), ProjectBoardConfig.Option(id: "IT_6", name: "Sprint 6")],
                "completed iterations are no columns")
    }

    @Test func readsViewsWithLayoutColumnFieldAndVisibleFields() async throws {
        transport.enqueueJSON("/graphql", Self.response(fields: [Self.statusField], views: [
            Self.view(1, "Board", layout: "BOARD_LAYOUT", column: "F_status", fields: ["F_title", "F_due", "F_prio"]),
            Self.view(2, "Roadmap", layout: "ROADMAP_LAYOUT"),
            Self.view(3, "Neu", layout: "SOMETHING_NEW"),
        ]))
        let config = try await makeAPI().projectBoardConfig(projectID: "PVT_1")
        #expect(config.views == [
            ProjectBoardConfig.View(number: 1, name: "Board", layout: "BOARD_LAYOUT", columnFieldID: "F_status", fieldIDs: ["F_title", "F_due", "F_prio"]),
            ProjectBoardConfig.View(number: 2, name: "Roadmap", layout: "ROADMAP_LAYOUT"),
            ProjectBoardConfig.View(number: 3, name: "Neu", layout: "SOMETHING_NEW"),
        ], "an unknown layout stays as text instead of failing the read")
        let query = ProjectsQuery.projectBoardConfig.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for fragment in ["verticalGroupByFields(first: 1)", "views(first: 20)", "fields(first: 50)", "completedIterations", "options { id name color }"] {
            #expect(query.contains(fragment), "the query must ask for \(fragment)")
        }
    }

    @Test func boardView_isTheBoardLayoutWithTheLowestNumber() async throws {
        // GitHub answers in the order of the tabs; the numbers are not sorted, and a table stands in front.
        transport.enqueueJSON("/graphql", Self.response(fields: [], views: [
            Self.view(7, "Tabelle", layout: "TABLE_LAYOUT"),
            Self.view(5, "Zweites Board", layout: "BOARD_LAYOUT", column: "F_prio"),
            Self.view(3, "Erstes Board", layout: "BOARD_LAYOUT", column: "F_status"),
        ]))
        let config = try await makeAPI().projectBoardConfig(projectID: "PVT_1")
        #expect(config.boardView?.number == 3)
        #expect(config.boardView?.columnFieldID == "F_status")
    }

    @Test func boardView_isNilWithoutABoardLayout() async throws {
        transport.enqueueJSON("/graphql", Self.response(fields: [], views: [Self.view(1, "Tabelle", layout: "TABLE_LAYOUT")]))
        #expect(try await makeAPI().projectBoardConfig(projectID: "PVT_1").boardView == nil)
        transport.enqueueJSON("/graphql", Self.response(fields: [], views: []))
        #expect(try await makeAPI().projectBoardConfig(projectID: "PVT_1").boardView == nil)
    }

    @Test func columnFieldID_isNilWhenTheViewHasNone() async throws {
        transport.enqueueJSON("/graphql", Self.response(fields: [], views: [Self.view(1, "Board", layout: "BOARD_LAYOUT")]))
        let view = try #require(try await makeAPI().projectBoardConfig(projectID: "PVT_1").boardView)
        #expect(view.columnFieldID == nil)
        #expect(view.fieldIDs.isEmpty)
    }

    @Test func readsViewerCanUpdate() async throws {
        transport.enqueueJSON("/graphql", Self.response(canUpdate: true, fields: [], views: []))
        transport.enqueueJSON("/graphql", Self.response(canUpdate: false, fields: [], views: []))
        #expect(try await makeAPI().projectBoardConfig(projectID: "PVT_1").canWrite)
        #expect(try await makeAPI().projectBoardConfig(projectID: "PVT_2").canWrite == false)
    }

    @Test func missingNodeThrowsDecoding() async throws {
        transport.enqueueJSON("/graphql", #"{"data":{"node":null}}"#)
        await #expect(throws: GitHubAPIError.self) { try await makeAPI().projectBoardConfig(projectID: "PVT_gone") }
    }

    @Test func networkErrorIsNetwork() async throws {
        transport.enqueue("/graphql", .failure(.notConnectedToInternet))
        do {
            _ = try await makeAPI().projectBoardConfig(projectID: "PVT_1")
            Issue.record("expected a network error")
        } catch let error as GitHubAPIError {
            if case .network = error {} else { Issue.record("expected .network, got \(error)") }
        }
    }
}
