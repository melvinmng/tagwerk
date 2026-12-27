import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct ExperimentStoreTests {
    final class Clock { var now = testNow() }
    let clock = Clock()
    let calendar = testCalendar()
    let container: ModelContainer
    let store: ExperimentStore
    let start: PlanDay

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let clock = self.clock
        start = PlanDay(date: clock.now, calendar: calendar)
        clock.now = start.date(wallMinutes: 450, calendar: calendar)
        store = ExperimentStore(container: container, now: { clock.now }, calendar: calendar)
    }

    private func plan(_ kind: ExperimentKind = .buffer) -> ExperimentPlan {
        ExperimentPlan(kind: kind, question: "Private question", a: "First", b: "Second",
                       eligibility: "Same class", metric: "Private rating", low: "Low", high: "High",
                       start: start, weeks: 4, weekdays: [start.weekday(in: calendar)])
    }

    @Test func oneExperimentAtATimePersistsItsDrawAndNeverMovesAReleasedDay() throws {
        let id = try store.start(plan()) { true }
        #expect(store.buffer(on: start) == 960..<990)
        #expect(throws: ExperimentStore.Failure.alreadyRunning) { try store.start(plan(.custom)) }
        try store.toggleRelease(id: id, on: start)
        try store.record(.rating(4), id: id, on: start, conflict: true)
        clock.now.addTimeInterval(60)
        try store.record(.actual(.b), id: id, on: start)
        try store.record(.context(.timePressure), id: id, on: start)
        let reopened = ExperimentStore(container: container, now: { self.clock.now }, calendar: calendar)
        #expect(reopened.active == store.active)
        let entry = try #require(reopened.active?.entry(on: start))
        #expect(entry.arm == .a && entry.released)
        #expect(entry.hadConflict == true)
        #expect(entry.firstEntry != entry.lastEdit)
        #expect(entry.rating == 4 && entry.actual == .b && entry.context == .timePressure)
        #expect(reopened.buffer(on: start) == nil)
        #expect(reopened.buffer(on: start.adding(days: 7, calendar: calendar)) == nil)
        #expect(reopened.buffer(on: start.adding(days: 14, calendar: calendar)) == 960..<990)
        try reopened.toggleRelease(id: id, on: start)
        #expect(reopened.buffer(on: start) == 960..<990)
        try reopened.record(.omit(.skipped), id: id, on: start)
        #expect(reopened.buffer(on: start) == nil)
        #expect(reopened.active?.rated == 0)
        try reopened.record(.restore, id: id, on: start)
        #expect(reopened.buffer(on: start) == 960..<990)
    }

    @Test func stoppingPreservesAnswersAndDeletingOnlyRemovesThatExperiment() throws {
        let id = try store.start(plan()) { true }
        let future = start.adding(days: 14, calendar: calendar)
        #expect(throws: ExperimentStore.Failure.unavailable) { try store.record(.rating(1), id: id, on: future) }
        try store.record(.rating(3), id: id, on: start)
        try store.stop(id)
        try store.conclude(id, with: .undecided)
        #expect(store.active == nil)
        #expect(store.buffer(on: future) == nil)
        let second = try store.start(plan(.studyTime)) { true }
        #expect(store.buffer(on: start) == nil)
        store.reload()
        #expect(store.experiment(id)?.details.conclusion == .undecided)
        #expect(store.experiment(id)?.rated == 1)
        #expect(store.experiment(id)?.afterStop(future) == true)
        clock.now = future.date(wallMinutes: 600, calendar: calendar)
        #expect(throws: ExperimentStore.Failure.unavailable) { try store.record(.rating(1), id: id, on: future) }
        try store.delete(id)
        store.reload()
        #expect(store.active?.id == second)
        #expect(store.experiment(id) == nil)
        let context = ModelContext(container)
        #expect(try context.fetchCount(FetchDescriptor<ExperimentRecord>()) == 1)
        let rows = try context.fetch(FetchDescriptor<ExperimentDayRecord>())
        #expect(rows.count == 4 && rows.allSatisfy { $0.experimentID == second })
    }

    @Test func doNotAssignAlreadyElapsedTimesOrReleaseCompletedBreaks() throws {
        let tomorrow = start.adding(days: 1, calendar: calendar)
        clock.now = start.date(wallMinutes: 481, calendar: calendar)
        #expect(store.earliestStart(for: plan(.studyTime)) == tomorrow)
        #expect(throws: ExperimentStore.Failure.invalidPlan) { try store.start(plan(.studyTime)) }
        #expect(store.earliestStart(for: plan(.focusLength)) == start)
        let id = try store.start(plan()) { true }
        clock.now = start.date(wallMinutes: 989, calendar: calendar)
        #expect(store.canToggleRelease(id: id, on: start))
        clock.now.addTimeInterval(60)
        #expect(!store.canToggleRelease(id: id, on: start))
        #expect(throws: ExperimentStore.Failure.unavailable) { try store.toggleRelease(id: id, on: start) }
        #expect(store.active?.entry(on: start)?.released == false)
        #expect(store.earliestStart(for: plan()) == tomorrow)
        #expect(store.earliestStart(for: plan(.custom)) == start)
    }

    @Test func lastEveningStaysOpenUntilTheRoutineDayChanges() throws {
        let id = try store.start(plan(.focusLength)) { true }
        let last = try #require(store.active?.end)
        let next = last.adding(days: 1, calendar: calendar)
        clock.now = next.date(wallMinutes: 239, calendar: calendar)
        #expect(store.active?.id == id)
        try store.record(.rating(2), id: id, on: last)
        clock.now.addTimeInterval(60)
        #expect(store.active == nil)
        try store.record(.rating(4), id: id, on: last)
        #expect(store.experiment(id)?.entry(on: last)?.rating == 4)
        #expect(store.experiment(id)?.rated == 1)
    }

    @Test func invalidPlansNeverCreatePartialRecords() throws {
        var invalid = plan(.custom)
        invalid.a = " second "
        #expect(throws: ExperimentStore.Failure.invalidPlan) { try store.start(invalid) }
        invalid.a = "   "
        #expect(throws: ExperimentStore.Failure.invalidPlan) { try store.start(invalid) }
        invalid = plan()
        invalid.lectureEnd = 1411
        #expect(throws: ExperimentStore.Failure.invalidPlan) { try store.start(invalid) }
        #expect(try container.mainContext.fetchCount(FetchDescriptor<ExperimentRecord>()) == 0)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<ExperimentDayRecord>()) == 0)
    }

    @Test func evenPrivateBackupsExcludeQuestionsAndObservations() throws {
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        let id = try store.start(plan(.custom))
        try store.record(.rating(5), id: id, on: start)
        let snapshot = BackupEntities(collecting: context, settings: settings, includePrivate: true, attachments: nil)
        let data = try JSONEncoder().encode(snapshot)
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("Private question"))
        #expect(!json.contains(id.uuidString))
        #expect(BackupEntities.modelNames.isDisjoint(with: ["ExperimentRecord", "ExperimentDayRecord"]))
    }
}
