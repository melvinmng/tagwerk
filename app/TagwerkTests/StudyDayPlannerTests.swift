import Foundation
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

extension DayPlannerFlowTests {
    private func studyFixture() async throws -> (StudyGoalStore, DeadlineCapacityService, StudySession) {
        settings.studyGoalsModuleEnabled = true
        local.tasks = []
        await taskList.reload()
        await planning.reload()
        let store = StudyGoalStore(context: container.mainContext, settings: settings)
        let unit = StudyUnit(title: "Private unit", prompt: "Private prompt", initialMinutes: 5, reviewMinutes: 3)
        let exam = today.adding(days: 1, calendar: calendar)
        try store.save(StudyGoal(title: "Private exam", exam: .manual(exam), units: [unit]), replacing: nil)
        let service = DeadlineCapacityService(planning: planning)
        let schedule = try await store.schedule(using: service)
        return (store, service, try #require(schedule.sessions.first))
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
