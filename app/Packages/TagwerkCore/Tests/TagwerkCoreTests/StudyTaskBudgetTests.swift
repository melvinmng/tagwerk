import Foundation
import TagwerkCore
import Testing

struct StudyTaskBudgetTests {
    let today = PlanDay(year: 2026, month: 11, day: 18)
    let calendar = makeCalendar()

    func day(_ offset: Int) -> PlanDay { today.adding(days: offset, calendar: calendar) }

    func capacity(_ offset: Int, _ minutes: Int, recurring: Int = 0) -> DeadlineCapacity {
        let date = day(offset)
        let hours = WorkHours(startMinutes: 540, endMinutes: 540 + minutes)
        let schedule = WeekSchedule(hoursByWeekday: [date.weekday(in: calendar): hours])
        let daily = TaskID(source: .local, rawValue: "daily")
        return DeadlineDayInput(day: date, calendar: calendar, schedule: schedule, recurringMinutes: [daily: recurring])
            .netCapacity(asOf: today.startDate(in: calendar), calendar: calendar)
    }

    @Test func competingTasksAndParallelGoalsShareOneBudgetWithoutEstimatingUnknownWork() throws {
        let days = [capacity(0, 60, recurring: 15), capacity(1, 60), capacity(2, 60)]
        let fixed = StudyTaskBudget.Commitment(id: .init(source: .local, rawValue: "one"), target: day(1),
                                               earliest: nil, cutoff: 555, remainingMinutes: 30)
        let unknown = StudyTaskBudget.Commitment(id: .init(source: .reminders, rawValue: "one"), target: today,
                                                 earliest: nil, cutoff: nil, remainingMinutes: nil)
        let tasks = try StudyTaskBudget(capacities: days, commitments: [unknown, fixed, fixed])
        #expect(tasks.missingEstimateCount == 1)
        #expect(tasks.reservedMinutes == [today: 15, day(1): 15])
        let goals = ["A", "B"].map { title in
            StudyGoal(title: title, exam: .manual(day(3)), bufferDays: 1,
                      units: [StudyUnit(title: title, initialMinutes: 40, reviewMinutes: 10)])
        }
        let plan = try StudyPlan(goals: goals, today: today, capacities: days, calendar: calendar, taskBudget: tasks)
        #expect(plan.days.map(\.capacityMinutes) == [30, 45, 60])
        #expect(plan.days.map(\.plannedMinutes) == [30, 45, 0])
        #expect(plan.shortfallMinutes == 25)
        #expect(plan.weeks.first?.plannedMinutes == 75)
    }

    @Test func overdueAndEarliestStartReserveOnlyEligibleTimeAndKeepOverflowVisible() throws {
        let days = [capacity(0, 60), capacity(1, 25)]
        let budget = try StudyTaskBudget(capacities: days, commitments: [
            .init(id: .init(source: .local, rawValue: "past"), target: day(-1), earliest: nil, cutoff: nil, remainingMinutes: 20),
            .init(id: .init(source: .local, rawValue: "later"), target: day(1), earliest: day(1), cutoff: nil, remainingMinutes: 30)
        ])
        #expect(budget.reservedMinutes == [today: 20, day(1): 25])
        #expect(budget.shortfallMinutes == 5)
    }

    @Test func existingInitialBlockFundsOnlyItsUnitAndKeepsTheNextReview() throws {
        let first = StudyUnit(title: "Private", initialMinutes: 25, reviewMinutes: 5)
        let second = StudyUnit(title: "Other", initialMinutes: 20, reviewMinutes: 5)
        let goal = StudyGoal(title: "Exam", exam: .manual(day(2)), units: [first, second])
        let plan = try StudyPlan(goals: [goal], today: today, capacities: [capacity(0, 0), capacity(1, 5)],
                                 calendar: calendar, bookedToday: [first.id: 25])
        let allocations = plan.days.flatMap(\.allocations)
        #expect(allocations.first?.unitID == first.id)
        #expect(allocations.first?.activity == .firstRecall)
        #expect(plan.days.first?.remainingMinutes == 0)
        #expect(plan.days[1].plannedMinutes == 5)
        #expect(plan.shortfallMinutes == 25)
        #expect(first.schedule == nil)
    }

    @Test func bookedReviewIsNotRepeatedAndPartialPreparationDoesNotCountAsRecall() throws {
        var due = StudyUnit(title: "Review", initialMinutes: 30, reviewMinutes: 5)
        try due.recordRecall(.hard, on: day(-1))
        let new = StudyUnit(title: "Initial", initialMinutes: 35, reviewMinutes: 10)
        let goal = StudyGoal(title: "Exam", exam: .manual(day(2)), units: [new, due])
        let plan = try StudyPlan(goals: [goal], today: today, capacities: [capacity(0, 10), capacity(1, 20)],
                                 calendar: calendar, bookedToday: [due.id: 5, new.id: 15])
        #expect(plan.days[0].allocations.map(\.activity) == [.review, .preparation])
        #expect(plan.days[0].remainingMinutes == 10)
        #expect(plan.days[1].allocations.map(\.activity) == [.firstRecall])
        #expect(plan.shortfallMinutes == 10)
    }

    @Test func fiveMinuteReviewFitsShortGapWithoutChangingOrdinaryMinimum() {
        var request = DayScenario(hours: WorkHours(startMinutes: 540, endMinutes: 545),
                                  tasks: [ScenarioTask("review", 5)]).request()
        #expect(planDay(request).placements.isEmpty)
        request.input.tasks[0].usesExactDuration = true
        #expect(planDay(request).placements.map(\.minutes) == [5])
    }

    @Test func studyBlocksOccupyTimeWithoutSendingTheirLabelOrCandidateToTheModel() throws {
        let key = StudyBlockLink.prefix + String(repeating: "a", count: 64)
        let event = CalendarEvent(id: "block", externalID: nil, calendarID: "work", title: "Private rename",
                                  start: today.date(wallMinutes: 540, calendar: calendar),
                                  end: today.date(wallMinutes: 570, calendar: calendar),
                                  isAllDay: false, url: URL(string: key), isBusy: true, version: "1")
        var input = DayScenario(tasks: [ScenarioTask(key, 5, title: "Private unit")]).planInput()
        let hours = WorkHours(startMinutes: 540, endMinutes: 600)
        input.days = [PlanInputDay(day: today, hours: hours, lunch: nil, events: [event], linkedEventIDs: [],
                                   deadlineCalendarIDs: [], blocks: [], untimedPlannedMinutes: 0,
                                   bufferMinutes: 0, calendar: calendar)]
        let text = String(decoding: try input.modelJSON(), as: UTF8.self)
        #expect(input.days[0].freeMinutes == 30)
        #expect(!text.contains("Private") && !text.contains(key))
    }

    @Test func opaqueStudyLinkIsNeverAutoLinkedToAnUnrelatedTask() {
        let key = StudyBlockLink.prefix + String(repeating: "a", count: 64)
        let event = CalendarEvent(id: "block", externalID: nil, calendarID: "work", title: "Study time",
                                  start: today.startDate(in: calendar), end: day(1).startDate(in: calendar),
                                  isAllDay: false, url: URL(string: key), isBusy: true, version: "1")
        #expect(StudyBlockLink.matches(key))
        #expect(!StudyBlockLink.matches(key + "/invalid"))
        #expect(resolveLinks(events: [event], tasks: [makeItem(event.title)], manual: [:]).isEmpty)
    }
}
