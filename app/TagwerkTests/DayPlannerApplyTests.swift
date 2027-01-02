import Foundation
import RemindersKit
import TagwerkCore
import Testing
@testable import Tagwerk

extension DayPlannerFlowTests {
    private func pauseNextReload() throws -> Gate {
        let reminders = try #require(planning.reminderStore as? FakeAccessStore)
        let gate = Gate()
        reminders.accessState = .fullAccess
        reminders.reminderGate = gate
        return gate
    }

    private func previewForAcceptance() async throws -> SuggestionBatch {
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let batch = try #require(dayPlanner.openBatch(on: today))
        try #require(!batch.suggestions.isEmpty)
        return batch
    }

    private func addPriorBlock(for task: TaskItem, minutes: Int) {
        let yesterday = today.adding(days: -1, calendar: calendar)
        let start = yesterday.startDate(in: calendar).addingTimeInterval(9 * 3600)
        calendarStore.storedEvents.append(CalendarEvent(
            id: "prior", externalID: nil, calendarID: "plan", title: task.title, start: start,
            end: start.addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: false,
            url: TaskLinkURL.make(task.id), isBusy: true, version: "1"))
    }

    @Test(arguments: [SuggestionOrigin.rules, .ai])
    func switchingToWeekDuringApplyWritesOnlyTheConfirmedDay(otherOrigin: SuggestionOrigin) async throws {
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let otherTask = local.tasks[3]
        planStore.assign(otherTask.id, to: tomorrow)
        let otherBlock = PlanSuggestion(id: UUID(), kind: .block, taskKey: otherTask.id.key, title: otherTask.title,
                                        day: tomorrow, startMinutes: 540, minutes: 30, reason: "Other day",
                                        reasonCode: otherOrigin == .rules ? PlacementReason.firstFit.rawValue : nil)
        let other = SuggestionBatch(id: UUID(), scope: .day, days: [tomorrow], createdAt: planning.now(),
                                    suggestions: [otherBlock], unscheduled: [], risks: [], estimates: [:], origin: otherOrigin)
        store.replace(with: other)
        let assignment = PlanSuggestion(id: UUID(), kind: .assignment, taskKey: "local:5", title: "Weekly task",
                                        day: tomorrow, startMinutes: nil, minutes: nil, reason: "Week")
        let week = SuggestionBatch(id: UUID(), scope: .week, days: [today, tomorrow], createdAt: planning.now(),
                                   suggestions: [assignment], unscheduled: [], risks: [], estimates: [:])
        store.replace(with: week)
        let confirmed = try await previewForAcceptance()
        let gate = try pauseNextReload()
        let applying = Task { await dayPlanner.apply(day: today, confirmed: confirmed) }
        await gate.waitUntilEntered()
        planning.scope = .week
        planning.anchor = tomorrow
        gate.open()

        let result = try #require(await applying.value)
        #expect(result.applied == confirmed.suggestions.count)
        #expect(result.total == result.applied)
        #expect(calendarStore.writes.count == result.applied)
        #expect(planning.days.count == 7)
        #expect(Set(store.batches()) == [week, other])
        let applied = try #require(planning.appliedPlans.plan(on: today))
        #expect(applied.batchID == confirmed.id)
        #expect(Set(applied.blocks.map(\.taskKey)) == Set(confirmed.suggestions.map(\.taskKey)))
        #expect(applied.blocks.allSatisfy { PlanDay(date: $0.start, calendar: calendar) == today })
        #expect(planning.appliedPlans.plan(on: tomorrow) == nil)
        #expect(planner.lastAcceptAll == nil)
        await dayPlanner.undo(day: today)
        #expect(calendarStore.storedEvents.map(\.id) == ["locked", "dentist"])
        #expect(planStore.assignment(for: otherTask.id) == tomorrow)
        #expect(Set(store.batches()) == [week, other])
    }

    @Test func leavingTheLoadedRangeKeepsTheOriginalPreviewOpen() async throws {
        let confirmed = try await previewForAcceptance()
        let gate = try pauseNextReload()
        let applying = Task { await dayPlanner.apply(day: today) }
        await gate.waitUntilEntered()
        planning.anchor = today.adding(days: 1, calendar: calendar)
        gate.open()

        #expect(await applying.value == nil)
        #expect(calendarStore.writes.isEmpty)
        #expect(store.batches() == [confirmed])
        #expect(planning.appliedPlans.plan(on: today) == nil)
    }

    @Test(arguments: [true, false], ["replace", "edit", "remove", "changeOrigin"])
    func changedPreviewCannotBeAcceptedAfterReload(single: Bool, change: String) async throws {
        let confirmed = try await previewForAcceptance()
        let block = try #require(confirmed.suggestions.first)
        let gate = try pauseNextReload()
        let applying = Task {
            if single { return await dayPlanner.accept(block) }
            return await dayPlanner.apply(day: today)
        }
        await gate.waitUntilEntered()
        var changed = confirmed
        switch change {
        case "replace": changed.id = UUID()
        case "edit": changed.suggestions[0].minutes = 20
        case "remove": changed.suggestions.removeFirst()
        default: changed.origin = .ai
        }
        store.replace(with: changed)
        gate.open()

        #expect(await applying.value == nil)
        #expect(calendarStore.writes.isEmpty)
        #expect(store.batches() == [changed])
        #expect(planning.appliedPlans.plan(on: today) == nil)
        #expect(dayPlanner.lastApply == nil)
    }

    @Test func aReplacedPreviewIsRejectedEvenBeforeTheButtonTaskRuns() async throws {
        let confirmed = try await previewForAcceptance()
        let replacement = try await previewForAcceptance()
        #expect(confirmed.id != replacement.id)
        #expect(await dayPlanner.apply(day: today, confirmed: confirmed) == nil)
        #expect(calendarStore.writes.isEmpty)
        #expect(store.batches() == [replacement])
    }

    @Test(arguments: [true, false])
    func concurrentDayAcceptanceCannotReuseTheUndoOfAnotherAction(single: Bool) async throws {
        let prior = PlanSuggestion(id: UUID(), kind: .block, taskKey: "local:4", title: "Earlier block",
                                   day: today, startMinutes: 540, minutes: 30, reason: "Earlier decision")
        store.replace(with: SuggestionBatch(id: UUID(), scope: .day, days: [today], createdAt: planning.now(),
                                            suggestions: [prior], unscheduled: [], risks: [], estimates: [:]))
        await planning.reload()
        await planner.accept(prior)
        let earlier = try #require(planner.lastAcceptAll?.createdBlocks.first)
        let confirmed = try await previewForAcceptance()
        let block = try #require(confirmed.suggestions.first)
        #expect(planner.lastAcceptAll?.createdBlocks.first?.id == earlier.id)
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let other = PlanSuggestion(id: UUID(), kind: .block, taskKey: "local:6", title: "Other block",
                                   day: tomorrow, startMinutes: 540, minutes: 30, reason: "Other decision")
        store.replace(with: SuggestionBatch(id: UUID(), scope: .day, days: [tomorrow], createdAt: planning.now(),
                                            suggestions: [other], unscheduled: [], risks: [], estimates: [:]))
        planning.scope = .week
        await planning.reload()
        let gate = try pauseNextReload()
        let otherAction = Task { await planner.acceptAll(scope: .day) }
        await gate.waitUntilEntered()
        Task { @MainActor in gate.open() }
        let result = if single { await dayPlanner.accept(block) } else { await dayPlanner.apply(day: today) }
        await otherAction.value
        #expect(result == nil)
        let latest = try #require(planner.lastAcceptAll?.createdBlocks.first)
        #expect(latest.id != earlier.id)
        #expect(latest.url == TaskLinkURL.make(Self.taskID(6)))
        #expect(calendarStore.writes == [.createBlock, .createBlock])
        #expect(store.batches() == [confirmed])
        #expect(planning.appliedPlans.plan(on: today) == nil)
    }

    @Test(arguments: [true, false], [true, false])
    func rechecksPartialWorkWhenTheProposedSlotIsStillFree(single: Bool, historyEnabled: Bool) async throws {
        var task = local.tasks[2]
        if historyEnabled { task.estimateMinutes = 90 }
        let other = local.tasks[3]
        local.tasks = [task, other]
        await taskList.reload()
        settings.effortHistoryInPlanning = historyEnabled
        let key = task.id.key
        planner.expectedMinutes = { _ in [key: 60] }
        let batch = try await previewForAcceptance()
        let block = try #require(batch.suggestions.first { $0.taskKey == key })
        #expect(block.minutes == 60)
        addPriorBlock(for: task, minutes: 45)

        let outcome = if single { await dayPlanner.accept(block) } else { await dayPlanner.apply(day: today) }
        let result = try #require(outcome)
        #expect(result.applied == (single ? 0 : 1))
        #expect(result.failed.map(\.taskKey) == [key])
        #expect(result.failed.first?.adjustedRemainingMinutes == 15)
        #expect(result.announcement.contains(PlanViolation.Reason.exceedsDayEffort.text))
        #expect(calendarStore.storedEvents.filter { $0.url == TaskLinkURL.make(task.id) }.map(\.id) == ["prior"])
        let undo = planning.appliedPlans.plan(on: today)
        #expect((undo?.previousAssignments.map(\.taskKey) ?? []) == (single ? [] : [other.id.key]))
        #expect((undo?.blocks.map(\.taskKey) ?? []) == (single ? [] : [other.id.key]))
    }

    @Test func aSecondPlacementOfTheSameTaskCannotBypassRevalidation() async throws {
        let task = local.tasks[2]
        local.tasks = [task]
        await taskList.reload()
        var batch = try await previewForAcceptance()
        batch.suggestions[0].minutes = 30
        var duplicate = try #require(batch.suggestions.first)
        duplicate.id = UUID()
        duplicate.startMinutes = 14 * 60
        batch.suggestions.append(duplicate)
        store.update(batch)
        await planning.reload()
        addPriorBlock(for: task, minutes: 45)
        let result = try #require(await dayPlanner.apply(day: today))
        #expect(result.total == 2 && result.applied == 0)
        #expect(result.failed.count == 2)
        #expect(calendarStore.writes.isEmpty)
        #expect(planning.appliedPlans.plan(on: today) == nil)
    }

    @Test func spreadTaskIsRecheckedAgainstItsNewDailyShare() async throws {
        var task = local.tasks[2]
        task.estimateMinutes = 360
        task.due = DueDate(year: 2026, month: 11, day: 21)
        local.tasks = [task]
        await taskList.reload()
        let batch = try await previewForAcceptance()
        #expect(batch.suggestions.first?.minutes == 120)
        addPriorBlock(for: task, minutes: 90)
        let result = try #require(await dayPlanner.apply(day: today))
        #expect(result.applied == 0)
        #expect(result.failed.first?.adjustedRemainingMinutes == 270)
        #expect(calendarStore.writes.isEmpty)
        let updated = try await previewForAcceptance()
        #expect(updated.suggestions.first?.minutes == 90)
        #expect(await dayPlanner.apply(day: today)?.applied == 1)
    }

    @Test(arguments: [true, false])
    func onlyAnExplicitDurationChangeOverridesTheNewRemainder(resize: Bool) async throws {
        let task = local.tasks[2]
        local.tasks = [task]
        await taskList.reload()
        let batch = try await previewForAcceptance()
        let block = try #require(batch.suggestions.first)
        let error = await planner.moveSuggestion(block, day: today, start: 14 * 60, minutes: resize ? 30 : 60)
        try #require(error == nil)
        let moved = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        try #require(moved.isMovedByUser)
        addPriorBlock(for: task, minutes: 45)
        let result = try #require(await dayPlanner.accept(moved))
        #expect(result.applied == (resize ? 1 : 0))
        #expect(calendarStore.writes.count == result.applied)
        if resize {
            #expect(planning.appliedPlans.plan(on: today)?.blocks.first?.minutes == 30)
        } else {
            #expect(result.failed.first?.adjustedRemainingMinutes == 15)
        }
    }
}
