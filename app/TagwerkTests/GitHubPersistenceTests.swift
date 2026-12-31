import Foundation
import GitHubKit
import SecureStore
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct SwiftDataGitHubCacheTests {
    let container: ModelContainer
    let cache: SwiftDataGitHubCache

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        cache = SwiftDataGitHubCache(context: container.mainContext)
    }

    private func record(_ id: String, title: String = "Issue") -> GitHubIssueRecord {
        let project = ProjectInfo(id: "PVT_1", number: 1, title: "App", fields: [ProjectField(id: "F", name: "Due date", options: [:])])
        return GitHubIssueRecord(
            issueID: id, number: 1, repository: "beispiel/app", title: title, body: nil, isOpen: true,
            url: URL(string: "https://github.com/beispiel/app/issues/1")!, updatedAt: Date(timeIntervalSince1970: 10),
            labels: ["bug"], assignees: ["octo"],
            placements: [ProjectPlacement(project: project, itemID: "PVTI", itemUpdatedAt: Date(timeIntervalSince1970: 20),
                                          status: "Ready", priority: .p2, due: DueDate(year: 2026, month: 11, day: 20), estimateMinutes: 60)]
        )
    }

    @Test func confirmedAssignmentUpdatesOnlyOneOfflineIssue() throws {
        let date = testNow()
        cache.store([record("I_1"), record("I_2")], fetchedAt: date)
        #expect(cache.load()?.records == [record("I_1"), record("I_2")])
        var free = record("I_1")
        free.assignees = []
        cache.update(issueID: "I_1", with: free)
        #expect(cache.load()?.records == [free, record("I_2")])
        cache.update(issueID: "I_1", with: nil)
        #expect(cache.load()?.records == [record("I_2")])
        cache.update(issueID: "I_1", with: record("I_1"))
        #expect(cache.load()?.records == [record("I_1"), record("I_2")])
        #expect(cache.load()?.fetchedAt == date)
    }

    @Test func contactLinksSurviveReloadAndCanBeRemoved() throws {
        let settings = try AppSettings.current(in: container.mainContext)
        let id = UUID()
        settings.gitHubContactLinksData = try JSONEncoder().encode(["alex": id])
        #expect(settings.gitHubContactLinks["alex"] == .friend(id))
        settings.gitHubContactLinks["sam"] = .addressBook(identifier: "123", name: "Sam Lee")
        try container.mainContext.save()
        let context = ModelContext(container)
        let reloaded = try AppSettings.current(in: context)
        #expect(reloaded.gitHubContactLinks["alex"] == .friend(id))
        let friends = FriendsStore(context: context)
        let contact = try #require(reloaded.gitHubContactLinks["sam"]?.resolve(in: friends))
        #expect(contact.name == "Sam Lee")
        #expect(contact.id == "contact:123")
        #expect(friends.friends().isEmpty)
        reloaded.gitHubContactLinks["sam"] = nil
        reloaded.gitHubContactLinks["alex"] = nil
        #expect(reloaded.gitHubContactLinks.isEmpty)
    }

    @Test func cache_emptyInitially() {
        #expect(cache.load() == nil)
    }

    @Test func cache_roundTripsRecords() {
        let fetchedAt = Date(timeIntervalSince1970: 1_000)
        cache.store([record("I_1")], fetchedAt: fetchedAt)
        let loaded = cache.load()
        #expect(loaded?.records == [record("I_1")])
        #expect(loaded?.fetchedAt == fetchedAt)
    }

    @Test func cache_replacesPreviousSnapshot() {
        cache.store([record("I_1"), record("I_2")], fetchedAt: Date(timeIntervalSince1970: 1))
        cache.store([record("I_3", title: "Neu")], fetchedAt: Date(timeIntervalSince1970: 2))
        #expect(cache.load()?.records.map(\.issueID) == ["I_3"])
        #expect(cache.load()?.fetchedAt == Date(timeIntervalSince1970: 2))
    }

    @Test func cache_emptySnapshot_isRememberedAsEmpty() {
        cache.store([], fetchedAt: Date(timeIntervalSince1970: 5))
        #expect(cache.load()?.records.isEmpty == true)
        #expect(cache.load()?.fetchedAt == Date(timeIntervalSince1970: 5))
    }
}

struct KeychainCredentialStoreTests {
    let store = KeychainCredentialStore(secureStore: SecureStore(service: "com.melvinmng.tagwerk.tests.\(UUID().uuidString)"))

    @Test func credentials_roundTrip() throws {
        defer { try? store.delete() }
        let credentials = GitHubCredentials(accessToken: "gho_test", refreshToken: "ghr_test",
                                            accessExpiresAt: Date(timeIntervalSince1970: 100), refreshExpiresAt: nil)
        #expect(try store.load() == nil)
        try store.save(credentials)
        #expect(try store.load() == credentials)
        try store.delete()
        #expect(try store.load() == nil)
    }
}

@MainActor
struct AppSettingsGitHubTests {
    @Test func settings_selectedProjectIDs_defaultsToNil() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        #expect(try AppSettings.current(in: container.mainContext).selectedProjectIDs == nil)
    }
}

@MainActor
struct SwiftDataGitHubCacheClearTests {
    @Test func cache_clear_removesSnapshot() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let cache = SwiftDataGitHubCache(context: container.mainContext)
        cache.store([], fetchedAt: Date(timeIntervalSince1970: 1))
        cache.clear()
        #expect(cache.load() == nil)
    }
}


@MainActor
struct SwiftDataCatalogStoreTests {
    @Test func catalog_roundTripsAndReplaces() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = SwiftDataGitHubCatalogStore(context: container.mainContext)
        #expect(store.load() == nil)
        let project = ProjectInfo(id: "PVT_1", number: 1, title: "App", fields: [], repositories: ["beispiel/app"])
        store.store(GitHubCatalog(repositories: ["beispiel/app"], projects: [project], fetchedAt: Date(timeIntervalSince1970: 1)))
        store.store(GitHubCatalog(repositories: ["beispiel/web"], projects: [project], fetchedAt: Date(timeIntervalSince1970: 2)))
        #expect(store.load()?.repositories == ["beispiel/web"])
        #expect(store.load()?.projects.first?.repositories == ["beispiel/app"])
        #expect(try container.mainContext.fetchCount(FetchDescriptor<CachedGitHubCatalog>()) == 1)
    }

    @Test func catalog_roundTripsAssignable() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = SwiftDataGitHubCatalogStore(context: container.mainContext)
        let users = AssignableUsers(logins: ["octo"], fetchedAt: Date(timeIntervalSince1970: 5))
        store.store(GitHubCatalog(repositories: ["beispiel/app"], projects: [], fetchedAt: Date(timeIntervalSince1970: 1),
                                  assignable: ["beispiel/app": users]))
        #expect(store.load()?.assignable["beispiel/app"]?.logins == ["octo"])
        #expect(store.load()?.assignable["beispiel/app"]?.fetchedAt == Date(timeIntervalSince1970: 5))
    }
}

extension AppSettingsGitHubTests {
    @Test func cloudRoundTripPreservesEmptyManualScopeAndInactiveChoices() throws {
        let origin = AppSettings()
        origin.selectedProjectIDs = []
        origin.jiraSelections = ["site": []]
        origin.rememberSelection(["board"], for: "jira:other")
        let preferences = CloudPreferences()
        var rows = try preferences.read(origin)
        let target = AppSettings()
        try preferences.apply(rows, to: target)
        #expect(target.selectedProjectIDs == [] && target.jiraSelections["site"] == [])
        #expect(target.rememberedSelection(for: "jira:other") == ["board"])
        rows["settings/remoteManualSelectionsData"] = nil
        let legacy = AppSettings()
        try preferences.apply(rows, to: legacy)
        #expect(legacy.selectedProjectIDs == [] && legacy.jiraSelections["site"] == [])
        #expect(legacy.remoteManualSelectionsData == nil)
    }

    @Test func automaticAndManualRestoreExplicitEmptyAndHiddenChoicesPerAccount() {
        let settings = AppSettings()
        let first = "github:one"
        let second = "github:two"
        let jira = "jira:one"
        settings.rememberSelection(["hidden", "visible"], for: first)
        settings.rememberSelection([], for: jira)
        var draft = RemoteSelection(active: nil, remembered: settings.rememberedSelection(for: first))
        #expect(draft.mode == .automatic && draft.active == nil)
        draft.mode = .manual
        #expect(draft.active == ["hidden", "visible"])
        draft.manual.remove("visible")
        draft.mode = .automatic
        #expect(draft.active == nil && draft.manual == ["hidden"])
        #expect(settings.rememberedSelection(for: second) == nil)
        #expect(settings.rememberedSelection(for: jira) == [])
        let empty = RemoteSelection(active: [], remembered: settings.rememberedSelection(for: first))
        #expect(empty.mode == .manual && empty.active == [] && empty.manual.isEmpty)
    }
}
