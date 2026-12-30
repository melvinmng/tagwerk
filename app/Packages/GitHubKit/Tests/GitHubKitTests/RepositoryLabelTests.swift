import Foundation
import Testing
import TagwerkCore
@testable import GitHubKit

@Suite struct RepositoryLabelSearchTests {
    private static let searchCases: [(String, [Int])] = [
        ("  \tCRASH\n", [4]),
        ("dashboard", [2, 4]),
        ("gOoD fIrSt", [9]),
        ("missing", []),
        ("", [2, 4, 9]),
        (" \t\n", [2, 4, 9])
    ]

    @Test(arguments: RepositoryLabelSearchTests.searchCases)
    func filtersLoadedLabels(query: String, expectedIDs: [Int]) throws {
        let labels = try JSONDecoder().decode([RepositoryLabel].self, from: Data("""
            [
              {"id":2,"name":"Dashboard","color":"0075ca","description":""},
              {"id":4,"name":"bug","color":"d73a4a","description":"Crash on the dashboard"},
              {"id":9,"name":"Good First Issue","color":"7057ff"}
            ]
            """.utf8))

        #expect(RepositoryLabel.filtered(labels, matching: query).map(\.id) == expectedIDs)
    }
}

extension GitHubRepoReadTests {
    private func label(_ name: String = "bug") throws -> RepositoryLabel {
        try JSONDecoder().decode(RepositoryLabel.self, from: Data(#"{"id":7,"name":"\#(name)","color":"ffcc00"}"#.utf8))
    }

    @Test func catalogPaginatesAndDecodesDescriptions() async throws {
        let path = "/repos/example/mobile/labels"
        let first = (1...100).map { #"{"id":\#($0),"name":"L\#($0)","color":"ffeebb"}"# }
        transport.enqueueJSON(path, "[" + first.joined(separator: ",") + "]")
        transport.enqueueJSON(path, #"[{"id":101,"name":"bug","color":"ee1122","description":"Fix"}]"#)
        let labels = try await makeAPI().repositoryLabels("example/mobile")
        #expect(labels.count == 101)
        #expect(labels.last?.description == "Fix")
        #expect(transport.requests.last?.url?.query?.contains("page=2") == true)
        #expect(transport.requests.allSatisfy { $0.httpMethod == "GET" })
    }

    @Test func editingALabelOnOneIssueDoesNotReplaceOtherLabelsOrDeleteTheRepositoryLabel() async throws {
        let api = makeAPI()
        let path = "/repos/example/mobile/issues/4/labels"
        transport.enqueueJSON(path, "[]")
        transport.enqueueJSON(path, "[]")
        let name = "web/ui #1"
        try await api.setIssueLabel(label(name), repository: "example/mobile", number: 4, selected: true)
        try await api.setIssueLabel(label(name), repository: "example/mobile", number: 4, selected: false)
        #expect(transport.requests.map(\.httpMethod) == ["POST", "DELETE"])
        let body = try #require(transport.requests.first?.httpBody)
        #expect(try JSONDecoder().decode([String: [String]].self, from: body) == ["labels": [name]])
        #expect(transport.requests.last?.url?.absoluteString.hasSuffix("/issues/4/labels/web%2Fui%20%231") == true)
    }

    @Test func issueCreationAndRepositoryManagementHaveDistinctRoutes() async throws {
        let api = makeAPI()
        let path = "/repos/example/mobile"
        transport.enqueueJSON(path + "/issues", #"{"node_id":"I_1"}"#)
        _ = try await GitHubWriter(api: api).createIssue(repository: "example/mobile", title: "Test", body: nil,
                                                         assignees: [], labels: ["bug"])
        let body = try #require(transport.requests.first?.httpBody)
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(object["labels"] as? [String] == ["bug"])
        transport.enqueueJSON(path + "/labels", status: 201, "{}")
        transport.enqueueJSON(path + "/labels/bug", "{}")
        transport.enqueueJSON(path + "/labels/bug", status: 204, "")
        try await api.changeRepositoryLabel(.create(name: "bug", color: "ffcc00", description: "Test"), repository: "example/mobile")
        try await api.changeRepositoryLabel(.recolor(label(), color: "001122"), repository: "example/mobile")
        try await api.changeRepositoryLabel(.delete(label()), repository: "example/mobile")
        #expect(transport.requests.map(\.httpMethod) == ["POST", "POST", "PATCH", "DELETE"])
        #expect(transport.requests.last?.url?.path == path + "/labels/bug")
    }

    @Test(arguments: [403, 404, 422])
    func refusedEditsDoNotRetryOrReportSuccess(status: Int) async throws {
        let api = makeAPI()
        transport.enqueueJSON("/repos/example/mobile/labels/bug", status: status, "{}")
        await #expect(throws: GitHubAPIError.http(status)) {
            try await api.changeRepositoryLabel(.delete(label()), repository: "example/mobile")
        }
        #expect(transport.requests.count == 1)
    }

    @Test func readableForegroundAndInvalidInput() {
        #expect(RepositoryLabel.rgb("FFcc00") == 0xffcc00)
        #expect(RepositoryLabel.rgb("#00000") == nil)
        #expect(RepositoryLabel.darkText(on: 0xffcc00))
        #expect(!RepositoryLabel.darkText(on: 0x001122))
    }
}

extension GitHubTaskProviderReadTests {
    @Test func labelCatalogsAreLazyAndNeverCrossRepositoriesOrAccounts() async throws {
        Fixtures.enqueueAssignedIssues(on: transport)
        let source = makeProvider()
        _ = try await source.openTasks()
        #expect(transport.requests.allSatisfy { $0.url?.path.hasSuffix("/labels") != true })
        let session = source.account
        transport.enqueueJSON("/repos/acme/app/labels", #"[{"id":1,"name":"bug","color":"001122"}]"#)
        transport.enqueueJSON("/repos/team/app/labels", #"[{"id":2,"name":"bug","color":"ffcc00"}]"#)
        let first = try await source.repositoryLabels("acme/app", session: session)
        #expect(try await source.repositoryLabels("acme/app", session: session) == first)
        #expect(try await source.repositoryLabels("team/app", session: session).first?.color == "ffcc00")
        #expect(transport.requests(to: "/repos/acme/app/labels").count == 1)
        source.forgetAccount()
        #expect(source.labelCatalogs.isEmpty)
        await #expect(throws: CancellationError.self) {
            _ = try await source.repositoryLabels("acme/app", session: session)
        }
    }
}
