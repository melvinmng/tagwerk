import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct DeadlineCapacityServiceTests {
    private func due(_ day: Int, hour: Int? = nil) -> DueDate {
        DueDate(year: 2026, month: 11, day: day, hour: hour)
    }

    private func weekPlanner(_ harness: ProbeHarness, planning: PlanningModel) async -> WeekPlanningModel {
        let context = harness.container.mainContext
        let review = WeekReviewModel(store: IntakeStore(context: context), health: FakeHealthStore(),
                                     settings: harness.settings, calendar: harness.calendar, now: testNow,
                                     completedReminders: { _ in [] }, completedLocalTasks: { _ in [] },
                                     routineStore: RoutineStore(context: context))
        let planner = WeekPlanningModel(weekReview: review, calendar: harness.calendar, now: testNow,
                                        capacityService: DeadlineCapacityService(planning: planning))
        await planner.load()
        planner.skip()
        planner.skip()
        return planner
    }

    @Test func completingMondayAdvancesTheLocalSeriesWithoutCreditingItsWorkToWednesday() async throws {
        let harness = try ProbeHarness()
        let monday = PlanDay(due(16)), wednesday = harness.today
        let completedAt = harness.at(16, 11)
        let local = LocalTaskProvider(context: harness.container.mainContext, calendar: harness.calendar, now: { completedAt })
        let rule = Recurrence(rule: .weekly(interval: 1, weekdays: [2, 4]), start: monday, end: nil, count: 2)
        let task = try await local.create(TaskDraft(title: "Review", due: due(16, hour: 16), recurrence: rule))
        await harness.taskList.register(local)
        let planning = await harness.makeModel()
        planning.efforts.setForAll(90, task: task.id, from: monday)
        harness.store("finished", from: harness.at(16, 9))
        harness.calendarStore.storedEvents[0].url = TaskLinkURL.make(task.id)
        let service = DeadlineCapacityService(planning: planning)
        let advanced = try #require(await harness.taskList.complete(task.id))
        #expect(advanced.due == due(18, hour: 16) && advanced.recurrence?.start == wednesday)
        #expect(advanced.recurrence?.count == 1)
        let current = try await service.snapshot(in: wednesday...wednesday)
        #expect(current.days[0].capacity.recurringByTask[task.id] == 90)
        #expect(try current.forecast(for: [advanced]).days[0].recurringMinutes == 90)

        harness.store("prepare", from: harness.at(17, 10), minutes: 20)
        harness.calendarStore.storedEvents[1].url = TaskLinkURL.make(task.id)
        harness.store("laterMonday", from: harness.at(16, 14), minutes: 30)
        harness.calendarStore.storedEvents[2].url = TaskLinkURL.make(task.id)
        let early = try await service.snapshot(in: monday...wednesday, asOf: completedAt)
        #expect(try early.forecast(for: [advanced]).days.last?.recurringMinutes == 70)
        let week = try await service.weekOverview(start: monday)
        #expect(week.row(for: task.id)?.occurrenceMinutes == 70)
        await harness.taskList.undoComplete()
        let restored = try await service.snapshot(in: monday...wednesday, asOf: completedAt)
        #expect(restored.tasks.first?.due == task.due)
        #expect(restored.days[0].occurrences.first?.minutes == 0)
        #expect(restored.days.last?.capacity.recurringMinutes == 70)
    }

    @Test func timedDailyOccurrenceCompetesWithOneOffWorkInTheCalendarReport() async throws {
        let ten = due(18, hour: 10)
        let day = PlanDay(ten)
        let rule = Recurrence(rule: .daily(interval: 1), start: day, end: nil, count: nil)
        let daily = ProbeHarness.task("Review", due: ten, priority: .p1, estimate: 60, recurrence: rule)
        let once = ProbeHarness.task("Delivery", due: ten, estimate: 60)
        let harness = try ProbeHarness(tasks: [daily, once], now: day.date(wallMinutes: 510, calendar: testCalendar()))
        harness.planStore.setOverride(.hours(WorkHours(startMinutes: 540, endMinutes: 1020)), on: day)
        let planning = await harness.makeModel()
        planning.efforts.setForAll(60, task: daily.id, from: day)
        let service = DeadlineCapacityService(planning: planning)
        let report = try await service.report(for: .calendar(day...day), simulate: false)
        let limit = try #require(report.peak)
        #expect(report.limits.count == 1 && limit.id == ten)
        #expect(limit.laterMilestones.map(\.id) == [daily.id])
        #expect(limit.tasks.map(\.id) == [once.id])
        #expect(limit.shortage == 60)
        #expect(report.tightDays.map(\.id) == [day])
        #expect(report.days.first?.capacity.freeMinutes == 360)
        let snapshot = try await service.snapshot(in: day...day, forecastTasks: [once])
        #expect(try snapshot.forecast(for: [once]).risks.first?.known.nominalShortfallMinutes == 60)
    }

    @Test func recurringDeadlineRetainsItsTimeAssignmentAndBlocksInThePlanningStep() async throws {
        let rule = Recurrence(rule: .daily(interval: 1), start: PlanDay(due(19)), end: nil, count: 2)
        let task = ProbeHarness.task("Review", due: due(19, hour: 16), estimate: 240, recurrence: rule)
        let harness = try ProbeHarness(tasks: [task])
        let planning = await harness.makeModel()
        planning.efforts.setForAll(90, task: task.id, from: rule.start)
        try planning.blocks.createBlock(for: task, start: harness.at(19, 10), minutes: 30)
        try planning.blocks.createBlock(for: task, start: harness.at(20, 10), minutes: 15)
        harness.planStore.assign(task.id, to: harness.today)
        let planner = await weekPlanner(harness, planning: planning)
        #expect(planner.step == .deadlines && planner.deadlines.first?.time == harness.at(19, 16))
        planner.skip()
        await planner.reloadDeadlines()
        let overview = try #require(planner.overview)
        let row = try #require(overview.row(for: task.id))
        #expect(planner.step == .plan && row.task.due == task.due)
        #expect(row.assigned == harness.today && row.blocks == [PlanDay(due(19)), PlanDay(due(20))])
        #expect(row.choices.isEmpty && row.effort == nil && row.occurrenceMinutes == 60)
        #expect(overview.days.flatMap(\.rows).count == 1 && overview.days[3].rows.first?.id == task.id)
        #expect(overview.days.flatMap(\.additionalOccurrences).map(\.minutes) == [75])
        #expect(overview.days.allSatisfy { $0.assignedMinutes == 0 })
    }

    @Test func weeklyAssignmentRejectsChangesDuringTheReminderRead() async throws {
        let harness = try ProbeHarness()
        let store = harness.accessStore
        store.accessState = .fullAccess
        store.listInfos = [ListInfo(id: "work", title: "Work", colorHex: nil, kind: .local)]
        let record = ReminderRecord(id: "external", title: "Report", notes: nil, due: due(20), ekPriority: 0,
                                    isCompleted: false, listID: "work", lastModified: nil)
        store.openRecords = [record]
        await harness.taskList.register(RemindersTaskProvider(store: store, selectedListIDs: { nil }))
        let planning = await harness.makeModel()
        let planner = await weekPlanner(harness, planning: planning)
        planner.skip()
        let task = try #require(planner.deadlineTasks.first)
        let day = PlanDay(due(19))
        let previous = PlanDay(due(16))
        harness.planStore.assign(task.id, to: previous)
        await planner.reloadDeadlines()
        try #require(planner.overview?.row(for: task.id)?.choices.contains(day) == true)

        let gate = Gate()
        store.reminderGate = gate
        let assignment = Task { await planner.assign(task, to: day) }
        await gate.waitUntilEntered()
        store.openRecords[0].isCompleted = true
        gate.open()
        #expect(await assignment.value == false)
        #expect(planner.assignmentError != nil && planner.overview?.row(for: task.id) == nil)
        #expect(planner.deadlineTasks.isEmpty && harness.taskList.items == [task])
        #expect(harness.planStore.confirmsAssignment(task.id, to: previous))

        store.openRecords = [record]
        await planner.reloadDeadlines()
        store.openRecords = []
        #expect(await planner.assign(task, to: day) == false)
        #expect(planner.deadlineTasks.isEmpty)
        store.openRecords = [record]
        await planner.reloadDeadlines()
        store.accessState = .denied
        #expect(await planner.assign(task, to: day) == false)
        #expect(planner.deadlineTasks.isEmpty && planner.overview?.row(for: task.id) == nil)
        #expect(harness.planStore.confirmsAssignment(task.id, to: previous))

        store.accessState = .fullAccess
        await planner.reloadDeadlines()
        harness.calendarStore.calendarAccessState = .writeOnly
        #expect(await planner.assign(task, to: day) == false)
        #expect(planner.overview?.row(for: task.id)?.choices.isEmpty == true)
        #expect(harness.planStore.confirmsAssignment(task.id, to: previous))
        harness.calendarStore.calendarAccessState = .fullAccess
        await planner.reloadDeadlines()
        store.openRecords[0].due = due(21, hour: 15)
        #expect(await planner.assign(task, to: day) == false)
        let refreshed = try #require(planner.deadlineTasks.first)
        #expect(refreshed.due == due(21, hour: 15))
        #expect(await planner.assign(refreshed, to: day))
        #expect(harness.planStore.confirmsAssignment(task.id, to: day))
        #expect(harness.calendarStore.writes.isEmpty && store.reminderRequests == 0)
    }

    @Test func aCachedSeriesCannotRestoreAnExternallyCompletedReminder() async throws {
        let harness = try ProbeHarness()
        let store = harness.accessStore
        store.accessState = .fullAccess
        store.listInfos = [ListInfo(id: "work", title: "Work", colorHex: nil, kind: .local)]
        let rule = Recurrence(rule: .daily(interval: 1), start: harness.today, end: nil, count: nil)
        store.openRecords = [ReminderRecord(id: "daily", title: "Review", notes: nil, due: due(18), ekPriority: 0,
                                            isCompleted: false, listID: "work", lastModified: nil, recurrence: rule)]
        await harness.taskList.register(RemindersTaskProvider(store: store, selectedListIDs: { nil }))
        let planning = await harness.makeModel()
        let task = try #require(harness.taskList.items.first)
        planning.efforts.setForAll(45, task: task.id, from: harness.today)
        let service = DeadlineCapacityService(planning: planning)
        let range = harness.today...PlanDay(due(19))
        let before = try await service.snapshot(in: range)
        #expect(before.days.map { $0.capacity.recurringMinutes } == [45, 45])
        store.openRecords = []
        let after = try await service.snapshot(in: range)
        #expect(harness.taskList.items == [task] && after.tasks.isEmpty)
        #expect(after.recurringTaskIDs.isEmpty && after.days.flatMap(\.occurrences).isEmpty)
        #expect(after.days.map { $0.capacity.recurringMinutes } == [0, 0])
    }

    @Test func arbitraryDaysUseCalendarExceptionsLunchTravelAndBothBuffersWithoutChangingThePage() async throws {
        let harness = try ProbeHarness(travel: true)
        let model = await harness.makeModel()
        let shown = model.days
        let first = harness.planDay(11, 19)
        let last = harness.planDay(11, 28)
        harness.settings.bufferMinutes = 10
        harness.planStore.setOverride(.hours(WorkHours(startMinutes: 540, endMinutes: 960)), on: first)
        harness.planStore.setOverride(.off, on: harness.planDay(11, 20))
        model.marks.setLunch(startMinutes: 675, minutes: 45, on: first)
        let event = harness.store("Visit", from: harness.at(19, 14), minutes: 60, location: "Office")
        try TravelOverrideStore(context: harness.container.mainContext)
            .set(.fixed(minutes: 25), eventID: event.id, seriesID: event.id, start: event.start, series: false)
        let free = harness.store("Optional", from: harness.at(19, 9), minutes: 120)
        model.marks.mark(free, isFree: true, series: false)
        let snapshot = try await DeadlineCapacityService(planning: model).snapshot(in: first...last)
        #expect(snapshot.days.count == 10)
        #expect(snapshot.days.first?.id == first && snapshot.days.last?.id == last)
        // 420 minutes less lunch (45) and 13:35–15:10 (trip, visit and buffer, with one overlap).
        #expect(snapshot.days.first?.capacity.freeMinutes == 280)
        #expect(snapshot.days[1].isDayOff && snapshot.days[1].capacity.freeMinutes == 0)
        #expect(snapshot.days[2].isDayOff)
        #expect(harness.estimator.tripCalls.isEmpty && harness.calendarStore.writes.isEmpty)
        #expect(model.days == shown && model.anchor == harness.today && model.scope == .day)
        #expect(throws: DeadlineForecast.CoverageError.missingDay(harness.today)) {
            try snapshot.forecast(for: [])
        }
    }

    @Test func localReservationStaysLocalAndIsDeductedOnce() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        let today = harness.today
        let experiment = ExperimentPlan(kind: .buffer, question: "Test", a: "First", b: "Second",
                                        eligibility: "Same class", metric: "Rating", low: "Low", high: "High",
                                        start: today, weeks: 4, weekdays: [today.weekday(in: harness.calendar)])
        let id = try model.experiments.start(experiment) { true }
        let service = DeadlineCapacityService(planning: model)
        let reserved = try await service.snapshot(in: today...today)
        try model.experiments.toggleRelease(id: id, on: today)
        let released = try await service.snapshot(in: today...today)
        #expect(reserved.days[0].capacity.freeMinutes == 390)
        #expect(released.days[0].capacity.freeMinutes == 420)
        #expect(model.days.first?.capacityInput.reservation == nil)
    }

    @Test func explicitWorkIsSeparatedFromUsableFutureBlocksAndAnchors() async throws {
        let task = ProbeHarness.task("Report", due: due(21), estimate: 150)
        let harness = try ProbeHarness(tasks: [task])
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        let model = await harness.makeModel()
        harness.store("Report", from: harness.at(17, 15))
        harness.store("running", from: harness.at(18, 9, 30))
        harness.calendarStore.storedEvents[1].url = TaskLinkURL.make(task.id)
        harness.store("busy", from: harness.at(18, 10), minutes: 15)
        harness.store("late", from: harness.at(19, 14), minutes: 30)
        #expect(model.blocks.links.link(eventID: "late", to: task.id))
        harness.store("all", title: task.title, from: harness.at(19, 0), minutes: 1440, calendarID: "deadlines", isAllDay: true)
        let marked = harness.store("anchor", title: task.title, from: harness.at(19, 11))
        model.deadlineMarks.mark(marked, series: false)
        let service = DeadlineCapacityService(planning: model, expectations: { _, _ in [task.id.key: 180] })
        let snapshot = try await service.snapshot(in: harness.today...harness.planDay(11, 19))
        #expect(snapshot.events.count == 2)
        #expect(snapshot.anchors[task.id]?.hour == 11)
        #expect(snapshot.calendarCheckpoints == [due(19), due(19, hour: 11)])
        let overview = WeekCapacityOverview(snapshot: snapshot, week: PlanDay(due(16)), activeIDs: [task.id])
        #expect(overview.days.flatMap(\.events).map(\.eventID) == ["all"])
        #expect(snapshot.workedMinutes[task.id] == 30)
        #expect(snapshot.days[0].capacity.creditedMinutes(for: task.id) == 15)
        #expect(snapshot.days[1].capacity.creditedMinutes(for: task.id) == 30)
        #expect(snapshot.effort(for: task).remainingMinutes == 105)
        // Only the usable part of the running block precedes the 11:00 deadline.
        let forecast = try snapshot.forecast(for: [task])
        let risk = try #require(forecast.risks.first)
        #expect(risk.known.nominalOpenMinutes == 105)
        #expect(risk.known.correctedOpenMinutes == 135)
    }

    @Test func weeklyOccurrenceIncludesEarlierWorkAndUsableBlocksOutsideTheRequestedRange() async throws {
        let friday = PlanDay(due(20))
        let weekly = Recurrence(rule: .weekly(interval: 1, weekdays: [6]), start: friday, end: nil, count: nil)
        let task = ProbeHarness.task("Review", due: due(20), estimate: 300, recurrence: weekly)
        let harness = try ProbeHarness(tasks: [task])
        let model = await harness.makeModel()
        model.efforts.setForAll(120, task: task.id, from: friday)
        harness.store("past", from: harness.at(17, 11), minutes: 20)
        harness.calendarStore.storedEvents[0].url = TaskLinkURL.make(task.id)
        harness.store("preparation", title: task.title, from: harness.at(19, 11, 30))
        harness.store("own", title: task.title, from: harness.at(20, 9), minutes: 15)
        let service = DeadlineCapacityService(planning: model)
        let short = try await service.snapshot(in: friday...friday)
        let full = try await service.snapshot(in: harness.today...friday)
        // 20 already worked, 30 before lunch on Thursday, 15 on Friday.
        #expect(short.days[0].capacity.recurringMinutes == 55)
        #expect(short.days[0].capacity.freeMinutes == 410)
        #expect(full.days.last?.capacity.freeMinutes == short.days[0].capacity.freeMinutes)
        let forecast = try full.forecast(for: [task])
        #expect(forecast.risks.isEmpty)
        #expect(forecast.days.last?.recurringByTask[task.id] == 55)
        model.efforts.markDone(task: task.id, day: friday)
        let done = try await service.snapshot(in: friday...friday)
        #expect(done.days[0].capacity.recurringMinutes == 0)
        #expect(done.days[0].occurrences.isEmpty)
        let week = try await service.weekOverview(start: PlanDay(due(16)))
        #expect(week.deadlines.isEmpty && week.row(for: task.id) == nil)
    }

    @Test func doneAndWaivedSessionsConsumePreparationWithoutCarryingItForward() async throws {
        let thursday = PlanDay(due(19)), friday = PlanDay(due(20))
        let weekly = Recurrence(rule: .weekly(interval: 1, weekdays: [5, 6]), start: thursday, end: nil, count: nil)
        let task = ProbeHarness.task("Review", due: due(19), recurrence: weekly)
        let harness = try ProbeHarness(tasks: [task])
        let model = await harness.makeModel()
        model.efforts.setForAll(90, task: task.id, from: thursday)
        harness.store("preparation", title: task.title, from: harness.at(18, 14), minutes: 45)
        let service = DeadlineCapacityService(planning: model)
        for waived in [false, true] {
            if waived {
                model.efforts.unmarkDone(task: task.id, day: thursday)
                model.efforts.setForDay(0, task: task.id, day: thursday)
            } else {
                model.efforts.markDone(task: task.id, day: thursday)
            }
            let snapshot = try await service.snapshot(in: harness.today...friday)
            #expect(snapshot.days[1].capacity.recurringByTask[task.id] == 0)
            #expect(snapshot.days[2].capacity.recurringByTask[task.id] == 90)
            let forecast = try snapshot.forecast(for: [])
            #expect(forecast.days.map(\.recurringMinutes) == [0, 0, 90])
        }
    }

    @Test func hiddenReminderSeriesUsesDayOverrideAndCompletionWithoutAnOpenTaskOrCalendarAccess() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        harness.accessStore.accessState = .fullAccess
        harness.calendarStore.calendarAccessState = .denied
        let id = TaskID(source: .reminders, rawValue: "outside")
        let rule = Recurrence(rule: .daily(interval: 1), start: harness.today, end: nil, count: nil)
        harness.accessStore.openRecords = [ReminderRecord(id: id.rawValue, title: "Repeat", notes: nil, due: due(18),
                                                          ekPriority: 0, isCompleted: false, listID: "other",
                                                          lastModified: nil, recurrence: rule)]
        model.efforts.setForAll(45, task: id, from: harness.today)
        model.efforts.setForDay(25, task: id, day: PlanDay(due(19)))
        model.efforts.markDone(task: id, day: PlanDay(due(20)))
        let snapshot = try await DeadlineCapacityService(planning: model).snapshot(in: harness.today...PlanDay(due(20)))
        #expect(!snapshot.hasCalendarAccess && snapshot.tasks.isEmpty)
        #expect(snapshot.recurringTaskIDs == [id])
        #expect(snapshot.days.map { $0.capacity.recurringMinutes } == [45, 25, 0])
    }

    @Test func assignmentRechecksAvailabilityAndNeverMovesBlocksOrChangesTheDeadline() async throws {
        let task = ProbeHarness.task("Open", due: due(12))
        let harness = try ProbeHarness(tasks: [task])
        let model = await harness.makeModel()
        let service = DeadlineCapacityService(planning: model)
        let week = PlanDay(due(16)), day = PlanDay(due(19))
        #expect(try await service.assign(task, to: week, week: week) == false)
        #expect(try await service.assign(task, to: PlanDay(due(23)), week: week) == false)
        harness.store("new", title: task.title, from: harness.at(20, 10))
        #expect(try await service.assign(task, to: day, week: week) == false)
        #expect(model.pendingBlockDecision == nil && harness.planStore.assignment(for: task.id) == nil)
        harness.calendarStore.storedEvents.removeAll()
        harness.store("later", from: harness.at(23, 11), calendarID: "plan")
        harness.calendarStore.storedEvents[0].url = TaskLinkURL.make(task.id)
        let later = try await service.weekOverview(start: week)
        #expect(later.row(for: task.id)?.blocks == [PlanDay(due(23))])
        #expect(try await service.assign(task, to: day, week: week) == false)
        harness.calendarStore.storedEvents.removeAll()
        harness.planStore.assign(task.id, to: PlanDay(due(15)))
        #expect(try harness.planStore.assignIfUnchanged(task.id, to: day, replacing: nil) == false)
        #expect(try await service.assign(task, to: day, week: week) == false)
        #expect(try await service.assign(task, to: day, week: week, replacing: PlanDay(due(15))))
        #expect(harness.planStore.confirmsAssignment(task.id, to: day))
        #expect(try await service.assign(task, to: harness.today, week: week) == false)
        #expect(harness.planStore.assignment(for: task.id) == day)
        #expect(harness.taskList.items.first?.due == task.due && harness.calendarStore.writes.isEmpty)
        let result = try await service.weekOverview(start: week)
        #expect(result.earlier.isEmpty && result.row(for: task.id)?.assigned == day)
        #expect(result.row(for: task.id)?.choices.isEmpty == true)
    }

    @Test func yearBoundaryKeepsLinkedDeadlinesAndCreditsFromBothCalendarQueries() async throws {
        let due = DueDate(year: 2027, month: 1, day: 4)
        let task = ProbeHarness.task("Release", due: due, estimate: 150)
        let harness = try ProbeHarness(tasks: [task])
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        let model = await harness.makeModel()
        let january = PlanDay(year: 2027, month: 1, day: 1)
        harness.store("december", from: harness.date(12, 31, 10), minutes: 45)
        harness.store("january", from: january.date(wallMinutes: 600, calendar: harness.calendar), minutes: 30)
        harness.store("limit", from: january.date(wallMinutes: 660, calendar: harness.calendar), calendarID: "deadlines")
        for index in harness.calendarStore.storedEvents.indices {
            harness.calendarStore.storedEvents[index].url = TaskLinkURL.make(task.id)
        }
        let service = DeadlineCapacityService(planning: model)
        let report = try await service.report(for: .calendar(january...PlanDay(due)), simulate: false)
        let row = try #require(report.limits.first)
        #expect(row.events.map(\.eventID) == ["limit"])
        #expect(row.id == DueDate(year: 2027, month: 1, day: 1, hour: 11, minute: 0))
        #expect(row.balance.nominalOpenMinutes == 75)
        #expect(report.days.filter { $0.id == january }.count == 1)
        #expect(report.days.last?.id == PlanDay(due))
        #expect(harness.calendarStore.writes.isEmpty)
    }

    @Test func projectIncludesLinkedCalendarDeadlineWithoutBoardDueDate() async throws {
        let harness = try ProbeHarness()
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        let model = await harness.makeModel()
        let id = TaskID(source: .github, rawValue: "outside")
        let reference = ProjectProgressReference(kind: .gitHubProject, id: "board", title: "Test")
        let fact = ProjectItemFact(id: id.rawValue, title: "Release", estimateMinutes: 45)
        let scope = DeadlineForecastScope.project(reference, facts: [fact], incomplete: false)
        harness.store("release", from: harness.at(24, 11), calendarID: "deadlines")
        harness.calendarStore.storedEvents[0].url = TaskLinkURL.make(id)
        harness.store("private", from: harness.at(26, 11), calendarID: "deadlines")
        let report = try await DeadlineCapacityService(planning: model).report(for: scope, simulate: false)
        #expect(report.limits.count == 1)
        #expect(report.limits.first?.tasks.first?.id == id)
        #expect(report.limits.first?.balance.nominalOpenMinutes == 45)
        #expect(report.last == harness.planDay(11, 30))
    }

    @Test func forecastAdvanceRequiresTheSameAssignmentAndNoNewBlock() async throws {
        let task = ProbeHarness.task("Release", due: due(21), estimate: 75)
        let harness = try ProbeHarness(tasks: [task])
        let model = await harness.makeModel()
        let service = DeadlineCapacityService(planning: model)
        let target = PlanDay(due(19))
        let scope = DeadlineForecastScope.calendar(harness.today...PlanDay(due(22)))
        harness.planStore.assign(task.id, to: PlanDay(due(21)))
        let report = try await service.report(for: scope, simulate: false)
        let choice = try #require(report.candidates.first)
        let milestone = harness.store("milestone", from: harness.at(21, 12), calendarID: "plan")
        harness.calendarStore.storedEvents[0].url = TaskLinkURL.make(task.id)
        model.deadlineMarks.mark(milestone, series: false)
        let anchored = try await service.report(for: scope, simulate: false)
        #expect(anchored.candidates.first?.hasBlocks == false)
        harness.calendarStore.storedEvents.removeAll()
        harness.store("new", title: task.title, from: harness.at(20, 10))
        await #expect(throws: DeadlineCapacityService.ForecastError.self) {
            try await service.advance(choice, to: target, in: scope)
        }
        #expect(harness.planStore.assignment(for: task.id) == PlanDay(due(21)))
        harness.calendarStore.storedEvents.removeAll()
        harness.planStore.assign(task.id, to: PlanDay(due(20)))
        await #expect(throws: DeadlineCapacityService.ForecastError.self) {
            try await service.advance(choice, to: target, in: scope)
        }
        let fresh = try await service.report(for: scope, simulate: false)
        let updated = try #require(fresh.candidates.first)
        try await service.advance(updated, to: target, in: scope)
        #expect(harness.planStore.confirmsAssignment(task.id, to: target))
        #expect(harness.taskList.items.first?.due == due(21))
        #expect(harness.calendarStore.writes.isEmpty)
    }

    @Test func projectOnlyTaskReceivesExplicitCalendarCreditAndItsOwnHistory() async throws {
        let harness = try ProbeHarness()
        let model = await harness.makeModel()
        let id = TaskID(source: .github, rawValue: "outside")
        let reference = ProjectProgressReference(kind: .gitHubProject, id: "board", title: "Test")
        let fact = ProjectItemFact(id: id.rawValue, title: "New", due: due(19), estimateMinutes: 100)
        let scope = DeadlineForecastScope.project(reference, facts: [fact], incomplete: false)
        harness.store("past", from: harness.at(17, 15), minutes: 25)
        harness.store("scheduled", from: harness.at(19, 9), minutes: 30)
        for i in harness.calendarStore.storedEvents.indices {
            harness.calendarStore.storedEvents[i].url = TaskLinkURL.make(id)
        }
        let service = DeadlineCapacityService(planning: model, expectations: { tasks, _ in
            Dictionary(uniqueKeysWithValues: tasks.map { ($0.id.key, 120) })
        })
        let report = try await service.report(for: scope, simulate: false)
        let limit = try #require(report.limits.first)
        #expect(limit.balance.nominalOpenMinutes == 45)
        #expect(limit.balance.correctedOpenMinutes == 65)
        #expect(report.candidates.isEmpty)
        harness.settings.effortHistoryInPlanning = false
        let nominal = try await service.report(for: scope, simulate: false)
        #expect(nominal.limits.first?.balance.correctedOpenMinutes == 45)
        #expect(!nominal.usesHistory)
        #expect(harness.calendarStore.writes.isEmpty)
    }

    @Test func forecastDoesNotShowCalendarFreeTimeAfterLosingAccess() async throws {
        let harness = try ProbeHarness()
        let planning = await harness.makeModel()
        let service = DeadlineCapacityService(planning: planning)
        let viewModel = DeadlineForecastModel()
        let scope = DeadlineForecastScope.calendar(harness.today...PlanDay(due(20)))
        await viewModel.load(scope: scope, service: service)
        guard case .loaded(let report) = viewModel.state else {
            Issue.record("Missing forecast")
            return
        }
        #expect(report.days.count == 3)
        harness.calendarStore.calendarAccessState = .denied
        await viewModel.load(scope: scope, service: service)
        guard case .noCalendar = viewModel.state else {
            Issue.record("Stale calendar capacity is still visible")
            return
        }
    }

    @Test func forecastPreferenceStartsOffAndSurvivesOptionalBackupAndCloudFields() throws {
        let harness = try ProbeHarness()
        let settings = harness.settings
        #expect(!settings.deadlineForecastEnabled)
        settings.deadlineForecastEnabled = true
        var backup = AppSettingsBackup(settings)
        let preferences = CloudPreferences()
        var rows = try preferences.read(settings)
        settings.deadlineForecastEnabled = false
        backup.apply(to: settings)
        #expect(settings.deadlineForecastEnabled)
        settings.deadlineForecastEnabled = false
        try preferences.apply(rows, to: settings)
        #expect(settings.deadlineForecastEnabled)
        rows.removeValue(forKey: "settings/deadlineForecastEnabled")
        backup.deadlineForecastEnabled = nil
        try preferences.apply(rows, to: settings)
        backup.apply(to: settings)
        #expect(settings.deadlineForecastEnabled)
    }
}
