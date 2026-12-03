import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct SwiftDataProjectProgressCacheTests {
    let container: ModelContainer
    let cache: SwiftDataProjectProgressCache

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        cache = SwiftDataProjectProgressCache(context: container.mainContext)
    }

    private func load(_ id: String, at seconds: TimeInterval = 1_000) -> ProjectFactsLoad {
        ProjectFactsLoad(
            facts: [ProjectItemFact(id: id, title: "Issue \(id)", number: 7, createdAt: Date(timeIntervalSince1970: 10), state: .completed,
                                    due: DueDate(year: 2026, month: 12, day: 4, hour: 9, minute: 30), status: "Done", assignees: ["octo"],
                                    taskKey: "github:\(id)", estimateMinutes: 60)],
            isTruncated: true, fetchedAt: Date(timeIntervalSince1970: seconds))
    }

    @Test func storesAndLoadsOneProject() {
        #expect(cache.load(key: "gitHubProject:PVT_1") == nil)
        cache.store(load("I_1"), key: "gitHubProject:PVT_1")
        #expect(cache.load(key: "gitHubProject:PVT_1") == load("I_1"))
        #expect(cache.load(key: "gitHubProject:PVT_2") == nil)
    }

    @Test func storeReplacesTheEarlierEntry() throws {
        cache.store(load("I_1", at: 1), key: "gitHubProject:PVT_1")
        cache.store(load("I_2", at: 2), key: "gitHubProject:PVT_1")
        #expect(cache.load(key: "gitHubProject:PVT_1") == load("I_2", at: 2))
        #expect(try container.mainContext.fetchCount(FetchDescriptor<CachedProjectProgress>()) == 1)
    }

    @Test func undecodablePayloadCountsAsMissing() throws {
        container.mainContext.insert(CachedProjectProgress(key: "gitHubProject:PVT_1", payload: Data("{\"no\":1}".utf8), fetchedAt: .now))
        try container.mainContext.save()
        #expect(cache.load(key: "gitHubProject:PVT_1") == nil)
        cache.store(load("I_1"), key: "gitHubProject:PVT_1")
        #expect(cache.load(key: "gitHubProject:PVT_1") == load("I_1"), "the next store overwrites the unreadable record")
    }

    @Test func removeAndClear() {
        cache.store(load("I_1"), key: "gitHubProject:PVT_1")
        cache.store(load("I_2"), key: "gitHubRepository:beispiel/app")
        cache.remove(key: "gitHubProject:PVT_1")
        #expect(cache.load(key: "gitHubProject:PVT_1") == nil)
        #expect(cache.load(key: "gitHubRepository:beispiel/app") != nil)
        cache.clear()
        #expect(cache.keys().isEmpty)
    }

    @Test func keysListsStoredProjects() {
        cache.store(load("I_1"), key: "gitHubProject:PVT_1")
        cache.store(load("I_2"), key: "gitHubRepository:beispiel/app")
        #expect(cache.keys() == ["gitHubProject:PVT_1", "gitHubRepository:beispiel/app"])
    }
}
