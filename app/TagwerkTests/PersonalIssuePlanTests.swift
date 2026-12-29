import Foundation
import GitHubKit
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct PersonalIssuePlanTests {
    @Test func addingPersonalPlansKeepsExistingTasksAndSettings() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "personal-plan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "tagwerk.store")

        func open(_ schema: Schema) throws -> ModelContainer {
            let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            return try ModelContainer(for: schema, configurations: configuration)
        }

        // Isolate the added table. ModelStoreLocationTests covers both full legacy schemas.
        do {
            let schema = Schema(ModelContainerFactory.baseModelTypes + ModelContainerFactory.financeModelTypes
                                + [TaskLoadRecord.self, AppliedDayPlanRecord.self, ExperimentRecord.self, ExperimentDayRecord.self])
            let legacy = try open(schema)
            let settings = AppSettings()
            settings.workdayStartMinutes = 475
            legacy.mainContext.insert(settings)
            legacy.mainContext.insert(LocalTask(title: "Migration sample", createdAt: testNow()))
            try legacy.mainContext.save()
        }

        let plan = try #require(PersonalIssuePlan(start: nil, due: PlanDay(year: 2027, month: 1, day: 1)))
        do {
            let upgraded = try open(ModelContainerFactory.schema)
            let store = SwiftDataPersonalIssuePlans(container: upgraded)
            #expect(try store.plans(viewerID: "viewer").isEmpty)
            try store.set(plan, viewerID: "viewer", issueID: "issue")
        }

        let reopened = try open(ModelContainerFactory.schema)
        let tasks = try reopened.mainContext.fetch(FetchDescriptor<LocalTask>())
        let settings = try reopened.mainContext.fetch(FetchDescriptor<AppSettings>())
        #expect(tasks.map(\.title) == ["Migration sample"])
        #expect(settings.map(\.workdayStartMinutes) == [475])
        let store = SwiftDataPersonalIssuePlans(container: reopened)
        #expect(try store.plans(viewerID: "viewer") == ["issue": plan])
    }

    @Test func metadataPersistsAcrossContextsAndDoesNotCrossAccounts() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = SwiftDataPersonalIssuePlans(container: container)
        let day = PlanDay(year: 2027, month: 1, day: 1)
        let initial = try #require(PersonalIssuePlan(start: day, due: day))
        try store.set(initial, viewerID: "AB", issueID: "C")
        let reopened = SwiftDataPersonalIssuePlans(container: container)
        #expect(try reopened.plans(viewerID: "AB") == ["C": initial])
        #expect(try reopened.plans(viewerID: "A").isEmpty)
        let other = try #require(PersonalIssuePlan(start: nil, due: day))
        try reopened.set(other, viewerID: "A", issueID: "BC")
        try reopened.set(other, viewerID: "AB", issueID: "C")
        #expect(try store.plans(viewerID: "AB") == ["C": other])
        try store.set(nil, viewerID: "AB", issueID: "C")
        #expect(try reopened.plans(viewerID: "AB").isEmpty)
        #expect(try reopened.plans(viewerID: "A") == ["BC": other])
    }
}
