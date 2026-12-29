import Foundation
import HealthBridge
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct HabitsModelTests {
    final class Clock { var now = testNow() }
    let container: ModelContainer
    let habitStore: HabitStore
    let intake: IntakeStore
    let settings: AppSettings
    let health: FakeHealthStore
    let clock = Clock()
    let calendar = testCalendar()
    var today: PlanDay { PlanDay(year: 2026, month: 11, day: 18) }

    init(access: HealthAccess = .authorized, stepsAccess: StepsAccess = .asked) throws {
        container = try ModelContainerFactory.make(inMemory: true)
        habitStore = HabitStore(context: container.mainContext, now: { testNow() })
        intake = IntakeStore(context: container.mainContext)
        settings = try AppSettings.current(in: container.mainContext)
        settings.goalWaterMilliliters = 2000
        settings.goalStepsPerDay = 8000
        health = FakeHealthStore(access: access, stepsAccess: stepsAccess)
    }

    private func makeModel() -> HabitsModel {
        let clock = self.clock
        return HabitsModel(store: habitStore, intake: intake, health: health, settings: settings, calendar: calendar,
                           now: { clock.now })
    }

    private func day(_ month: Int, _ day: Int) -> PlanDay { PlanDay(year: 2026, month: month, day: day) }

    @discardableResult
    private func addHabit(_ source: HabitSource, name: String = "Gewohnheit") -> Habit {
        let habit = Habit(name: name, symbol: "book", order: habitStore.habits().count, source: source, start: day(11, 1))
        habitStore.save(habit)
        return habit
    }

    @Test func oldStartSurvivesRenameAndPauseAndCanBeChanged() throws {
        let old = today.adding(days: -120, calendar: calendar)
        var habit = Habit(name: "Reading", symbol: "book", order: 0, start: old)
        habitStore.save(habit)
        let model = makeModel()

        let displayedStart = HabitStartDateSelection.initial(existing: habit.start, today: today, calendar: calendar)
        habit.name = "Read daily"
        habit.start = PlanDay(date: displayedStart, calendar: calendar)
        model.save(habit)
        model.setPaused(habit.id, true)
        let saved = try #require(habitStore.habits().first { $0.id == habit.id })
        #expect(saved.name == "Read daily")
        #expect(saved.start == old)
        #expect(saved.pausedSince == today)

        let changed = today.adding(days: -30, calendar: calendar)
        var edited = saved
        edited.start = PlanDay(date: changed.startDate(in: calendar), calendar: calendar)
        model.save(edited)
        #expect(habitStore.habits().first { $0.id == habit.id }?.start == changed)
    }

    @Test func waterHabit_isAutomaticOnceTheGoalIsReached() async throws {
        addHabit(.water)
        intake.addDrink(DrinkValue(id: UUID(), date: testNow().addingTimeInterval(-3600), milliliters: 1000))
        intake.addDrink(DrinkValue(id: UUID(), date: testNow().addingTimeInterval(-1800), milliliters: 1100))
        let model = makeModel()
        await model.reload()
        let row = try #require(model.rows.first)
        #expect(row.isFulfilled && row.isAutomatic)
        #expect(model.todayCounter == HabitCounter(done: 1, total: 1))
    }

    @Test func movementHabit_isFulfilledByAWorkoutOrTheStepGoal() async throws {
        addHabit(.movement)
        let model = makeModel()
        await model.reload()
        #expect(try #require(model.rows.first).isFulfilled == false)
        let sums = [DailySteps(start: day(11, 18).startDate(in: calendar), count: 8200)]
        health.steps = sums
        await model.reload()
        let row = try #require(model.rows.first)
        #expect(row.isFulfilled && row.isAutomatic)
    }

    @Test func sourceOwners_onlyReserveTheExactAutomaticSourceForOtherHabits() {
        let movement = addHabit(.movement, name: "Bewegung")
        let manual = addHabit(.manual)
        let model = makeModel()
        let owners = model.sourceOwners(excluding: manual.id)
        #expect(owners[.movement]?.id == movement.id)
        #expect(owners[.workout] == nil && owners[.steps] == nil)
        #expect(model.sourceOwners(excluding: nil)[.manual] == nil)
        #expect(model.sourceOwners(excluding: movement.id).isEmpty)
    }

    @Test func migration_formerMovementHabit_becomesTheCombinedSource() {
        let german = addHabit(.workout, name: "Bewegung")
        let english = addHabit(.workout, name: " exercise ")
        let other = addHabit(.workout, name: "Krafttraining")
        let manual = addHabit(.manual, name: "Bewegung")
        _ = makeModel()
        let sources = Dictionary(uniqueKeysWithValues: habitStore.habits().map { ($0.id, $0.source) })
        #expect(sources[german.id] == .movement && sources[english.id] == .movement)
        #expect(sources[other.id] == .workout && sources[manual.id] == .manual)
        #expect(settings.movementSourceMigrated)
    }

    @Test func migration_renamedHabit_staysWorkout() {
        let renamed = addHabit(.workout, name: "Sport nach der Arbeit")
        _ = makeModel()
        #expect(habitStore.habits().first { $0.id == renamed.id }?.source == .workout)
        #expect(settings.movementSourceMigrated)
    }

    @Test func migration_runsOnce() {
        _ = makeModel()
        #expect(settings.movementSourceMigrated)
        // Created after the switch: the user chose the old source on purpose.
        let late = addHabit(.workout, name: "Bewegung")
        let model = makeModel()
        model.migrateMovementSourceIfNeeded()
        #expect(habitStore.habits().first { $0.id == late.id }?.source == .workout)
    }

    @Test func row_states_coverAllFour() async throws {
        let manual = addHabit(.manual, name: "Lesen")
        let water = addHabit(.water, name: "Wasser")
        let steps = addHabit(.steps, name: "Schritte")
        let journal = addHabit(.journal, name: "Tagebuch")
        intake.addDrink(DrinkValue(id: UUID(), date: testNow().addingTimeInterval(-3600), milliliters: 2100))
        health.steps = [DailySteps(start: day(11, 18).startDate(in: calendar), count: 5600)]
        let model = makeModel()
        await model.reload()
        func state(_ habit: Habit) throws -> HabitsModel.Row.State { try #require(model.rows.first { $0.id == habit.id }).state }
        // (1) by hand, open  (2) fulfilled by the source  (3) the source is open and ticks by itself, with and without a measure
        #expect(try state(manual) == .manualOpen)
        #expect(try state(water) == .automaticDone)
        #expect(try state(steps) == .automaticPending(progress: 0.7))
        #expect(try state(journal) == .automaticPending(progress: nil))
        // (4) ticked by hand while the source is still open; the check can be removed again.
        await model.toggle(steps.id)
        #expect(try state(steps) == .manualDoneSourcePending)
        #expect(try #require(model.rows.first { $0.id == steps.id }).isFulfilled)
        await model.toggle(steps.id)
        #expect(try state(steps) == .automaticPending(progress: 0.7))
        await model.toggle(manual.id)
        #expect(try state(manual) == .manualDone)
        // Fulfilled by the source wins over a check by hand, and the check of an automatic row is not removed by a tap.
        await model.toggle(water.id)
        #expect(try state(water) == .automaticDone)
        #expect(model.todayCounter == HabitCounter(done: 2, total: 4))
    }

    @Test func row_state_ofANeighbourDay_followsThatDay() async throws {
        let water = addHabit(.water, name: "Wasser")
        intake.addDrink(DrinkValue(id: UUID(), date: testNow().addingTimeInterval(-3600), milliliters: 2100))
        let model = makeModel()
        await model.reload()
        #expect(model.rows(for: day(11, 18)).first?.state == .automaticDone)
        #expect(model.rows(for: day(11, 17)).first { $0.id == water.id }?.state == .automaticPending(progress: 0))
    }

    @Test func workoutHabit_countsOwnAndHealthWorkoutsFromTenMinutes() async throws {
        addHabit(.workout)
        let morning = testNow().addingTimeInterval(-3600)
        intake.addWorkout(WorkoutValue(id: UUID().uuidString, activity: .running, start: morning, minutes: 9, kilocalories: nil,
                                       sourceName: nil, isOwn: true))
        let yesterdayEvening = day(11, 17).startDate(in: calendar).addingTimeInterval(18 * 3600)
        health.foreign = [ForeignWorkout(id: UUID(), activityName: "Laufen", activity: .running, start: yesterdayEvening,
                                         end: yesterdayEvening.addingTimeInterval(42 * 60), kilocalories: nil, sourceName: "Apple Watch")]
        let model = makeModel()
        await model.reload()
        #expect(try #require(model.rows.first).isFulfilled == false)
        await model.reload(day: day(11, 17))
        #expect(try #require(model.rows.first).isFulfilled)
    }

    @Test func stepsHabit_staysOpenWithoutStepAccessAndCanBeCheckedByHand() async throws {
        let notAsked = try HabitsModelTests(stepsAccess: .notAsked)
        notAsked.addHabit(.steps)
        let model = notAsked.makeModel()
        await model.reload()
        #expect(try #require(model.rows.first).isFulfilled == false)
        #expect(notAsked.health.stepsReads.isEmpty)
        await model.toggle(try #require(model.rows.first).id)
        let row = try #require(model.rows.first)
        #expect(row.isFulfilled && !row.isAutomatic)
    }

    @Test func reload_readsHealthAtMostThreeTimesOverNinetyDays() async {
        addHabit(.steps)
        let model = makeModel()
        await model.reload()
        let expected = DateInterval(start: day(8, 21).startDate(in: calendar), end: day(11, 19).startDate(in: calendar))
        #expect(health.foreignReads == [expected])
        #expect(health.stepsReads == [expected])
    }

    @Test func failedHealthRead_keepsLastFactsOfTheSameDay() async throws {
        addHabit(.steps)
        health.steps = [DailySteps(start: today.startDate(in: calendar), count: 9000)]
        let model = makeModel()
        await model.reload()
        #expect(try #require(model.rows.first).isFulfilled)
        health.failStepReads = true
        await model.reload()
        #expect(try #require(model.rows.first).isFulfilled)
        // On the next day the old reading no longer counts.
        clock.now = clock.now.addingTimeInterval(86_400)
        await model.reload()
        #expect(try #require(model.rows.first).isFulfilled == false)
    }

    @Test func toggle_onAutomaticRowOrFutureDay_changesNothing() async throws {
        addHabit(.water)
        intake.addDrink(DrinkValue(id: UUID(), date: testNow(), milliliters: 2500))
        let model = makeModel()
        await model.reload()
        await model.toggle(try #require(model.rows.first).id)
        #expect(habitStore.checks(in: day(11, 1)...day(11, 30)).isEmpty)
        await model.reload(day: day(11, 19))
        #expect(model.day == today)
    }

    @Test func toggle_twice_removesTheManualCheck() async throws {
        let habit = addHabit(.manual)
        let model = makeModel()
        await model.reload()
        await model.toggle(habit.id)
        #expect(try #require(model.rows.first).isFulfilled)
        #expect(model.todayCounter == HabitCounter(done: 1, total: 1))
        await model.toggle(habit.id)
        #expect(try #require(model.rows.first).isFulfilled == false)
        #expect(habitStore.checks(in: day(11, 1)...day(11, 30)).isEmpty)
    }

    @Test func toggle_pastDay_canBeBackfilled() async throws {
        let habit = addHabit(.manual)
        let model = makeModel()
        await model.reload(day: day(11, 16))
        await model.toggle(habit.id)
        #expect(habitStore.checks(in: day(11, 1)...day(11, 30)) == [habit.id: [day(11, 16)]])
    }

    @Test func checkToday_reportsAnExistingManualCheck() async {
        let habit = addHabit(.manual)
        let model = makeModel()
        await model.reload()
        #expect(await model.checkToday(habit.id))
        #expect(await model.checkToday(habit.id) == false)
    }

    @Test func goalChange_changesPastDaysToo() async throws {
        addHabit(.water)
        intake.addDrink(DrinkValue(id: UUID(), date: day(11, 17).startDate(in: calendar).addingTimeInterval(36_000), milliliters: 2100))
        let model = makeModel()
        await model.reload(day: day(11, 17))
        #expect(try #require(model.rows.first).isFulfilled)
        settings.goalWaterMilliliters = 3000
        model.refreshLocal()
        #expect(try #require(model.rows.first).isFulfilled == false)
    }

    @Test func pauseAndResumePreserveManualChecksAndCustomOrder() async {
        let water = addHabit(.water)
        let reading = addHabit(.manual, name: "Reading")
        let model = makeModel()
        let yesterday = day(11, 17)
        model.show(yesterday)
        await model.toggle(reading.id)
        model.show(today)
        await model.toggle(reading.id)
        let order = [reading.id, water.id]
        model.reorder(order)
        #expect(model.todayCounter == HabitCounter(done: 1, total: 2))

        model.setPaused(reading.id, true)
        #expect(model.habits.map(\.id) == order)
        #expect(model.habits.first?.pausedSince == today)
        #expect(model.rows.map(\.id) == [water.id])
        #expect(model.todayCounter == HabitCounter(done: 0, total: 1))
        #expect(habitStore.checks(in: yesterday...today)[reading.id] == Set([yesterday, today]))

        model.setPaused(reading.id, false)
        #expect(model.rows.map(\.id) == order)
        #expect(model.todayCounter == HabitCounter(done: 1, total: 2))
        #expect(habitStore.checks(in: yesterday...today)[reading.id] == Set([yesterday, today]))
    }

    @Test func addAfterAllSuggestions_pauseAndResumeKeepsTheSourceReserved() async throws {
        let model = makeModel()
        model.adopt(model.missingSuggestions)
        let water = try #require(model.habits.first { $0.source == .water })
        let extra = Habit(name: "Dehnen", symbol: "figure.walk", order: model.habits.count, start: today)
        model.save(extra)
        await model.toggle(extra.id)
        #expect(model.rows.last?.id == extra.id)
        #expect(model.todayCounter == HabitCounter(done: 1, total: 11))

        model.setPaused(water.id, true)
        #expect(model.todayCounter == HabitCounter(done: 1, total: 10))
        let owner = try #require(model.sourceOwners(excluding: nil)[.water])
        #expect(owner.id == water.id && owner.pausedSince == today)
        #expect(model.sourceOwners(excluding: water.id)[.water] == nil)

        model.setPaused(water.id, false)
        #expect(model.todayCounter == HabitCounter(done: 1, total: 11))
        #expect(model.rows.filter { $0.habit.source == .water }.map(\.id) == [water.id])
    }

    @Test func onChanged_firesAfterChanges() async {
        let habit = addHabit(.manual)
        let model = makeModel()
        var calls = 0
        model.onChanged = { calls += 1 }
        await model.reload()
        await model.toggle(habit.id)
        #expect(calls >= 1)
    }
}
