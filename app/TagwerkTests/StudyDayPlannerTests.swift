import Foundation
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

extension DayPlannerFlowTests {
    private func studyFixture(withSibling: Bool = false, initialMinutes: Int = 5) async throws -> (StudyGoalStore, DeadlineCapacityService, StudySession) {
        settings.studyGoalsModuleEnabled = true
        local.tasks = []
        await taskList.reload()
        await planning.reload()
        let store = StudyGoalStore(context: container.mainContext, settings: settings)
        let unit = StudyUnit(title: "Private unit", prompt: "Private prompt", initialMinutes: initialMinutes, reviewMinutes: 3)
        let exam = today.adding(days: 1, calendar: calendar)
        let sibling = StudyUnit(title: unit.title, prompt: "Different prompt", initialMinutes: 5, reviewMinutes: 3)
        try store.save(StudyGoal(title: "Private exam", exam: .manual(exam), units: withSibling ? [sibling, unit] : [unit]),
                       replacing: nil)
        let service = DeadlineCapacityService(planning: planning)
        let schedule = try await store.schedule(using: service)
        return (store, service, try #require(schedule.sessions.first { $0.allocation.unitID == unit.id }))
    }

    @Test func busyAppointmentDisplacesBookedStudyTimeUntilFreedOrCancelled() async throws {
        settings.bufferMinutes = 0
        planStore.setOverride(.hours(WorkHours(startMinutes: 540, endMinutes: 570)), on: today)
        let (goals, service, session) = try await studyFixture(initialMinutes: 30)
        let start = today.date(wallMinutes: 540, calendar: calendar)
        let end = today.date(wallMinutes: 570, calendar: calendar)
        let study = CalendarEvent(id: "study", externalID: nil, calendarID: "plan", title: StudyBlock.title,
                                  start: start, end: end, isAllDay: false, url: URL(string: session.id), isBusy: true, version: "1")
        var meeting = CalendarEvent(id: "meeting", externalID: nil, calendarID: "work", title: "Private appointment",
                                    start: start, end: end, isAllDay: false, url: nil, isBusy: true, version: "1")
        calendarStore.storedEvents = [study, meeting]
        let conflict = try await goals.schedule(using: service)
        #expect(conflict.plan.shortfallMinutes == 30)
        #expect(conflict.plan.days.first?.plannedMinutes == 0)
        #expect(conflict.sessions.isEmpty)
        #expect(conflict.booked == [session.id])

        meeting.isBusy = false
        calendarStore.storedEvents = [study, meeting]
        let free = try await goals.schedule(using: service)
        #expect(free.plan.shortfallMinutes == 0 && free.sessions == [session])

        meeting.isBusy = true
        meeting.isCancelled = true
        calendarStore.storedEvents = [study, meeting]
        let cancelled = try await goals.schedule(using: service)
        #expect(cancelled.plan.shortfallMinutes == 0 && cancelled.sessions == [session])
        #expect(calendarStore.writes.isEmpty && responder.calls.isEmpty)
    }

    @Test func studySelectionIsIdempotentLocalAndUsesTheRealPreviewApplyAndUndoFlow() async throws {
        let (goals, service, session) = try await studyFixture()
        let before = try planner.makeInput(scope: .day, only: nil).modelJSON()
        try await dayPlanner.selectStudy(session, using: service)
        try await dayPlanner.selectStudy(session, using: service)
        #expect(dayPlanner.runCount == 0 && planning.studyCandidates.selected.count == 1)
        #expect(try planner.makeInput(scope: .day, only: nil).modelJSON() == before)
        #expect(calendarStore.writes.isEmpty)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let batch = try #require(dayPlanner.openBatch(on: today))
        let suggestion = try #require(batch.suggestions.first)
        #expect(batch.suggestions.count == 1 && suggestion.isStudyBlock && suggestion.minutes == 5)
        #expect(suggestion.taskID == nil && suggestion.taskKey == session.id)
        let saved = String(decoding: try JSONEncoder().encode(batch), as: UTF8.self)
        #expect(!saved.contains("Private") && !saved.contains(session.allocation.unitID.uuidString))
        #expect(!dayPlanner.isOutdated(batch))
        let outcome = try #require(await dayPlanner.apply(day: today))
        #expect(outcome.applied == 1)
        let block = try #require(calendarStore.storedEvents.first { StudyBlock.key(of: $0) == session.id })
        #expect(block.title == StudyBlock.title && block.notes == nil && block.end.timeIntervalSince(block.start) == 300)
        #expect(try goals.load() == [session.original])
        #expect(planning.studyCandidates.selected.isEmpty && responder.calls.isEmpty)
        let refreshed = try await goals.schedule(using: service)
        #expect(refreshed.session(for: block) == session)
        #expect(refreshed.plan.shortfallMinutes == 0)
        await #expect(throws: StudyGoalStore.Failure.changed) {
            try await dayPlanner.selectStudy(session, using: service)
        }
        await dayPlanner.undo(day: today)
        #expect(!calendarStore.storedEvents.contains { StudyBlock.key(of: $0) == session.id })
    }

    @Test(arguments: ["notes", "title", "version", "location", "attendees", "legacy"])
    func undoKeepsEditedStudyEventsEvenWhenTheirTimeDidNotChange(change: String) async throws {
        let (_, service, session) = try await studyFixture()
        try await dayPlanner.selectStudy(session, using: service)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let outcome = try #require(await dayPlanner.apply(day: today))
        #expect(outcome.applied == 1)
        let index = try #require(calendarStore.storedEvents.firstIndex { StudyBlock.key(of: $0) == session.id })
        switch change {
        case "notes": calendarStore.storedEvents[index].notes = "Edited note"
        case "title": calendarStore.storedEvents[index].title = "Edited title"
        case "location": calendarStore.storedEvents[index].location = "New room"
        case "attendees": calendarStore.storedEvents[index].attendeeNames = ["Example"]
        case "version": calendarStore.storedEvents[index].version = "changed"
        default:
            var applied = try #require(planning.appliedPlans.plan(on: today))
            applied.blocks[0].revision = nil
            planning.appliedPlans.save(applied)
        }
        let edited = calendarStore.storedEvents[index]
        await dayPlanner.undo(day: today)
        #expect(calendarStore.storedEvents.contains(edited))
        #expect(planning.appliedPlans.plan(on: today) == nil)
    }

    private func confirmedStudy() async throws -> (StudyGoalStore, DeadlineCapacityService, StudyBlockFocus) {
        let (goals, service, session) = try await studyFixture(withSibling: true)
        try await dayPlanner.selectStudy(session, using: service)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let result = try #require(await dayPlanner.apply(day: today))
        #expect(result.applied == 1)
        let block = try #require(calendarStore.storedEvents.first { StudyBlock.key(of: $0) == session.id })
        let selection = try await StudyBlockFocus.resolve(block, using: service)
        #expect(selection.session == session)
        return (goals, service, selection)
    }

    private func studyTimer(_ goals: StudyGoalStore, ask: Bool = false, activity: FakeFocusActivity = FakeFocusActivity(),
                            notices: FakeFocusNotifications = FakeFocusNotifications()) -> FocusTimerModel {
        let timer = FocusTimerModel(store: FocusStore(context: container.mainContext),
                                    settings: { FocusTimerSettings(isPomodoro: false) }, activity: activity,
                                    notifications: notices, now: planning.now, wakesAtPhaseEnd: false,
                                    asksDurationAtStart: { ask })
        timer.validateStudy = { [planning] in try goals.validateReview($0, planning: planning) }
        return timer
    }

    @Test func confirmedBlockKeepsProfileAndRatesOnlyItsOwnUnitOnExplicitAnswer() async throws {
        let (goals, service, selection) = try await confirmedStudy()
        let original = selection.session.original
        let activity = FakeFocusActivity()
        let notices = FakeFocusNotifications()
        let timer = studyTimer(goals, ask: true, activity: activity, notices: notices)
        let profile = try timer.profiles.save(FocusProfile(name: "Read"), selectionID: UUID())
        try timer.profiles.select(.manual(profile.id))
        await selection.start(using: service, focus: timer)
        let request = try #require(timer.pendingStart)
        #expect(request.initialProfile == profile && request.task == nil && request.block == nil)
        #expect(request.study?.unit.id == original.goal.units[1].id)
        await selection.start(using: service, focus: timer)
        #expect(timer.pendingStart == request)
        timer.submit(request, task: nil, choice: .minutes(45), profile: profile)
        await timer.startSubmitted()
        let active = try #require(timer.session)
        #expect(active.profile?.name == profile.name && active.state.settings.workMinutes == 45)
        #expect(active.taskKey == nil && active.blockEventID == nil && active.readingID == nil)
        #expect(active.title == String(localized: "Lernfokus"))
        #expect(notices.pending?.taskTitle == active.title && activity.latest?.title == active.title)
        await timer.finishStudy(sessionID: UUID())
        #expect(timer.session == active && timer.studyReview == nil)
        await timer.finishStudy(sessionID: active.id)
        let target = try #require(timer.studyReview)
        #expect(target.id == active.id && target.unit.prompt == "Private prompt")
        #expect(try goals.load() == [original])
        _ = try timer.recordStudyReview(target, rating: .hard, in: goals)
        let after = try #require(goals.load().first)
        #expect(after.answers.map(\.id) == [active.id])
        #expect(after.answers.first?.unitID == original.goal.units[1].id)
        #expect(after.goal.units[0] == original.goal.units[0])
        #expect(throws: StudyGoalStore.Failure.changed) { try timer.recordStudyReview(target, rating: .again, in: goals) }
        #expect(calendarStore.writes == [.createEvent] && responder.calls.isEmpty)
    }

    @Test(arguments: ["retitled", "moved", "replaced", "copy", "denied", "disabled", "deleted"])
    func changedBlockOrArchiveCannotStartFromAnOpenEntry(change: String) async throws {
        let (goals, service, selection) = try await confirmedStudy()
        let timer = studyTimer(goals)
        let original = selection.session.original
        let index = try #require(calendarStore.storedEvents.firstIndex { $0.id == selection.event.id })
        switch change {
        case "retitled":
            var edited = original.goal
            edited.units[1].title = "Renamed"
            try goals.save(edited, replacing: original)
        case "moved": calendarStore.storedEvents[index].start.addTimeInterval(60)
        case "replaced": calendarStore.storedEvents[index].id = "replacement"
        case "copy":
            var copy = selection.event
            copy.id = "copy"
            calendarStore.storedEvents.append(copy)
        case "denied": calendarStore.calendarAccessState = .denied
        case "disabled": settings.studyGoalsModuleEnabled = false
        default: calendarStore.storedEvents.remove(at: index)
        }
        await selection.start(using: service, focus: timer)
        #expect(timer.studyStartFailed && timer.pendingStart == nil && !timer.isRunning)
        #expect(calendarStore.writes == [.createEvent] && responder.calls.isEmpty)
    }

    @Test(arguments: ["calendar", "changed", "reassigned", "disabled", "archive"])
    func bookingIsRecheckedAfterProfileSelectionAndBeforeRating(change: String) async throws {
        let (goals, service, selection) = try await confirmedStudy()
        let original = selection.session.original
        let index = try #require(calendarStore.storedEvents.firstIndex { $0.id == selection.event.id })
        func invalidate() throws {
            switch change {
            case "calendar": calendarStore.calendarAccessState = .denied
            case "changed": calendarStore.storedEvents[index].version = "new"
            case "reassigned":
                let key = StudyBlock.key(day: today, goalID: original.id, unitID: original.goal.units[0].id)
                calendarStore.storedEvents[index].url = URL(string: key)
            case "disabled": settings.studyGoalsModuleEnabled = false
            default: try goals.delete(original)
            }
        }
        let timer = studyTimer(goals, ask: true)
        await selection.start(using: service, focus: timer)
        let request = try #require(timer.pendingStart)
        timer.submit(request, task: nil, choice: .minutes(25), profile: nil)
        try invalidate()
        await timer.startSubmitted()
        #expect(timer.studyStartFailed && !timer.isRunning)
        calendarStore.calendarAccessState = .fullAccess
        calendarStore.storedEvents[index] = selection.event
        settings.studyGoalsModuleEnabled = true
        if change == "archive" { try goals.save(original.goal, replacing: nil) }

        let direct = studyTimer(goals)
        await selection.start(using: service, focus: direct)
        let id = try #require(direct.session?.id)
        await direct.finishStudy(sessionID: id)
        let review = try #require(direct.studyReview)
        try invalidate()
        #expect(throws: StudyGoalStore.Failure.self) { try direct.recordStudyReview(review, rating: .easy, in: goals) }
        settings.studyGoalsModuleEnabled = true
        #expect(try goals.load().allSatisfy { $0.answers.isEmpty })
        #expect(responder.calls.isEmpty)
    }

    @Test func aLockedSourcePreventsBothCalendarStartAndReview() async throws {
        let (goals, service, booking) = try await confirmedStudy()
        let note = NoteRecord(text: "Private source")
        container.mainContext.insert(note)
        try container.mainContext.save()
        try goals.link(.note(note.id), to: booking.session.allocation.unitID, in: booking.session.original)
        let selection = try await StudyBlockFocus.resolve(booking.event, using: service)
        let timer = studyTimer(goals)
        note.isLocked = true
        await selection.start(using: service, focus: timer)
        #expect(timer.studyStartFailed && !timer.isRunning)
        note.isLocked = false
        await selection.start(using: service, focus: timer)
        let id = try #require(timer.session?.id)
        await timer.finishStudy(sessionID: id)
        let target = try #require(timer.studyReview)
        note.isLocked = true
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) {
            try timer.recordStudyReview(target, rating: .easy, in: goals)
        }
        #expect(try goals.load() == [selection.session.original])
        #expect(calendarStore.writes == [.createEvent] && responder.calls.isEmpty)
    }

    @Test func confirmedBlockCannotTakeOverReadingOrAnUnrestoredSession() async throws {
        let (goals, service, selection) = try await confirmedStudy()
        let timer = studyTimer(goals)
        let readingID = UUID()
        await timer.start(task: nil, block: nil, readingID: readingID)
        let reading = try #require(timer.session)
        let restored = studyTimer(goals)
        await selection.start(using: service, focus: restored)
        #expect(restored.session == nil && restored.pendingStart == nil)
        await selection.start(using: service, focus: timer)
        #expect(timer.session == reading && !timer.isPresented)
        #expect(timer.session?.readingID == readingID && timer.session?.study == nil)
        #expect(try goals.load() == [selection.session.original])
        #expect(responder.calls.isEmpty)
    }

    @Test func rejectedOrWithdrawnStudyTimeDoesNotReturnOnRecompute() async throws {
        let (_, service, session) = try await studyFixture()
        try await dayPlanner.selectStudy(session, using: service)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let suggestion = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        await dayPlanner.reject(suggestion)
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        #expect(planning.studyCandidates.selected.isEmpty)
        #expect(dayPlanner.openBatch(on: today)?.suggestions.isEmpty != false)
        try await dayPlanner.selectStudy(session, using: service)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        dayPlanner.withdrawStudy(session.id)
        await planning.reload()
        #expect(dayPlanner.openBatch(on: today) == nil)
        #expect(calendarStore.writes.isEmpty && responder.calls.isEmpty)
    }

    @Test(arguments: ["disable", "delete", "rate", "calendar"])
    func staleStudySuggestionsCannotBeApplied(change: String) async throws {
        let (goals, service, session) = try await studyFixture()
        try await dayPlanner.selectStudy(session, using: service)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let suggestion = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        switch change {
        case "disable": settings.studyGoalsModuleEnabled = false
        case "delete": try goals.delete(session.original)
        case "calendar": calendarStore.calendarAccessState = .denied
        default:
            try goals.record(.init(unitID: session.allocation.unitID, day: today, rating: .again), in: session.original)
        }
        _ = await dayPlanner.accept(suggestion)
        #expect(calendarStore.writes.isEmpty && responder.calls.isEmpty)
        #expect(planning.studyCandidates.selected.isEmpty)
    }
}

@MainActor
struct StudyCapacityServiceTests {
    @Test func movedDeadlineAcrossYearsKeepsNearerStudyTimeAndTheFullSharedBudget() async throws {
        let harness = try ProbeHarness()
        harness.settings.studyGoalsModuleEnabled = true
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        let planning = await harness.makeModel()
        let store = StudyGoalStore(context: harness.container.mainContext, settings: harness.settings)
        let service = DeadlineCapacityService(planning: planning)
        let near = StudyGoal(title: "Tomorrow", exam: .manual(harness.planDay(11, 19)),
                             units: [.init(title: "First", initialMinutes: 30, reviewMinutes: 5)])
        try store.save(near, replacing: nil)
        let original = PlanDay(year: 2031, month: 12, day: 24)
        let event = harness.store("exam", from: original.startDate(in: harness.calendar), calendarID: "deadlines")
        let linked = StudyGoal(title: "Later", exam: .manual(original), bufferDays: 2,
                               units: [.init(title: "Second", initialMinutes: 45, reviewMinutes: 5)])
        try store.save(linked, replacing: nil, deadline: event) { $0 == event }
        let moved = PlanDay(year: 2032, month: 1, day: 7)
        harness.calendarStore.storedEvents[0].start = moved.startDate(in: harness.calendar)
        harness.calendarStore.storedEvents[0].end = moved.date(wallMinutes: 60, calendar: harness.calendar)

        let schedule = try await store.schedule(using: service)
        #expect(schedule.excludedGoalIDs.isEmpty && schedule.plan.unresolvedGoalIDs.isEmpty)
        #expect(schedule.plan.goals.map(\.goalID) == [near.id, linked.id])
        #expect(schedule.plan.goals.last?.examDay == moved)
        #expect(schedule.plan.goals.last?.missingCapacityDays == 0)
        #expect(schedule.plan.days.last?.day == PlanDay(year: 2032, month: 1, day: 4))
        #expect(schedule.sessions.contains { $0.allocation.goalID == near.id })
        #expect(harness.calendarStore.writes.isEmpty)
    }

    @Test func cancellingTheReminderReadStopsBeforeExpandingTheStudyCalendar() async throws {
        let harness = try ProbeHarness()
        harness.settings.studyGoalsModuleEnabled = true
        harness.accessStore.accessState = .fullAccess
        let planning = await harness.makeModel()
        let store = StudyGoalStore(context: harness.container.mainContext, settings: harness.settings)
        let goal = StudyGoal(title: "Exam", exam: .manual(PlanDay(year: 2032, month: 1, day: 1)),
                             units: [.init(title: "Unit", initialMinutes: 30, reviewMinutes: 5)])
        try store.save(goal, replacing: nil)
        let gate = Gate()
        harness.accessStore.reminderGate = gate
        let reads = harness.calendarStore.readCount
        let request = Task { try await store.schedule(using: DeadlineCapacityService(planning: planning)) }
        await gate.waitUntilEntered()
        request.cancel()
        gate.open()
        await #expect(throws: CancellationError.self) { try await request.value }
        #expect(harness.calendarStore.readCount == reads)
        #expect(harness.calendarStore.writes.isEmpty)
    }

    @Test func onlyTheEnabledStudySnapshotUsesSelectedDeadlineOccurrences() async throws {
        let harness = try ProbeHarness()
        harness.settings.studyGoalsModuleEnabled = true
        harness.settings.deadlineCalendarIDs = ["deadlines"]
        let planning = await harness.makeModel()
        let store = StudyGoalStore(context: harness.container.mainContext, settings: harness.settings)
        let service = DeadlineCapacityService(planning: planning)
        let exam = harness.store("exam", from: harness.at(20, 10), calendarID: "deadlines")
        let goal = StudyGoal(title: "Private", exam: .manual(harness.today), bufferDays: 1,
                             units: [.init(title: "Unit", initialMinutes: 45, reviewMinutes: 5)])
        try store.save(goal, replacing: nil)
        let original = try #require(store.load().first)
        try store.linkDeadline(exam, in: original, isAvailableDeadline: { $0 == exam })
        let range = harness.today...harness.planDay(11, 20)
        let ordinary = try await service.snapshot(in: range)
        #expect(ordinary.deadlineOccurrences.isEmpty)
        let schedule = try await store.schedule(using: service)
        #expect(schedule.plan.days.map(\.day) == [harness.today])
        #expect(schedule.plan.days.first?.plannedMinutes == 45)
        harness.calendarStore.storedEvents[0].start = harness.at(21, 10)
        harness.calendarStore.storedEvents[0].end = harness.at(21, 11)
        let moved = try await store.schedule(using: service)
        #expect(moved.plan.days.map(\.plannedMinutes) == [45, 5])
        harness.settings.deadlineCalendarIDs = []
        let unmarked = try await store.schedule(using: service)
        #expect(unmarked.plan.unresolvedGoalIDs == [goal.id])
        #expect(unmarked.sessions.isEmpty)
        harness.settings.studyGoalsModuleEnabled = false
        await #expect(throws: StudyGoalStore.Failure.disabled) {
            _ = try await store.schedule(using: service)
        }
        #expect(harness.calendarStore.writes.isEmpty)
        #expect(planning.anchor == harness.today && planning.scope == .day)
    }
}

extension DayPlannerFlowTests {
    @Test func cardBlockRechecksAccessAndOpensOnlyItsCanonicalQueue() async throws {
        settings.studyGoalsModuleEnabled = true
        settings.recallModuleEnabled = true
        settings.bufferMinutes = 0
        local.tasks = []
        await taskList.reload()
        await planning.reload()
        let goals = StudyGoalStore(context: container.mainContext, settings: settings)
        let service = DeadlineCapacityService(planning: planning)
        let scope = StudyGoalScope.deck(UUID())
        let cards = (0..<4).map { _ in StudyPlan.Card(id: UUID()) }
        let exam = today.adding(days: 1, calendar: calendar)
        let goal = StudyGoal(title: "Private exam", exam: .manual(exam), units: [], scopes: [scope])
        try goals.save(goal, replacing: nil)
        let hidden = try await goals.schedule(using: service)
        #expect(hidden.sessions.isEmpty)
        planning.studyCandidates.resolveCards = { _ in [scope: cards] }
        let schedule = try await goals.schedule(using: service)
        let session = try #require(schedule.sessions.first)
        #expect(schedule.cardsAreCurrent(in: planning))
        try await dayPlanner.selectStudy(session, using: service)
        #expect(calendarStore.writes.isEmpty)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let outcome = try #require(await dayPlanner.apply(day: today))
        #expect(outcome.applied == 1)
        let block = try #require(calendarStore.storedEvents.first { StudyBlock.key(of: $0) == session.id })
        #expect(block.title == StudyBlock.title && block.notes == nil)
        let selection = try await StudyBlockFocus.resolve(block, using: service)
        let timer = studyTimer(goals)
        var opened: [UUID] = []
        planning.studyCandidates.openCardQueue = { ids, minutes in
            opened = ids
            return minutes == 3
        }
        await selection.start(using: service, focus: timer)
        #expect(opened == cards.map(\.id).sorted())
        #expect(timer.session == nil && timer.pendingStart == nil)
        #expect(try goals.load().first?.answers.isEmpty == true)
        opened = []
        planning.studyCandidates.resolveCards = { _ in [:] }
        #expect(!schedule.cardsAreCurrent(in: planning))
        await selection.start(using: service, focus: timer)
        #expect(opened.isEmpty && timer.studyStartFailed)
    }
}
