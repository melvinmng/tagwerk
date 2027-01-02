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

    @Test func recordableFindsActiveAndFinishedExperimentDays() throws {
        let thursday = start.adding(days: 1, calendar: calendar)
        let friday = start.adding(days: 2, calendar: calendar)
        let nextWeek = start.adding(days: 7, calendar: calendar)
        var twoDayPlan = plan(.focusLength)
        twoDayPlan.weekdays = [start.weekday(in: calendar), thursday.weekday(in: calendar)]
        let id = try store.start(twoDayPlan) { true }
        let last = try #require(store.active?.end)

        clock.now = thursday.date(wallMinutes: 600, calendar: calendar)
        let todayMatch = try #require(store.recordable(on: thursday))
        #expect(todayMatch.experiment.id == id && todayMatch.entry.day == thursday && todayMatch.entry.arm == .a)
        let yesterdayMatch = try #require(store.recordable(on: start))
        #expect(yesterdayMatch.experiment.id == id && yesterdayMatch.entry.day == start && yesterdayMatch.entry.arm == .a)
        #expect(store.recordable(on: friday) == nil)
        #expect(store.recordable(on: nextWeek) == nil)

        clock.now = friday.date(wallMinutes: 600, calendar: calendar)
        #expect(store.recordable(on: friday) == nil)
        #expect(store.recordable(on: thursday)?.entry.day == thursday)

        let afterEnd = last.adding(days: 1, calendar: calendar)
        clock.now = afterEnd.date(wallMinutes: 600, calendar: calendar)
        #expect(store.active == nil)
        let finishedMatch = try #require(store.recordable(on: last))
        #expect(finishedMatch.experiment.id == id && finishedMatch.entry.day == last && finishedMatch.entry.arm == .b)
        #expect(store.recordable(on: afterEnd) == nil)
        try store.record(.rating(5), id: finishedMatch.experiment.id, on: finishedMatch.entry.day)
        #expect(store.recordable(on: last)?.entry.rating == 5)
    }

    @Test func recordableRespectsStopBoundaryAndPrefersNewerExperiment() throws {
        let thursday = start.adding(days: 1, calendar: calendar)
        let nextWeek = start.adding(days: 7, calendar: calendar)
        var twoDayPlan = plan(.focusLength)
        twoDayPlan.weekdays = [start.weekday(in: calendar), thursday.weekday(in: calendar)]
        let stoppedUnrated = try store.start(twoDayPlan) { true }

        clock.now = thursday.date(wallMinutes: 600, calendar: calendar)
        try store.stop(stoppedUnrated)
        #expect(store.active == nil)
        let priorDay = try #require(store.recordable(on: start))
        #expect(priorDay.experiment.id == stoppedUnrated && priorDay.entry.day == start)
        #expect(store.recordable(on: thursday) == nil)

        clock.now = nextWeek.date(wallMinutes: 600, calendar: calendar)
        #expect(store.recordable(on: nextWeek) == nil)
        #expect(store.recordable(on: start)?.experiment.id == stoppedUnrated)

        var recordedStopPlan = plan(.custom)
        recordedStopPlan.start = nextWeek
        recordedStopPlan.weekdays = [nextWeek.weekday(in: calendar)]
        let stoppedWithEntry = try store.start(recordedStopPlan) { true }
        try store.record(.rating(4), id: stoppedWithEntry, on: nextWeek)
        try store.stop(stoppedWithEntry)
        let editableStopDay = try #require(store.recordable(on: nextWeek))
        #expect(editableStopDay.experiment.id == stoppedWithEntry && editableStopDay.entry.rating == 4)

        clock.now.addTimeInterval(60)
        let newer = try store.start(recordedStopPlan) { false }
        let overlap = try #require(store.recordable(on: nextWeek))
        #expect(overlap.experiment.id == newer && overlap.entry.arm == .b)
        #expect(store.recordable(on: start)?.experiment.id == stoppedUnrated)
    }

    @Test(arguments: [4, 6])
    func previousPlansReopenWithTheirOriginalAssignmentsAndResults(weeks: Int) throws {
        var original = plan(.focusLength)
        original.weeks = weeks
        original.weekdays.insert(start.adding(days: 3, calendar: calendar).weekday(in: calendar))
        let id = try store.start(original) { false }
        try store.record(.rating(2), id: id, on: start)
        let second = start.adding(days: 7, calendar: calendar)
        clock.now = second.date(wallMinutes: 750, calendar: calendar)
        try store.record(.rating(5), id: id, on: second)
        try store.record(.context(.exam), id: id, on: second)
        try store.stop(id)
        try store.conclude(id, with: .tryA)
        let row = try #require(container.mainContext.fetch(FetchDescriptor<ExperimentRecord>()).first)
        #expect(!String(decoding: row.detailsData, as: UTF8.self).contains("drawSeed"))
        let reopened = ExperimentStore(container: container, now: { self.clock.now }, calendar: calendar)
        let saved = try #require(reopened.experiment(id))
        #expect(saved == store.experiment(id))
        #expect(saved.dayCount == weeks * 2)
        #expect(saved.entry(on: start)?.arm == .b)
        #expect(ExperimentComparison(days: saved.days).higherA == 1)
        #expect(ExperimentComparison(days: saved.days, omittingMarked: true).excluded == 1)
        #expect(saved.counts(today: second).stopped == weeks * 2 - 3)
    }

    @Test func focusSuggestionsFollowTheRoutineDayAndRespectOmissionAndStop() throws {
        var focus = plan(.focusLength)
        focus.weeks = 2
        let id = try store.start(focus) { true }
        #expect(store.focusSuggestion == .a)
        let tomorrow = start.adding(days: 1, calendar: calendar)
        clock.now = tomorrow.startDate(in: calendar)
        #expect(store.focusSuggestion == .a)
        clock.now = tomorrow.date(wallMinutes: 240, calendar: calendar)
        #expect(store.focusSuggestion == nil)
        let last = start.adding(days: 7, calendar: calendar)
        clock.now = last.date(wallMinutes: 239, calendar: calendar)
        #expect(store.focusSuggestion == nil)
        clock.now.addTimeInterval(60)
        #expect(store.focusSuggestion == .b)
        try store.record(.omit(.cancelled), id: id, on: last)
        #expect(store.focusSuggestion == nil)
        try store.record(.restore, id: id, on: last)
        #expect(store.focusSuggestion == .b)
        try store.stop(id)
        #expect(store.focusSuggestion == nil)
        focus.start = last
        try store.start(focus) { false }
        #expect(store.focusSuggestion == .b)
        clock.now = last.adding(days: 8, calendar: calendar).date(wallMinutes: 240, calendar: calendar)
        #expect(store.focusSuggestion == nil)
    }

    @Test func futureFocusPlanStartsAtFourAndCannotBeAssignedAfterTheFirstOpportunity() throws {
        var focus = plan(.focusLength)
        focus.weeks = 2
        focus.weekdays = Set(1...7)
        clock.now = start.date(wallMinutes: 900, calendar: calendar)
        #expect(store.earliestStart(for: focus) == start)
        clock.now.addTimeInterval(1)
        #expect(throws: ExperimentStore.Failure.invalidPlan) { try store.start(focus) }
        focus.start = start.adding(days: 1, calendar: calendar)
        let id = try store.start(focus) { true }
        #expect(store.focusSuggestion == nil && store.active == nil)
        #expect(store.openExperiments.map(\.id) == [id] && store.history.isEmpty)
        #expect(throws: ExperimentStore.Failure.alreadyRunning) { try store.start(focus) }
        clock.now = focus.start.date(wallMinutes: 239, calendar: calendar)
        #expect(store.focusSuggestion == nil)
        clock.now.addTimeInterval(60)
        #expect(store.focusSuggestion == .a)
    }

    @Test func sevenWeekdaysIncludeBothEndsAndEvaluateAllPairs() throws {
        var daily = plan(.custom)
        daily.weeks = 2
        daily.weekdays = Set(1...7)
        let id = try store.start(daily) { true }
        #expect(store.focusSuggestion == nil)
        let end = start.adding(days: 13, calendar: calendar)
        #expect(store.active?.end == end)
        clock.now = end.date(wallMinutes: 600, calendar: calendar)
        for offset in 0..<14 {
            let day = start.adding(days: offset, calendar: calendar)
            try store.record(.rating(offset < 7 ? 5 : 2), id: id, on: day)
        }
        store.reload()
        let saved = try #require(store.active)
        #expect(saved.rated == 14)
        #expect(saved.counts(today: end).open == 0)
        #expect(ExperimentComparison(days: saved.days).higherA == 7)
    }

    @Test func longPlanPersistsOnlyEditedPairsAndCountsUntouchedDays() throws {
        var daily = plan(.focusLength)
        daily.weeks = 1_000_000
        daily.weekdays = Set(1...7)
        let id = try store.start(daily)
        let original = try #require(store.active)
        let last = original.end
        let initialArm = try #require(store.focusSuggestion)
        #expect(original.dayCount == 7_000_000)
        #expect(original.days.isEmpty)
        #expect(original.counts(today: start).open == 7_000_000)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<ExperimentDayRecord>()) == 0)
        try store.record(.rating(5), id: id, on: start)
        let second = start.adding(days: 7, calendar: calendar)
        clock.now = second.date(wallMinutes: 600, calendar: calendar)
        #expect(store.focusSuggestion == (initialArm == .a ? ExperimentArm.b : ExperimentArm.a))
        try store.record(.rating(1), id: id, on: second)
        let reopened = ExperimentStore(container: container, now: { self.clock.now }, calendar: calendar)
        let saved = try #require(reopened.active)
        #expect(saved.entry(on: last) == original.entry(on: last))
        #expect(saved.entry(on: start)?.arm == initialArm)
        #expect(saved.days.count == 2)
        #expect(saved.counts(today: second).missing == 6)
        #expect(saved.counts(today: second).open == 6_999_992)
        let results = ExperimentComparison(days: saved.days)
        #expect(results.compared == 1)
        #expect(saved.pairs(in: 0..<14, results: results).first?.complete == true)
        #expect(saved.pairs(in: 3_499_986..<3_500_000, results: results).count == 14)
        try reopened.stop(id)
        let stopped = try #require(reopened.experiment(id))
        #expect(stopped.counts(today: second).stopped == 6_999_992)
        #expect(stopped.counts(today: second).open == 0)
    }

    @Test func invalidPlansNeverCreatePartialRecords() throws {
        var invalid = plan(.custom)
        invalid.a = " second "
        #expect(throws: ExperimentStore.Failure.invalidPlan) { try store.start(invalid) }
        invalid.a = "   "
        #expect(throws: ExperimentStore.Failure.invalidPlan) { try store.start(invalid) }
        invalid = plan()
        for weeks in [0, -2, 1, 3, Int.max - 1, 100_000_000] {
            invalid.weeks = weeks
            #expect(throws: ExperimentStore.Failure.invalidPlan) { try store.start(invalid) }
        }
        invalid = plan()
        for selection: Set<Int> in [[], [0], [1, 8]] {
            invalid.weekdays = selection
            #expect(throws: ExperimentStore.Failure.invalidPlan) { try store.start(invalid) }
        }
        invalid = plan()
        invalid.lectureEnd = 1411
        #expect(throws: ExperimentStore.Failure.invalidPlan) { try store.start(invalid) }
        #expect(try container.mainContext.fetchCount(FetchDescriptor<ExperimentRecord>()) == 0)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<ExperimentDayRecord>()) == 0)
    }

    @Test func plainBackupsWithPrivateNotesExcludeQuestionsAndObservations() throws {
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        let id = try store.start(plan(.custom))
        try store.record(.rating(5), id: id, on: start)
        let snapshot = try BackupEntities(collecting: context, settings: settings, includePrivate: true, attachments: nil)
        let data = try JSONEncoder().encode(snapshot)
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("Private question"))
        #expect(!json.contains(id.uuidString))
        #expect(snapshot.experiments == nil)
        #expect(BackupEntities.modelNames.isSuperset(of: ["ExperimentRecord", "ExperimentDayRecord"]))
    }
}
