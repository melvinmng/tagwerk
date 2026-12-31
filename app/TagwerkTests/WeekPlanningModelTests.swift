import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct WeekPlanningModelTests {
    let container: ModelContainer
    let store: IntakeStore
    let settings: AppSettings
    let routines: RoutineStore
    let calendar = testCalendar()
    final class Opened { var days: [PlanDay] = [] }
    let opened = Opened()

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = IntakeStore(context: container.mainContext)
        settings = try AppSettings.current(in: container.mainContext)
        routines = RoutineStore(context: container.mainContext)
    }

    /// Wednesday is the 18th, Sunday the 22nd of November 2026.
    private func make(today: Int, tasks: [TaskItem] = [], events: [WeekPlanningModel.DeadlineEvent] = [],
                      now: (() -> Date)? = nil, routineStore: RoutineStore? = nil) -> WeekPlanningModel {
        let noon = DueDate(year: 2026, month: 11, day: today, hour: 12).startDate(in: calendar)
        let clock = now ?? { noon }
        let opened = self.opened
        let review = WeekReviewModel(store: store, health: FakeHealthStore(), settings: settings, calendar: calendar, now: clock,
                                     completedReminders: { _ in [] }, completedLocalTasks: { _ in [] },
                                     routineStore: routineStore ?? routines, openPlanWeek: { opened.days.append($0) })
        return WeekPlanningModel(weekReview: review, calendar: calendar, now: clock, tasks: { tasks }, deadlineEvents: { _ in events })
    }

    private func reflection(_ day: Int) -> WeekReflection { routines.reflection(weekStart: PlanDay(year: 2026, month: 11, day: day)) }

    @Test func weekPlanning_savesTheReflectionOfTheReviewedWeek() async {
        let model = make(today: 18)
        await model.load()
        #expect(model.reviewedWeek == PlanDay(year: 2026, month: 11, day: 9))
        #expect(model.weekReview.weekStart == model.reviewedWeek)
        model.next()
        model.weekReview.reflection.wentWell = "Viel geschafft"
        model.next()
        #expect(model.step == .deadlines)
        #expect(reflection(9).wentWell == "Viel geschafft")
        // Not the running week.
        #expect(reflection(16) == WeekReflection())
    }

    private final class SaveControl { var fails = true }

    @Test func failedInsert_keepsPlanningOpenAndRetriesOnTheReviewedWeek() async {
        let control = SaveControl()
        let failing = RoutineStore(context: container.mainContext, commitReflection: { context in
            if control.fails { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let model = make(today: 18, routineStore: failing)
        await model.load()
        model.next()
        model.weekReview.reflection.wentWell = "Draft"
        model.next()
        model.back()
        #expect(!model.close())
        #expect(!model.openPlanWeek())
        #expect(model.step == .reflection && opened.days.isEmpty)
        #expect(model.weekReview.reflectionSaveFailed && model.weekReview.reflection.wentWell == "Draft")
        #expect(reflection(9) == WeekReflection() && failing.revision == 0)
        control.fails = false
        model.weekReview.retryReflection()
        #expect(model.close())
        #expect(!model.weekReview.hasUnsavedReflection && !model.weekReview.reflectionSaveFailed)
        #expect(reflection(9).wentWell == "Draft" && failing.revision == 1)
        model.next()
        #expect(model.step == .deadlines)
    }

    @Test func failedChecklistSave_explicitDiscardRestoresStoredReflectionAndAllowsClose() async {
        seed(9, "Stored")
        let failing = RoutineStore(context: container.mainContext, commitReflection: { _ in throw CocoaError(.fileWriteUnknown) })
        let model = make(today: 18, routineStore: failing)
        await model.load()
        for _ in 0..<4 { model.next() }
        model.weekReview.reflection.tasksPlanned = true
        #expect(!model.close())
        #expect(model.isLastStep && model.weekReview.reflection.tasksPlanned)
        model.weekReview.discardReflection()
        #expect(model.close())
        #expect(model.weekReview.reflection == WeekReflection(wentWell: "Stored"))
        #expect(!model.weekReview.reflectionSaveFailed && failing.revision == 0)
    }

    @Test func weekPlanning_onSunday_reviewsTheRunningWeek() async {
        let model = make(today: 22)
        await model.load()
        #expect(model.reviewedWeek == PlanDay(year: 2026, month: 11, day: 16))
        #expect(model.plannedWeek == PlanDay(year: 2026, month: 11, day: 23))
        #expect(model.weekReview.weekStart == PlanDay(year: 2026, month: 11, day: 16))
        model.weekReview.reflection.tasksPlanned = true
        model.close()
        #expect(reflection(16).tasksPlanned)
    }

    @Test func weekPlanning_closeSavesWithoutFinishing() async {
        let model = make(today: 18)
        await model.load()
        model.weekReview.reflection.burdens = "Wenig Schlaf"
        model.close()
        #expect(model.step == .review)
        #expect(reflection(9).burdens == "Wenig Schlaf")
    }

    @Test func stepSubtitle_namesNext() {
        #expect(WeekPlanningSheet.stepSubtitle(number: 2, count: 5, next: "Fälligkeiten der neuen Woche")
                == "Schritt 2 von 5 · danach: Fälligkeiten der neuen Woche")
    }

    @Test func stepSubtitle_lastStepHasNoNext() async {
        let model = make(today: 18)
        for _ in 0..<4 { model.skip() }
        #expect(model.isLastStep && model.nextStepTitle == nil)
        #expect(WeekPlanningSheet.stepSubtitle(number: 5, count: 5, next: model.nextStepTitle) == "Schritt 5 von 5")
        model.skip()
        #expect(model.isLastStep)
    }

    @Test func skip_advancesWithoutSavingTheReflection() async {
        let model = make(today: 18)
        await model.load()
        model.next()
        #expect(model.step == .reflection && model.stepTitle == "Reflexion" && model.nextStepTitle == "Fälligkeiten der neuen Woche")
        model.weekReview.reflection.wentWell = "Noch nicht gespeichert"
        model.skip()
        #expect(model.step == .deadlines)
        #expect(reflection(9).wentWell.isEmpty)
        // It is saved when the sheet closes.
        model.close()
        #expect(reflection(9).wentWell == "Noch nicht gespeichert")
    }

    private func seed(_ day: Int, _ text: String) {
        routines.saveReflection(WeekReflection(wentWell: text), weekStart: PlanDay(year: 2026, month: 11, day: day), at: Date(timeIntervalSince1970: 0))
    }

    @Test func weekPlanning_loadingKeepsAStoredReflectionOfTheRunningWeek() async {
        seed(16, "Laufende Woche")
        seed(9, "Vorwoche")
        let model = make(today: 18)
        await model.load()
        // Midweek the review looks at the 9th; the stored reflection of the running week is untouched.
        #expect(reflection(16).wentWell == "Laufende Woche")
        #expect(model.weekReview.reflection.wentWell == "Vorwoche")
        model.next()
        #expect(reflection(9).wentWell == "Vorwoche" && reflection(16).wentWell == "Laufende Woche")
    }

    @Test func weekPlanning_onSunday_loadingShowsTheStoredReflectionOfTheRunningWeek() async {
        seed(16, "Laufende Woche")
        let model = make(today: 22)
        await model.load()
        #expect(model.weekReview.reflection.wentWell == "Laufende Woche")
        model.close()
        #expect(reflection(16).wentWell == "Laufende Woche")
    }

    @Test func weekPlanning_closeBeforeLoading_writesNothing() {
        seed(16, "Laufende Woche")
        let model = make(today: 22)
        model.close()
        model.next()
        #expect(reflection(16).wentWell == "Laufende Woche")
        #expect(model.step == .reflection)
    }

    @Test func weekPlanning_walksThroughFiveStepsInBothDirections() async {
        let model = make(today: 18)
        await model.load()
        #expect(model.isFirstStep && model.stepNumber == 1 && model.stepCount == 5)
        for _ in 0..<10 { model.next() }
        #expect(model.step == .habits && model.isLastStep && model.stepNumber == 5)
        model.back()
        #expect(model.step == .plan)
        for _ in 0..<10 { model.back() }
        #expect(model.step == .review)
    }

    @Test func weekPlanning_deadlineStep_listsTasksOfThePlannedWeek() async {
        let tasks = [makeTask("Diese Woche", source: .local, due: DueDate(year: 2026, month: 11, day: 20)),
                     makeTask("Überfällig", source: .local, due: DueDate(year: 2026, month: 11, day: 12)),
                     makeTask("Später", source: .local, due: DueDate(year: 2026, month: 11, day: 24)),
                     makeTask("Ohne Datum", source: .local)]
        let events = [WeekPlanningModel.DeadlineEvent(title: "Klausur", day: PlanDay(year: 2026, month: 11, day: 20)),
                      WeekPlanningModel.DeadlineEvent(title: "Abgabe Bericht", day: PlanDay(year: 2026, month: 11, day: 19))]
        let model = make(today: 18, tasks: tasks, events: events)
        await model.load()
        // Wednesday: the planned week is the running one (the 16th to the 22nd).
        #expect(model.plannedWeek == PlanDay(year: 2026, month: 11, day: 16))
        #expect(model.deadlineTasks.map(\.title) == ["Überfällig", "Diese Woche"])
        #expect(model.deadlineEvents.map(\.title) == ["Abgabe Bericht", "Klausur"])
        #expect(model.deadlines.map(\.title) == ["Überfällig", "Abgabe Bericht", "Diese Woche", "Klausur"])
        #expect(model.deadlines.filter { $0.status == .overdue }.map(\.title) == ["Überfällig"])
    }

    @Test func weekPlanning_deadlinesSortTimedTasksBeforeDateOnlyEntries() async {
        let midnight = DueDate(year: 2026, month: 11, day: 18, hour: 0)
        let morning = DueDate(year: 2026, month: 11, day: 18, hour: 9, minute: 30)
        let afternoon = DueDate(year: 2026, month: 11, day: 18, hour: 15)
        let dateOnly = DueDate(year: 2026, month: 11, day: 18)
        let previousDay = DueDate(year: 2026, month: 11, day: 17, hour: 23)
        let tasks = [makeTask("Afternoon", source: .jira, due: afternoon),
                     makeTask("Date only", source: .local, due: dateOnly),
                     makeTask("Morning", source: .reminders, due: morning),
                     makeTask("Previous day", source: .local, due: previousDay),
                     makeTask("Midnight", source: .local, due: midnight)]
        let events = [WeekPlanningModel.DeadlineEvent(title: "Calendar deadline", day: PlanDay(dateOnly))]
        let model = make(today: 18, tasks: tasks, events: events)
        await model.reloadDeadlines()

        let deadlines = model.deadlines
        #expect(deadlines.map(\.title) == ["Previous day", "Midnight", "Morning", "Afternoon", "Date only", "Calendar deadline"])
        #expect(deadlines.map(\.time) == [previousDay.startDate(in: calendar), midnight.startDate(in: calendar),
                                          morning.startDate(in: calendar), afternoon.startDate(in: calendar), nil, nil])
        #expect(deadlines.map(\.status) == [.overdue, .overdueToday, .overdueToday, .upcoming, .upcoming, .upcoming])
        #expect(deadlines.filter(\.isEvent).map(\.title) == ["Calendar deadline"])
    }

    @Test func weekPlanning_deadlineStatusFollowsTheClockWithoutReloadingTasks() async {
        let due = DueDate(year: 2026, month: 11, day: 18, hour: 12)
        let day = PlanDay(due)
        let tasks = [makeTask("Timed", source: .local, due: due),
                     makeTask("Date only", source: .local, due: DueDate(year: 2026, month: 11, day: 18))]
        let event = WeekPlanningModel.DeadlineEvent(title: "Calendar deadline", day: day)
        var now = due.startDate(in: calendar)
        let model = make(today: 18, tasks: tasks, events: [event], now: { now })
        await model.reloadDeadlines()

        #expect(model.deadlines.map(\.status) == [.upcoming, .upcoming, .upcoming])
        now = now.addingTimeInterval(1)
        #expect(model.deadlines.map(\.status) == [.overdueToday, .upcoming, .upcoming])
        now = day.adding(days: 1, calendar: calendar).startDate(in: calendar)
        #expect(model.deadlines.map(\.status) == [.overdue, .overdue, .overdue])
    }

    @Test func weekPlanning_planStep_opensThePlannedWeekInPlanen() async {
        let model = make(today: 22)
        await model.load()
        model.openPlanWeek()
        #expect(opened.days == [PlanDay(year: 2026, month: 11, day: 23)])
    }
}
