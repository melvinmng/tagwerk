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

    @Test func removalMessageUsesSavedDatesAndShowsTheDayRemovedWithAPersonalTask() throws {
        let start = PlanDay(year: 2026, month: 12, day: 30)
        let due = PlanDay(year: 2027, month: 1, day: 4)
        let assigned = PlanDay(year: 2027, month: 1, day: 2)
        let plan = try #require(PersonalIssuePlan(start: start, due: due))
        let removal = PersonalDatesSheet.Removal(plan: plan, needsProject: true, assignedDay: assigned)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Pacific/Auckland"))
        let locale = Locale(identifier: "en_US")
        let message = removal.message(calendar: calendar, locale: locale)

        #expect(removal.dayToRemove == assigned)
        #expect(message.contains("12/30/2026"))
        #expect(message.contains("01/04/2027"))
        #expect(message.contains("01/02/2027"))
        #expect(removal != PersonalDatesSheet.Removal(plan: plan, needsProject: true, assignedDay: nil))
    }

    @Test func removalMessageShowsOnlyThePersonalDueDateForAProjectTask() throws {
        let assigned = PlanDay(year: 2027, month: 1, day: 2)
        let due = PlanDay(year: 2027, month: 2, day: 3)
        let plan = try #require(PersonalIssuePlan(start: nil, due: due))
        let removal = PersonalDatesSheet.Removal(plan: plan, needsProject: false, assignedDay: assigned)
        let calendar = Calendar(identifier: .gregorian)
        let locale = Locale(identifier: "de_DE")
        let message = removal.message(calendar: calendar, locale: locale)

        #expect(removal.dayToRemove == nil)
        #expect(message.split(separator: "\n").count == 3)
        #expect(message.contains("03.02.2027"))
        #expect(!message.contains(DateText.numericDate(assigned, calendar: calendar, locale: locale)))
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
