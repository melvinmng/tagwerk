import Testing
import TagwerkCore
@testable import Tagwerk

struct ProjectOverviewFilterTests {
    private let repository = ProjectProgressReference(kind: .gitHubRepository, id: "org/mobile", title: "Büro Toolkit")
    private let jira = ProjectProgressReference(kind: .jira, id: "jira-board-1", title: "Büro Backlog")
    private let project = ProjectProgressReference(kind: .gitHubProject, id: "PVT_1", title: "Büro Roadmap")
    private let reminders = ProjectProgressReference(kind: .remindersList, id: "list-1", title: "Büroaufgaben")
    private let local = ProjectProgressReference.local(title: "Lokal")

    private var catalog: ProjectCatalog {
        ProjectCatalog(references: [repository, local, jira, project, reminders], gitHubConnected: true, jiraConnected: true)
    }

    @Test func searchMatchesDisplayedNamesAcrossSourcesInCatalogOrder() {
        let filter = ProjectOverviewFilter(source: .all, service: nil, searchText: "  BURO\n")
        #expect(filter.matchingReferences(in: catalog) == [repository, jira, project, reminders])

        let localFilter = ProjectOverviewFilter(source: .all, service: nil, searchText: "lok")
        #expect(localFilter.matchingReferences(in: catalog) == [local])
    }

    @Test func searchRespectsTheSourceAndServiceFilters() {
        let github = ProjectOverviewFilter(source: .remote, service: .github, searchText: "Büro")
        #expect(github.offersServicePicker(in: catalog))
        #expect(github.matchingReferences(in: catalog) == [repository, project])

        let jiraOnly = ProjectOverviewFilter(source: .remote, service: .jira, searchText: "Büro")
        #expect(jiraOnly.matchingReferences(in: catalog) == [jira])

        let lists = ProjectOverviewFilter(source: .reminders, service: .jira, searchText: "Büro")
        #expect(!lists.offersServicePicker(in: catalog))
        #expect(lists.matchingReferences(in: catalog) == [reminders])
    }

    @Test func hiddenServicePickerDoesNotExcludeTheRemainingService() {
        let githubOnly = ProjectCatalog(references: [repository, project], gitHubConnected: true)
        let filter = ProjectOverviewFilter(source: .remote, service: .jira, searchText: "Toolkit")
        #expect(!filter.offersServicePicker(in: githubOnly))
        #expect(filter.matchingReferences(in: githubOnly) == [repository])
    }

    @Test func repositoryNameIsSearchableAlongsideItsTitleButOpaqueIdentifiersAreNot() {
        for query in ["org/mobile", "Mobile   Büro", "toolkit ORG"] {
            let search = ProjectOverviewFilter(source: .remote, service: nil, searchText: query)
            #expect(search.matchingReferences(in: catalog) == [repository])
        }
        for query in ["PVT_1", "list-1", "jira-board-1", "mobile roadmap"] {
            let search = ProjectOverviewFilter(source: .all, service: nil, searchText: query)
            #expect(search.matchingReferences(in: catalog).isEmpty)
        }
    }

    @Test func clearingTheSearchRestoresTheSelectedSource() {
        for query in ["", " \n\t "] {
            let cleared = ProjectOverviewFilter(source: .remote, service: nil, searchText: query)
            #expect(cleared.query.isEmpty)
            #expect(cleared.matchingReferences(in: catalog) == [repository, jira, project])
        }
    }
}
