import Foundation
import TagwerkCore
import Testing

struct StudyPlanTests {
    private let today = PlanDay(year: 2026, month: 3, day: 23) // Monday
    private let calendar = makeCalendar()

    private func day(_ offset: Int) -> PlanDay {
        today.adding(days: offset, calendar: calendar)
    }

    private func id(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
    }

    private func unit(_ key: Int = 1, initial: Int = 30, review: Int = 10) -> StudyUnit {
        StudyUnit(id: id(key), title: "Unit \(key)", initialMinutes: initial, reviewMinutes: review)
    }

    private func goal(_ key: Int = 1, exam: Int, buffer: Int = 0, units: [StudyUnit]) -> StudyGoal {
        StudyGoal(id: id(key), title: "Exam \(key)", exam: .manual(day(exam)), bufferDays: buffer, units: units)
    }

    private func capacity(_ offset: Int, _ minutes: Int, recurring: Int = 0) -> DeadlineCapacity {
        let date = day(offset)
        let hours = WorkHours(startMinutes: 540, endMinutes: 540 + minutes)
        let schedule = WeekSchedule(hoursByWeekday: [date.weekday(in: calendar): hours])
        let input = DeadlineDayInput(day: date, calendar: calendar, schedule: schedule,
                                     recurringMinutes: [TaskID(source: .local, rawValue: "daily"): recurring])
        return input.netCapacity(asOf: today.startDate(in: calendar), calendar: calendar)
    }

    private func plan(_ goals: [StudyGoal], _ minutes: [Int]) throws -> StudyPlan {
        let capacities = minutes.enumerated().map { capacity($0.offset, $0.element) }
        return try StudyPlan(goals: goals, today: today, capacities: capacities, calendar: calendar)
    }

    @Test func decodingRejectsInvalidDailyBudgets() throws {
        for (capacity, planned) in [(1, Int.min), (-1, 0), (1, 2), (1, 1)] {
            let data = Data("""
                {"day":{"year":2026,"month":3,"day":23},"capacityMinutes":\(capacity),
                 "plannedMinutes":\(planned),"allocations":[]}
                """.utf8)
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(StudyPlan.Day.self, from: data) }
        }
    }

    @Test func decodingRejectsAllocationsThatWouldOverflowTheirTotal() throws {
        let allocation = """
            {"goalID":"\(id(1))","unitID":"\(id(2))","activity":"review","minutes":\(Int.max)}
            """
        let data = Data("""
            {"day":{"year":2026,"month":3,"day":23},"capacityMinutes":\(Int.max),
             "plannedMinutes":\(Int.max),"allocations":[\(allocation),\(allocation)]}
            """.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(StudyPlan.Day.self, from: data) }
    }

    @Test func skippedLocalDatesProvideNeitherStudyTimeNorBufferDays() throws {
        let apia = makeCalendar("Pacific/Apia")
        let start = PlanDay(year: 2011, month: 12, day: 29)
        let exam = PlanDay(year: 2011, month: 12, day: 31)
        let hours = WorkHours(startMinutes: 540, endMinutes: 570)
        let schedule = WeekSchedule(hoursByWeekday: [start.weekday(in: apia): hours])
        let slot = DeadlineDayInput(day: start, calendar: apia, schedule: schedule)
            .netCapacity(asOf: start.startDate(in: apia), calendar: apia)
        var goal = StudyGoal(title: "Exam", exam: .manual(exam), units: [unit()])
        let open = try StudyPlan(goals: [goal], today: start, capacities: [slot], calendar: apia)
        #expect(open.goals.first?.lastStudyDay == start)
        #expect(open.goals.first?.missingCapacityDays == 0)
        #expect(open.days.first?.plannedMinutes == 30)
        #expect(open.shortfallMinutes == 0)

        goal.bufferDays = 1
        let reserved = try StudyPlan(goals: [goal], today: start, capacities: [slot], calendar: apia)
        #expect(reserved.goals.first?.lastStudyDay == nil)
        #expect(reserved.goals.first?.missingCapacityDays == 0)
        #expect(reserved.days.first?.plannedMinutes == 0)
        #expect(reserved.shortfallMinutes == 30)

        goal.exam = .manual(PlanDay(year: 2012, month: 1, day: 2))
        let extended = try StudyPlan(goals: [goal], today: start, capacities: [slot], calendar: apia)
        #expect(extended.goals.first?.lastStudyDay == exam)
        #expect(extended.goals.first?.missingCapacityDays == 1)
    }

    @Test func worksBackwardsFromTheLastStudyDayAndReservesEntireBufferDays() throws {
        let exam = goal(exam: 12, buffer: 2, units: [unit(initial: 45)])
        let result = try plan([exam], Array(repeating: 30, count: 13))
        let load = try #require(result.goals.first)
        #expect(load.lastStudyDay == day(9))
        #expect(load.missingCapacityDays == 0)
        #expect(load.units.first?.nextDueDay == nil)
        #expect(load.units.first?.requiredReviews == 2)
        #expect(result.days.filter { $0.plannedMinutes > 0 }.map(\.day) == [day(1), day(2), day(3), day(9)])
        #expect(result.days.flatMap(\.allocations).map(\.activity) == [.preparation, .firstRecall, .review, .review])
        #expect(result.days.flatMap(\.allocations).map(\.minutes) == [15, 30, 10, 10])
        #expect(result.weeks.map(\.start) == [today, day(7)])
        #expect(result.weeks.map(\.plannedMinutes) == [55, 10])
        #expect(result.weeks.map(\.capacityMinutes) == [210, 180])
        #expect(result.shortfallMinutes == 0)
        #expect(StudyPlan.projectedRating == .hard)
        #expect(exam.units.first?.schedule == nil)
    }

    @Test func competingGoalsShareOneNetBudgetAndPrioritizeTheEffectiveDeadline() throws {
        let first = goal(2, exam: 5, buffer: 3, units: [unit(2)])
        let second = goal(1, exam: 3, units: [unit()])
        let budgets = [capacity(0, 60, recurring: 30), capacity(1, 20), capacity(2, 20)]
        let result = try StudyPlan(goals: [second, first], today: today, capacities: budgets, calendar: calendar)
        let reordered = try StudyPlan(goals: [first, second], today: today, capacities: budgets.reversed(), calendar: calendar)
        #expect(result == reordered)
        #expect(result.goals.map(\.goalID) == [first.id, second.id])
        #expect(result.goals.map(\.shortfallMinutes) == [0, 10])
        #expect(result.days.map(\.plannedMinutes) == [30, 20, 20])
        #expect(result.days[1].allocations.map(\.goalID) == [first.id, second.id])
        #expect(result.days.allSatisfy { $0.remainingMinutes == 0 })
        #expect(result.shortfallMinutes == 10)
    }

    @Test func partialWorkNeverCreatesAPhantomRecallOrShrinksTheDemand() throws {
        let exam = goal(exam: 8, units: [unit()])
        let absent = try plan([exam], [])
        let daysOff = try plan([exam], Array(repeating: 0, count: 8))
        #expect(absent.goals.first?.missingCapacityDays == 8)
        #expect(daysOff.goals.first?.missingCapacityDays == 0)
        #expect(absent.shortfallMinutes == 50)
        #expect(daysOff.shortfallMinutes == absent.shortfallMinutes)
        let partial = try plan([exam], [5, 15, 0, 0])
        #expect(partial.days.flatMap(\.allocations).map(\.activity) == [.preparation, .preparation])
        #expect(partial.shortfallMinutes == 30)
        #expect(partial.goals.first?.units.first?.plannedInitialMinutes == 20)
        let fragmented = try plan([exam], [30, 5, 5])
        #expect(fragmented.shortfallMinutes == 20)
        #expect(fragmented.days.flatMap(\.allocations).map(\.activity) == [.preparation, .preparation, .firstRecall])
    }

    @Test func aLapseRelearnsFromTheRealDueDayAndNeverRepeatsInitialStudy() throws {
        var item = unit()
        try item.recordRecall(.easy, on: day(-9))
        try item.recordRecall(.hard, on: day(-8))
        try item.recordRecall(.again, on: day(-1))
        let prior = try #require(item.schedule)
        #expect(prior.repetitions == 0)
        #expect(prior.dueDay == today)
        let exam = goal(exam: 10, units: [item])
        let result = try plan([exam], [0] + Array(repeating: 10, count: 9))
        #expect(result.days.filter { $0.plannedMinutes > 0 }.map(\.day) == [day(1), day(2), day(8)])
        #expect(result.days.flatMap(\.allocations).allSatisfy { $0.activity == .review })
        #expect(result.goals.first?.units.first?.initialMinutes == 0)
        #expect(result.goals.first?.units.first?.nextDueDay == today)
        #expect(result.shortfallMinutes == 0)
        #expect(item.schedule == prior)
        try item.recordRecall(.hard, on: day(1))
        #expect(item.schedule == (try RecallSchedule.review(.hard, on: day(1), previous: prior)))
    }

    @Test func onlyConfirmedPreparationCarriesOverToTheNextPlan() throws {
        var item = unit(initial: 45)
        let first = try plan([goal(exam: 3, units: [item])], [15, 30, 10])
        let part = try #require(first.days.first?.allocations.first)
        #expect(part.activity == .preparation)
        #expect(item.preparedMinutes == 0)
        item.preparedMinutes += part.minutes
        let exam = goal(exam: 3, units: [item])
        let restored = try JSONDecoder().decode(StudyGoal.self, from: JSONEncoder().encode(exam))
        let next = try StudyPlan(goals: [restored], today: day(1), capacities: [capacity(1, 30), capacity(2, 10)],
                                 calendar: calendar)
        #expect(next.days.flatMap(\.allocations).map(\.activity) == [.firstRecall, .review])
        #expect(next.days.map(\.plannedMinutes) == [30, 10])
        #expect(next.shortfallMinutes == 0)
        #expect(restored.units.first?.schedule == nil)
    }

    @Test func tiesAcrossManyGoalsAndUnitsAreIndependentOfInputOrder() throws {
        var goals = (1...128).map { goal($0, exam: 1, units: [unit($0, initial: 1)]) }
        let batch = (129...256).map { unit($0, initial: 1) }
        goals.append(goal(129, exam: 1, units: batch))
        let result = try plan(goals, [200])
        goals[128].units.reverse()
        #expect(try plan(goals.reversed(), [200]) == result)
        #expect(result.goals.count == 129)
        #expect(result.goals.last?.units.count == 128)
        #expect(result.days.first?.allocations.count == 200)
        #expect(result.shortfallMinutes == 56)
    }

    @Test func sparseCalendarsConserveMinutesAndRespectEveryProjectedInterval() throws {
        let exam = goal(exam: 10, units: [unit(initial: 20)])
        let slots = (0..<10).map { capacity($0, $0.isMultiple(of: 3) ? 20 : 10) }
        for mask in 0..<256 {
            let selected = slots.enumerated().compactMap { index, slot in
                index == 0 || index == 9 || mask & (1 << (index - 1)) != 0 ? slot : nil
            }
            let result = try StudyPlan(goals: [exam], today: today, capacities: selected, calendar: calendar)
            #expect(result.days.allSatisfy { $0.remainingMinutes >= 0 })
            #expect(result.days.reduce(0) { $0 + $1.plannedMinutes } + result.shortfallMinutes == 40)
            var recall: RecallSchedule?
            for day in result.days {
                for part in day.allocations where part.activity != .preparation {
                    if let recall {
                        #expect(part.activity == .review)
                        #expect(recall.dueDay <= day.day)
                    } else {
                        #expect(part.activity == .firstRecall)
                    }
                    recall = try RecallSchedule.review(StudyPlan.projectedRating, on: day.day, previous: recall)
                }
            }
        }
    }

    @Test func dueDatesAreNeitherAdvancedNorLostAtTheBufferBoundary() throws {
        var item = unit()
        try item.recordRecall(.easy, on: day(-3))
        try item.recordRecall(.easy, on: day(-2))
        #expect(item.schedule?.dueDay == day(4))
        let slots = Array(repeating: 60, count: 8)
        let future = try plan([goal(exam: 4, units: [item])], slots)
        #expect(future.shortfallMinutes == 0)
        #expect(future.days.flatMap(\.allocations).isEmpty)
        let blocked = try plan([goal(exam: 6, buffer: 2, units: [item])], slots)
        #expect(blocked.shortfallMinutes == 10)
        #expect(blocked.days.flatMap(\.allocations).isEmpty)
        let due = try plan([goal(exam: 7, units: [item])], slots)
        #expect(due.days.filter { $0.plannedMinutes > 0 }.map(\.day) == [day(4)])
        let overdue = try StudyPlan(goals: [goal(exam: 7, units: [item])], today: day(5),
                                    capacities: [capacity(4, 60), capacity(5, 60), capacity(6, 60)], calendar: calendar)
        #expect(overdue.days.map(\.plannedMinutes) == [10, 0])
    }

    @Test func noWindowAndHugeBuffersStillReportTheUnfinishedWork() throws {
        let exams = [goal(1, exam: -1, units: [unit(1)]), goal(2, exam: 0, units: [unit(2)]),
                     goal(3, exam: 1, buffer: Int.max, units: [unit(3)])]
        let result = try plan(exams, [90])
        #expect(result.goals.allSatisfy { $0.lastStudyDay == nil })
        #expect(result.shortfallMinutes == 90)
        #expect(result.days.first?.remainingMinutes == 90)
    }

    @Test func bothClockChangesUseElapsedCapacityAndCivilIntervals() throws {
        for (month, date, minutes) in [(3, 29, 120), (10, 25, 240)] {
            let start = PlanDay(year: 2026, month: month, day: date)
            let after = start.adding(days: 1, calendar: calendar)
            let hours = WorkHours(startMinutes: 60, endMinutes: 240)
            let schedule = WeekSchedule(hoursByWeekday: [1: hours, 2: hours])
            let budgets = [start, after].map {
                DeadlineDayInput(day: $0, calendar: calendar, schedule: schedule)
                    .netCapacity(asOf: start.startDate(in: calendar), calendar: calendar)
            }
            let exam = StudyGoal(id: id(1), title: "Exam", exam: .manual(after.adding(days: 1, calendar: calendar)),
                                 units: [unit(initial: minutes)])
            let result = try StudyPlan(goals: [exam], today: start, capacities: budgets, calendar: calendar)
            #expect(result.days.map(\.capacityMinutes) == [minutes, 180])
            #expect(result.days.map(\.plannedMinutes) == [minutes, 10])
            #expect(result.weeks.map(\.plannedMinutes) == [minutes, 10])
            #expect(result.shortfallMinutes == 0)
        }
    }

    @Test func onlyConfirmedLiveEventsMoveTheExamAndOnlyInThePlanningTimeZone() throws {
        let start = instant(2026, 3, 26, 1, in: makeCalendar("UTC"))
        let reference = EventReference(eventKey: "old", externalID: "external", calendarID: "calendar",
                                       title: "Exam", start: start.addingTimeInterval(-86_400))
        var event = CalendarEvent(id: "moved", externalID: "external", calendarID: "calendar", title: "Exam",
                                  start: start, end: start.addingTimeInterval(3600), isAllDay: false,
                                  url: nil, isBusy: true, version: "2")
        let linked = StudyGoal(id: id(1), title: "Test", exam: .event(reference), units: [unit()])
        let manual = goal(2, exam: 4, units: [unit(2)])
        func resolved(_ zone: String) throws -> StudyPlan {
            try StudyPlan(goals: [linked, manual], today: today, capacities: [], calendar: makeCalendar(zone)) {
                resolveEventReference($0, in: [event], readCalendarIDs: ["calendar"],
                                      window: DateInterval(start: reference.start, end: event.end))
            }
        }
        let west = try resolved("America/Los_Angeles")
        let east = try resolved("Asia/Tokyo")
        #expect(west.goals.map(\.examDay) == [day(2), day(4)])
        #expect(east.goals.map(\.examDay) == [day(3), day(4)])
        event.isCancelled = true
        #expect(try resolved("UTC").unresolvedGoalIDs == [linked.id])
        event.isCancelled = false
        for match in [EventReferenceMatch.candidate(event), .missing, .unknown] {
            let result = try StudyPlan(goals: [linked], today: today, capacities: [capacity(0, 60)],
                                       calendar: calendar) { _ in match }
            #expect(result.unresolvedGoalIDs == [linked.id])
            #expect(result.goals.isEmpty)
            #expect(result.days.first?.remainingMinutes == 60)
        }
    }

    @Test func sourceIdentitiesAndActualRecallSurviveRoundTripAndReplanning() throws {
        var item = unit()
        item.sources = [.book(id: "book"), .book(id: "book", chapterID: id(55)), .note(id(56)),
                        .task(TaskID(source: .local, rawValue: "task:7"))]
        item.prompt = "Explain the relationship."
        try item.recordRecall(.hard, on: day(-1))
        let event = EventReference(eventKey: "occurrence", externalID: nil, calendarID: "class",
                                   title: "Exam", start: day(7).startDate(in: calendar))
        let goals = [goal(exam: 4, units: [item]),
                     StudyGoal(id: id(2), title: "Other", exam: .event(event), bufferDays: 2, units: [unit(2)])]
        let payload = try JSONEncoder().encode(goals)
        let restored = try JSONDecoder().decode([StudyGoal].self, from: payload)
        #expect(restored == goals)
        let result = try plan(restored, [10, 10, 10, 10])
        #expect(result == (try plan(goals, [10, 10, 10, 10])))
        let snapshot = try JSONEncoder().encode(result)
        #expect(try JSONDecoder().decode(StudyPlan.self, from: snapshot) == result)
    }

    @Test func aLongHorizonUsesTheWholeScheduleWithoutAReviewLimit() throws {
        var attempts = [today]
        var prior: RecallSchedule?
        let exam = PlanDay(year: 2200, month: 1, day: 1)
        while let date = attempts.last {
            let next = try RecallSchedule.review(.hard, on: date, previous: prior)
            guard next.dueDay < exam else { break }
            attempts.append(next.dueDay)
            prior = next
        }
        let budgets = attempts.map { capacity(today.days(to: $0, calendar: calendar), 30) }
        let goal = StudyGoal(id: id(1), title: "Long horizon", exam: .manual(exam), units: [unit()])
        let result = try StudyPlan(goals: [goal], today: today, capacities: budgets, calendar: calendar)
        #expect(attempts.count > 20)
        #expect(result.goals.first?.units.first?.requiredReviews == attempts.count - 1)
        #expect(result.days.flatMap(\.allocations).count == attempts.count)
        #expect(result.shortfallMinutes == 0)
    }

    @Test func duplicateInputsInvalidDatesAndOverflowAreRejectedBeforeReturningAPlan() throws {
        let exam = goal(exam: 3, units: [unit()])
        #expect(throws: StudyPlan.PlanningError.duplicateGoal(exam.id)) { try plan([exam, exam], []) }
        #expect(throws: StudyPlan.PlanningError.duplicateUnit(id(1))) {
            try plan([exam, goal(2, exam: 3, units: [unit()])], [])
        }
        #expect(throws: StudyPlan.PlanningError.duplicateDay(today)) {
            try StudyPlan(goals: [exam], today: today, capacities: [capacity(0, 30), capacity(0, 30)], calendar: calendar)
        }
        let invalid = PlanDay(year: 2026, month: 2, day: 29)
        var malformed = exam
        malformed.exam = .manual(invalid)
        #expect(throws: StudyPlan.PlanningError.invalidDay(invalid)) { try plan([malformed], []) }
        #expect(throws: StudyPlan.PlanningError.negativeBuffer(id(1))) {
            try plan([goal(exam: 2, buffer: -1, units: [])], [])
        }
        #expect(throws: StudyPlan.PlanningError.invalidEffort(id(1))) {
            try plan([goal(exam: 2, units: [unit(review: 0)])], [])
        }
        var ungraded = unit()
        ungraded.preparedMinutes = ungraded.initialMinutes
        #expect(throws: StudyPlan.PlanningError.invalidEffort(id(1))) {
            try plan([goal(exam: 2, units: [ungraded])], [])
        }
        #expect(throws: StudyPlan.PlanningError.minuteOverflow) {
            try plan([goal(exam: 8, units: [unit(review: Int.max)])], [])
        }
    }
}

extension StudyPlanTests {
    @Test func overlappingScopesShareFirstExposureAndCarryReviewsAcrossSpringDST() throws {
        let scopes: [StudyGoalScope] = [.note(id(21)), .deck(id(22)), .folder(id(23)), .folder(id(24))]
        let card = StudyPlan.Card(id: id(30))
        let visible = Dictionary(uniqueKeysWithValues: scopes.map { ($0, [card, card]) })
        var first = goal(1, exam: 8, buffer: 1, units: [])
        first.scopes = scopes
        var second = goal(2, exam: 9, buffer: 1, units: [])
        second.scopes = Array(scopes.reversed())
        let free = (0...9).map { capacity($0, 10) }
        let result = try StudyPlan(goals: [second, first], today: today, capacities: free, calendar: calendar,
                                   visibleCards: visible)
        #expect(day(6).dayLengthMinutes(in: calendar) == 1_380)
        #expect(result.goals.map(\.lastStudyDay) == [day(6), day(7)])
        #expect(result.goals.map { $0.cards?.visibleCount } == [1, 1])
        #expect(result.goals.map { $0.cards?.initialSeconds } == [45, 0])
        #expect(result.goals.map { $0.cards?.dueNow } == [1, 1])
        #expect(result.goals.map { $0.cards?.nextDueAfterExam } == [0, 0])
        #expect(result.goals.map { $0.cards?.reviewSeconds } == [20, 20])
        #expect(result.days.filter { $0.plannedMinutes > 0 }.map(\.day) == [today, day(1), day(7)])
        let blocks = result.days.flatMap(\.allocations)
        #expect(blocks.map { $0.cards?.seconds } == [45, 20, 20])
        #expect(blocks.allSatisfy { $0.cards?.cardIDs == [card.id] })
        #expect(blocks.map(\.goalID) == [first.id, first.id, second.id])
        #expect(result.weeks.map(\.plannedMinutes) == [2, 1])
        #expect(result.shortfallMinutes == 0)
        #expect(try JSONDecoder().decode(StudyPlan.self, from: JSONEncoder().encode(result)) == result)
        let reordered = try StudyPlan(goals: [first, second], today: today, capacities: free.reversed(),
                                      calendar: calendar, visibleCards: visible)
        #expect(reordered == result)
    }

    @Test func actualNextReviewCountsForEachExamWithoutBorrowingPlannedReviews() throws {
        let scope = StudyGoalScope.note(id(21))
        var first = goal(1, exam: 2, units: [])
        var second = goal(2, exam: 6, units: [])
        first.scopes = [scope]
        second.scopes = [scope]
        let state = try FSRS6.review(.easy, elapsedDays: 0, previous: nil)
        let card = StudyPlan.Card(id: id(30), fsrsState: state, lastReviewDay: day(4 - state.intervalDays))
        let plan = try StudyPlan(goals: [first, second], today: today, capacities: (0...6).map { capacity($0, 5) },
                                 calendar: calendar, visibleCards: [scope: [card, card]])
        #expect(plan.goals.map { $0.cards?.nextDueAfterExam } == [1, 0])
        #expect(plan.goals.map { $0.cards?.dueNow } == [0, 0])
    }

    @Test func wholeCardsShareRoundingAndCompeteWithTasksAndManualAnswers() throws {
        let scope = StudyGoalScope.deck(id(21))
        var exam = goal(exam: 2, units: [unit(initial: 15, review: 5)])
        exam.scopes = [scope]
        var archive = try StudyGoalArchive(goal: exam)
        try archive.record(.init(unitID: exam.units[0].id, day: day(-1), rating: .hard))
        let free = [capacity(0, 12, recurring: 2), capacity(1, 1)]
        let task = StudyTaskBudget.Commitment(id: .init(source: .reminders, rawValue: "work"), target: today,
                                              earliest: nil, cutoff: nil, remainingMinutes: 2)
        let tasks = try StudyTaskBudget(capacities: free, commitments: [task])
        let cards = (1...4).map { StudyPlan.Card(id: id($0 + 30)) }
        let plan = try StudyPlan(goals: [archive.goal], today: today, capacities: free, calendar: calendar,
                                 taskBudget: tasks, visibleCards: [scope: cards.reversed()])
        #expect(plan.days.map(\.capacityMinutes) == [8, 1])
        #expect(plan.days.map(\.plannedMinutes) == [8, 1])
        #expect(plan.days[0].allocations.map(\.minutes) == [5, 3])
        #expect(plan.days[0].allocations.last?.cards?.cardIDs == cards.map(\.id))
        #expect(plan.days[1].allocations.first?.cards?.seconds == 60)
        #expect(plan.goals.first?.cards?.shortfallSeconds == 20)
        #expect(plan.shortfallMinutes == 1)
        #expect(archive.answers.count == 1)
        #expect(archive.goal.units[0].schedule?.dueDay == today)
    }

    @Test func blockedCalendarDoesNotEraseOrDuplicateDemandOrCreatePhantomReviews() throws {
        let scope = StudyGoalScope.folder(id(21))
        var first = goal(1, exam: 2, units: [])
        first.scopes = [scope]
        var second = goal(2, exam: 8, units: [])
        second.scopes = [scope]
        second.cardPace = .init(initialSeconds: 100, reviewSeconds: 36)
        let result = try StudyPlan(goals: [second, first], today: today,
                                   capacities: [capacity(0, 10, recurring: 10), capacity(7, 5)],
                                   calendar: calendar, visibleCards: [scope: [.init(id: id(30))]])
        #expect(result.goals.map { $0.cards?.shortfallSeconds } == [65, 36])
        #expect(result.goals.map(\.shortfallMinutes) == [2, 1])
        #expect(result.days.flatMap(\.allocations).isEmpty)
        #expect(result.goals.first?.missingCapacityDays == 1)
    }

    @Test func realReviewsUseTheCanonicalSchedulerAndIgnoreInaccessibleOrUnrelatedScopes() throws {
        let scope = StudyGoalScope.deck(id(21))
        var exam = goal(exam: 7, buffer: 1, units: [])
        exam.scopes = [scope, .note(id(22))]
        let previous = try RecallSchedule.review(.easy, on: day(-2))
        let classic = StudyPlan.Card(id: id(30), schedule: previous)
        let state = try FSRS6.review(.easy, elapsedDays: 0, previous: nil, retention: 0.95)
        let last = day(2 - state.intervalDays)
        let fsrs = StudyPlan.Card(id: id(31), fsrsState: state, lastReviewDay: last, retention: 0.95)
        let free = (0...7).map { capacity($0, 10) }
        let result = try StudyPlan(goals: [exam], today: today, capacities: free, calendar: calendar,
                                   visibleCards: [scope: [fsrs, classic], .folder(id(22)): [.init(id: id(32))]])
        #expect(result.goals.first?.cards?.visibleCount == 2)
        #expect(result.goals.first?.cards?.initialSeconds == 0)
        #expect(result.days[0].allocations.first?.cards?.cardIDs == [classic.id])
        #expect(result.days[2].allocations.first?.cards?.cardIDs == [fsrs.id])
        #expect(result.days[6].allocations.isEmpty)
        #expect(result.days[7].allocations.isEmpty)
        let hidden = try StudyPlan(goals: [exam], today: today, capacities: free, calendar: calendar)
        #expect(hidden.goals.first?.cards == nil)
        #expect(hidden.days.flatMap(\.allocations).isEmpty)
        #expect(hidden.shortfallMinutes == 0)
        #expect(throws: StudyPlan.PlanningError.conflictingCard(classic.id)) {
            try StudyPlan(goals: [exam], today: today, capacities: free, calendar: calendar,
                          visibleCards: [scope: [classic, .init(id: classic.id)]])
        }
    }
}
