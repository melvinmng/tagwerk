import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct RemoteContactRowsFilterTests {
    private let github = RemoteContactAccount(id: "mira", source: .github, name: "@mira")
    private let jira = RemoteContactAccount(id: "jira:private-site:opaque", source: .jira, name: "M. Lang", reference: "APP-42")
    private let free = RemoteContactAccount(id: "jira:private-site:other", source: .jira, name: "M. Lang", reference: "APP-43")
    private let other = RemoteContactAccount(id: "sam", source: .github, name: "@sam")

    private func rows(_ query: String) -> RemoteContactRowsFilter {
        let groups = [
            RemoteContactAccount.Group(id: "hidden-group", name: "Anna Müller",
                link: .addressBook(identifier: "secret-contact", name: "Anna Müller"), accounts: [github, jira]),
            RemoteContactAccount.Group(id: "second", name: "Ben",
                link: .addressBook(identifier: "second", name: "Ben"), accounts: [other])
        ]
        return RemoteContactRowsFilter(accounts: [github, jira, free, other], groups: groups, query: query)
    }

    @Test func personKeepsAllAccountsButAccountTermsMatchOneRow() {
        let person = rows("  ANNA  muller ")
        #expect(person.groups.map(\.accounts) == [[github, jira]])
        #expect(person.available.isEmpty)
        #expect(rows("@MIRA").groups.map(\.accounts) == [[github]])
        #expect(rows("mira").groups.map(\.accounts) == [[github]])
        #expect(rows("Anna · app-42").groups.map(\.accounts) == [[jira]])
        #expect(rows("@mira APP-42").isEmpty)
    }

    @Test func identicalNamesRetainTheirOwnLinkStatusAndReference() {
        let both = rows("lang")
        #expect(both.available == [free])
        #expect(both.groups.map(\.accounts) == [[jira]])
        let onlyFree = rows("APP-43")
        #expect(onlyFree.groups.isEmpty)
        #expect(onlyFree.available == [free])
        #expect(rows("Anna APP-43").isEmpty)
    }

    @Test func hiddenIdentifiersNeverMatchAndClearingRestoresOrder() {
        for term in ["private-site", "opaque", "hidden-group", "secret-contact", "absent"] {
            #expect(rows(term).isEmpty)
        }
        for query in ["", "  \n\t"] {
            let all = rows(query)
            #expect(all.groups.map(\.accounts) == [[github, jira], [other]])
            #expect(all.available == [free])
        }
    }

    @Test func serviceSiteAndViewerChangesExcludeInactiveSavedLinks() throws {
        let url = try #require(URL(string: "https://team.example.invalid"))
        let site = try #require(JiraSite(id: UUID().uuidString, name: "Team", url: url))
        let viewer = JiraAccount(site: site, accountID: "viewer", displayName: "Viewer")
        let key = try #require(RemoteContactAccount.jiraKey(cloud: site.id, accountID: "mira"))
        let foreign = try #require(RemoteContactAccount.jiraKey(cloud: UUID().uuidString, accountID: "mira"))
        let link = RemoteContactLink.addressBook(identifier: "local", name: "Anna")
        let links = ["mira": link, key: link, foreign: link]
        func accounts(github: Bool, login: String? = nil, jira: JiraAccount? = nil) -> [String] {
            RemoteContactAccount.accounts(in: [], links: links, includeGitHub: github,
                                          githubViewer: login, jira: jira).map(\.id)
        }
        #expect(accounts(github: true) == ["mira"])
        #expect(accounts(github: false, jira: viewer) == [key])
        #expect(accounts(github: false).isEmpty)
        let next = JiraAccount(site: site, accountID: "mira", displayName: "Mira")
        #expect(accounts(github: true, login: "MIRA", jira: next).isEmpty)
    }
}
