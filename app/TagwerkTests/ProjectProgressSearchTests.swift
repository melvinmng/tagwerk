import Testing
import TagwerkCore
@testable import Tagwerk

struct ProjectProgressSearchTests {
    @Test func matchesTitleWordsRegardlessOfCaseAccentsAndOrder() {
        let reference = ProjectProgressReference(kind: .remindersList, id: "list-931", title: "Küche & Straße")
        let search = ProjectProgressSearch("  STRASSE  kuche\n")

        #expect(search.matches(reference))
        #expect(!ProjectProgressSearch("Küche Bad").matches(reference))
    }

    @Test func matchesRepositoryPathAndVisibleJiraKey() {
        let repository = ProjectProgressReference(kind: .gitHubRepository, id: "beispiel/app", title: "Startseite")
        let jira = ProjectProgressReference(kind: .jira, id: "cloud:project:931", title: "WEB · Startseite")

        #expect(ProjectProgressSearch("beispiel/app").matches(repository))
        #expect(ProjectProgressSearch("beispiel Startseite").matches(repository))
        #expect(ProjectProgressSearch("web").matches(jira))
        #expect(!ProjectProgressSearch("cloud").matches(jira))
    }

    @Test func treatsWhitespaceAsEmptyAndIgnoresOpaqueIdentifiers() {
        let project = ProjectProgressReference(kind: .gitHubProject, id: "PVT_931", title: "Startseite")
        let list = ProjectProgressReference(kind: .remindersList, id: "list-931", title: "Haushalt")
        let empty = ProjectProgressSearch(" \t\n")

        #expect(empty.isEmpty)
        #expect(empty.matches(project) && empty.matches(list))
        #expect(!ProjectProgressSearch("931").matches(project))
        #expect(!ProjectProgressSearch("931").matches(list))
    }
}
