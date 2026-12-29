import Foundation
import GitHubKit
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct RemoteContactDirectoryTests {
    private typealias Request = GitHubContactLookup.Request
    private let github = FakeGitHubDirectory()
    private let lookup = GitHubContactLookup()
    private let repository = "beispiel/app"

    @Test func catalogFailureCanBeRetriedWithoutLosingTheFilter() async {
        let first = Request(github, target: .repositories, attempt: 0)
        let query = "APP"
        await lookup.load(first, from: github)
        #expect(lookup.results(for: first, matching: query) == .failed)

        github.storedCatalog = GitHubCatalog(repositories: [repository, "beispiel/web"], projects: [], fetchedAt: .now)
        let retry = Request(github, target: .repositories, attempt: 1)
        #expect(lookup.results(for: retry, matching: query) == .loading)
        await lookup.load(retry, from: github)
        #expect(lookup.results(for: retry, matching: query) == .repositories([repository]))
        #expect(lookup.results(for: retry, matching: "missing") == .repositories([]))
    }

    @Test func peopleRetryUsesTheSameRepositoryAndFiltersTheLatestSearchLocally() async {
        let first = Request(github, target: .people(repository), attempt: 0)
        let query = " Lea "
        await lookup.load(first, from: github)
        #expect(lookup.results(for: first, matching: query) == .failed)

        github.assignable[repository] = ["octo", "lea", "LEA", "kim"]
        let retry = Request(github, target: .people(repository), attempt: 1)
        await lookup.load(retry, from: github)
        #expect(lookup.results(for: retry, matching: query) == .people([.init(id: "lea", source: .github, name: "@lea")]))
        #expect(lookup.results(for: retry, matching: "kim") == .people([.init(id: "kim", source: .github, name: "@kim")]))
        #expect(lookup.results(for: retry, matching: "octo") == .people([]))
        #expect(github.assignableRequests == [repository, repository])
    }

    @Test func successfulEmptyResponsesAreNotFailures() async {
        github.storedCatalog = GitHubCatalog(repositories: [], projects: [], fetchedAt: .now)
        let catalog = Request(github, target: .repositories, attempt: 0)
        await lookup.load(catalog, from: github)
        #expect(lookup.results(for: catalog, matching: "") == .repositories([]))

        github.assignable[repository] = []
        let people = Request(github, target: .people(repository), attempt: 0)
        await lookup.load(people, from: github)
        #expect(lookup.results(for: people, matching: "") == .people([]))
    }

    @Test func lateCatalogFailureCannotReplaceANewerSuccess() async {
        let gate = Gate()
        github.responseGate = gate
        let first = Request(github, target: .repositories, attempt: 0)
        let delayed = Task { await lookup.load(first, from: github) }
        await gate.waitUntilEntered()
        github.responseGate = nil
        github.storedCatalog = FakeGitHubDirectory.single().storedCatalog
        let retry = Request(github, target: .repositories, attempt: 1)
        await lookup.load(retry, from: github)
        gate.open()
        await delayed.value
        #expect(lookup.results(for: retry, matching: "") == .repositories([repository]))
    }

    @Test func cancelledPeopleResponseIsIgnoredEvenIfTheProviderReturnsData() async {
        let gate = Gate()
        github.responseGate = gate
        github.assignable[repository] = ["lea"]
        let request = Request(github, target: .people(repository), attempt: 0)
        let delayed = Task { await lookup.load(request, from: github) }
        await gate.waitUntilEntered()
        delayed.cancel()
        gate.open()
        await delayed.value
        #expect(lookup.results(for: request, matching: "") == .loading)
    }

    @Test func latePeopleCannotMaskAnotherRepositoryFailure() async {
        let gate = Gate()
        github.responseGate = gate
        github.assignable[repository] = ["lea"]
        let first = Request(github, target: .people(repository), attempt: 0)
        let delayed = Task { await lookup.load(first, from: github) }
        await gate.waitUntilEntered()
        github.responseGate = nil
        let current = Request(github, target: .people("beispiel/web"), attempt: 0)
        await lookup.load(current, from: github)
        gate.open()
        await delayed.value
        #expect(lookup.results(for: current, matching: "lea") == .failed)
    }

    @Test func switchingRepositoryProviderOrViewerImmediatelyHidesOldPeople() async {
        github.assignable[repository] = ["lea"]
        let original = Request(github, target: .people(repository), attempt: 0)
        await lookup.load(original, from: github)
        let otherRepository = Request(github, target: .people("beispiel/web"), attempt: 0)
        let otherProvider = Request(FakeGitHubDirectory(), target: .people(repository), attempt: 0)
        github.login = "lea"
        let otherViewer = Request(github, target: .people(repository), attempt: 0)
        for request in [otherRepository, otherProvider, otherViewer] {
            #expect(lookup.results(for: request, matching: "") == .loading)
        }
    }
}
