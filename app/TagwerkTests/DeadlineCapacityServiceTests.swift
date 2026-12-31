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
        #expect(try harness.planStore.assignOpen(task.id, to: day, replacing: nil) == false)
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
}
