import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct PatternSignalReaderTests {
    private let container: ModelContainer
    private let defaults: UserDefaults
    private let session: SleepSession
    private var context: ModelContext { container.mainContext }
    private let day = PlanDay(year: 2027, month: 1, day: 10)
    private var midnight: Date { day.startDate(in: .tagwerk) }

    init() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        self.container = container
        self.defaults = defaults
        session = SleepSession(history: SleepHistoryStore(context: container.mainContext), defaults: defaults)
    }

    private func reader(sleep: Bool = true, foreign: Bool = false, excluded: Set<String> = [], now: Date? = nil) -> PatternSignalReader {
        PatternSignalReader(context: context, calendar: .tagwerk, sleepSession: sleep ? session : nil,
                            now: now ?? midnight.addingTimeInterval(12 * 3600), countsForeignNutrition: foreign,
                            steps: [day: 0], excludedTaskKeys: { excluded })
    }

    @Test func timeInBedUsesEndDateAndRequiresModule() throws {
        let night = Night(start: midnight.addingTimeInterval(-3600), end: midnight, snores: nil)
        let next = day.adding(days: 1, calendar: .tagwerk).startDate(in: .tagwerk)
        try SleepHistoryStore(context: context).insert([night, Night(start: next.addingTimeInterval(-1200), end: next, snores: 5)])
        let selected: Set<DailySignal> = [.inBedMinutes, .steps]
        let table = try reader().table(window: day...day, selected: selected, period: .day)
        #expect(table.rows[0].values == [.inBedMinutes: 60, .steps: 0])
        #expect(throws: PatternSignalReader.Failure.self) {
            try reader(sleep: false).table(window: day...day, selected: selected, period: .day)
        }
    }

    @Test func pendingHistoryBlocksTimerComparisonButNotOtherPairs() throws {
        let night = Night(start: midnight.addingTimeInterval(-3600), end: midnight, snores: nil)
        try session.history.insert([night])
        for key in [SleepHistoryStore.legacyKey, SleepSession.pendingKey] {
            defaults.set(Data([0]), forKey: key)
            defer { defaults.removeObject(forKey: key) }
            #expect(throws: SleepHistoryStore.Failure.pendingMigration) {
                try reader().table(window: day...day, selected: [.steps, .inBedMinutes], period: .day)
            }
            let other = try reader().table(window: day...day, selected: [.waterMilliliters, .steps], period: .day)
            #expect(other.rows[0].values == [.steps: 0])
        }
    }

    @Test func neighboringTimersAreMergedBeforeFilteringByEndDate() throws {
        let next = day.adding(days: 1, calendar: .tagwerk).startDate(in: .tagwerk)
        try session.history.insert([
            Night(start: midnight.addingTimeInterval(-7200), end: midnight.addingTimeInterval(-600), snores: nil),
            Night(start: midnight.addingTimeInterval(-3600), end: midnight.addingTimeInterval(3600), snores: nil),
            Night(start: next.addingTimeInterval(-7200), end: next.addingTimeInterval(-600), snores: nil),
            Night(start: next.addingTimeInterval(-3600), end: next, snores: nil)
        ])
        let table = try reader(now: next).table(window: day...day, selected: [.inBedMinutes, .steps], period: .day)
        #expect(table.rows[0].values[.inBedMinutes] == 180)
    }

    @Test func onlyManualHabitsCountOnceEvenWithDuplicateChecks() throws {
        for source in [HabitSource.manual, .water, .journal, .bibleStudy] {
            let habit = Habit(name: "Private label", symbol: "checkmark", order: 0, source: source, start: day)
            context.insert(HabitRecord(habit, createdAt: midnight))
            for _ in 0..<2 { context.insert(HabitCheckRecord(habitID: habit.id, day: day, checkedAt: midnight)) }
        }
        try context.save()
        let next = day.adding(days: 1, calendar: .tagwerk)
        let table = try reader().table(window: day...next, selected: [.manualHabitCount, .waterMilliliters], period: .day)
        #expect(table.rows[0].values == [.manualHabitCount: 1])
        #expect(table.rows[1].values.isEmpty)
        #expect(!String(decoding: table.csv(), as: UTF8.self).contains("Private label"))
    }

    @Test func nutritionHonorsForeignSettingAndDoesNotInventMeals() throws {
        IntakeStore(context: context).addDrink(DrinkValue(id: UUID(), date: midnight, milliliters: 300))
        let reading = DayHealth(day: day, activeKcal: 125, creditPercent: 50,
                                foreign: ForeignIntake(kcal: 750, waterMilliliters: 250))
        DayHealthStore(context: context).record(reading, isToday: true)
        let selected: Set<DailySignal> = [.waterMilliliters, .eatenKcal]
        let own = try reader().table(window: day...day, selected: selected, period: .day)
        let both = try reader(foreign: true).table(window: day...day, selected: selected, period: .day)
        #expect(own.rows[0].values == [.waterMilliliters: 300])
        #expect(both.rows[0].values == [.waterMilliliters: 550, .eatenKcal: 750])
    }

    @Test func focusClipsPausesAndRejectsDiscardedAndUnverifiedSessions() throws {
        let start = midnight.addingTimeInterval(-300)
        let pause = DateInterval(start: midnight, duration: 120)
        let state = FocusTimerState(start: start, settings: FocusTimerSettings(), pauses: [pause],
                                    endedAt: midnight.addingTimeInterval(600))
        for index in 0..<3 {
            let session = FocusSessionRecord(taskKey: index == 2 ? "github:private" : nil,
                                             blockEventID: nil, title: "Hidden", state: state)
            session.outcome = index == 1 ? .discarded : .completed
            context.insert(session)
        }
        try context.save()
        let table = try reader().table(window: day...day, selected: [.focusMinutes, .steps], period: .day)
        #expect(table.rows[0].values == [.focusMinutes: 8, .steps: 0])
    }

    @Test func onlyEligibleLocalCompletionsWithSurvivingRatingsContribute() throws {
        var excluded = Set<String>()
        for index in 0..<4 {
            let task = LocalTask(title: "Hidden", createdAt: midnight)
            task.isCompleted = true
            task.completedAt = midnight.addingTimeInterval(60)
            context.insert(task)
            let key = TaskID(source: .local, rawValue: task.id.uuidString).key
            if index == 3 { excluded.insert(key) }
            context.insert(TaskLoadRecord(taskKey: key, level: index == 0 ? .low : .high,
                                          source: index == 1 ? .ai : .manual,
                                          updatedAt: midnight.addingTimeInterval(index == 2 ? 90 : 0)))
            context.insert(EffortSampleRecord(taskKey: key, source: .local, labels: ["Hidden"], estimateMinutes: 30,
                                              actualMinutes: index == 3 ? 100 : 10 + index, method: .focus,
                                              completedAt: midnight.addingTimeInterval(60)))
        }
        try context.save()
        let table = try reader(excluded: excluded).table(window: day...day, selected: [.highLoadShare, .estimationErrorMinutes],
                                                       period: .day)
        #expect(table.rows[0].values == [.highLoadShare: 0, .estimationErrorMinutes: -19])
        #expect(!String(decoding: try table.json(), as: UTF8.self).contains("Hidden"))
    }

    @Test func cancellationLinksBlockTaskSignalsEvenWhenTheTitleChanges() throws {
        let task = LocalTask(title: "Changed", createdAt: midnight)
        let key = TaskID(source: .local, rawValue: task.id.uuidString).key
        context.insert(task)
        let item = FinanceRecurringRecord(title: "Hidden", direction: .expense, amountCents: 500, createdAt: midnight)
        item.cancelTaskKey = key
        context.insert(item)
        context.insert(EffortSampleRecord(taskKey: key, source: .local, labels: [], estimateMinutes: 5,
                                          actualMinutes: 23, method: .focus, completedAt: midnight))
        try context.save()
        let excluded = try FinanceStore(context: context).cancellationTaskKeysToExclude()
        #expect(excluded == [key])
        let table = try reader(excluded: excluded).table(window: day...day, selected: [.steps, .estimationErrorMinutes],
                                                       period: .day)
        #expect(table.rows[0].values == [.steps: 0])
    }

    @Test func draftUsesPairWithoutCreatingAStoredExperiment() throws {
        let request = PatternRequest(first: .waterMilliliters, second: .steps, period: .week, window: day...day, threshold: 1500)
        let draft = request.draft(start: day, calendar: .tagwerk)
        #expect(draft.kind == .custom)
        #expect(draft.isValid)
        #expect(draft.question.contains(request.first.patternTitle))
        #expect(draft.metric.contains(request.second.patternTitle))
        #expect(try context.fetchCount(FetchDescriptor<ExperimentRecord>()) == 0)
    }
}
