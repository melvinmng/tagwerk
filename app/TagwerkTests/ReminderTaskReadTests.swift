import Foundation
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

/// Leave the task list untouched while the device changes a single, non-recurring reminder.
@MainActor
struct ReminderTaskReadTests {
    enum Change: CaseIterable, Sendable {
        case shopping, moved, completed, deleted, denied, deselected
    }

    let harness: ProbeHarness
    let planning: PlanningModel
    let task: TaskItem
    let planner: AIPlanner
    let dayPlanner: DayPlanner
    let responder = FakePlanResponder()

    init() async throws {
        let harness = try ProbeHarness(tasks: [ProbeHarness.task("external")])
        self.harness = harness
        let store = harness.accessStore
        store.accessState = .fullAccess
        store.listInfos = ["work", "other", "shop"].map { ListInfo(id: $0, title: $0, colorHex: nil, kind: .local) }
        harness.settings.shoppingListID = "shop"
        store.openRecords = [ReminderRecord(id: "external", title: "Report", notes: nil,
                                            due: DueDate(year: 2026, month: 11, day: 21), ekPriority: 1,
                                            isCompleted: false, listID: "work", lastModified: nil)]
        await harness.taskList.register(RemindersTaskProvider(store: store, selectedListIDs: { nil }, excludedListID: { "shop" }))
        let suggestions = SuggestionStore(context: harness.container.mainContext)
        planning = await harness.makeModel(suggestions: suggestions)
        task = try #require(harness.taskList.items.first { $0.id.source == .reminders })
        planner = AIPlanner(responder: responder, model: { "test" }, planning: planning, store: suggestions)
        dayPlanner = DayPlanner(planning: planning, planner: planner, store: suggestions)
    }

    private func changeReminder(_ change: Change) {
        let store = harness.accessStore
        switch change {
        case .shopping: store.openRecords[0].listID = "shop"
        case .moved: store.openRecords[0].listID = "other"
        case .completed: store.openRecords[0].isCompleted = true
        case .deleted: store.openRecords = []
        case .denied: store.accessState = .denied
        case .deselected: harness.settings.selectedReminderListIDs = []
        }
    }

    @Test(arguments: Change.allCases, [true, false])
    func applyingDayProposalRejectsUnavailableReminder(change: Change, single: Bool) async throws {
        let today = harness.today
        harness.planStore.assign(task.id, to: today)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let suggestion = try #require(dayPlanner.openBatch(on: today)?.suggestions.first { $0.taskID == task.id })
        changeReminder(change)
        let outcome = if single { await dayPlanner.accept(suggestion) } else { await dayPlanner.apply(day: today) }
        let result = try #require(outcome)
        #expect(result.applied == 0 && result.failed.map(\.taskKey) == [task.id.key])
        #expect(harness.calendarStore.writes.isEmpty && harness.planStore.confirmsAssignment(task.id, to: today))
        #expect(planning.days.first?.assigned.isEmpty == true && planning.appliedPlans.plan(on: today) == nil)
        #expect(harness.taskList.items.contains(task))
        let local = TaskID(source: .local, rawValue: task.id.rawValue)
        #expect(planner.makeInput(scope: .day, only: [task.id, local]).tasks.map(\.id) == [local.key])
        #expect(harness.accessStore.reminderRequests == 0 && responder.calls.isEmpty)
    }

    @Test func acceptanceChecksTheReminderAgainAfterAnInFlightRead() async throws {
        harness.planStore.assign(task.id, to: harness.today)
        await dayPlanner.propose(day: harness.today, trigger: .simulatedForTests)
        let suggestion = try #require(dayPlanner.openBatch(on: harness.today)?.suggestions.first { $0.taskID == task.id })
        let gate = Gate()
        harness.accessStore.reminderGate = gate
        let acceptance = Task { await planner.accept(suggestion) }
        await gate.waitUntilEntered()
        changeReminder(.shopping)
        gate.open()
        await acceptance.value
        #expect(harness.calendarStore.writes.isEmpty)
        #expect(harness.planStore.confirmsAssignment(task.id, to: harness.today))
    }

    @Test func applyingDayProposalUsesTheCurrentTitle() async throws {
        harness.planStore.assign(task.id, to: harness.today)
        await dayPlanner.propose(day: harness.today, trigger: .simulatedForTests)
        harness.accessStore.openRecords[0].title = "Updated report"
        let outcome = await dayPlanner.apply(day: harness.today)
        #expect(outcome?.applied == 1)
        #expect(harness.calendarStore.storedEvents.map(\.title) == ["Updated report"])
        #expect(harness.taskList.items.contains(task))
    }

    private var calendarScope: DeadlineForecastScope {
        .calendar(harness.today...harness.planDay(11, 22))
    }

    private var projectScope: DeadlineForecastScope {
        let project = ProjectProgressReference(kind: .remindersList, id: task.container.id, title: "Work")
        let fact = ProjectItemFact(id: task.id.rawValue, title: task.title, due: task.due)
        return .project(project, facts: [fact], incomplete: false)
    }

    @Test func refreshingAMovedReminderRestoresOnlyItsNewListMembership() async throws {
        let service = DeadlineCapacityService(planning: planning)
        changeReminder(.moved)
        await harness.taskList.reload(only: [.reminders])
        let personal = try await service.report(for: calendarScope, simulate: false)
        #expect(personal.candidates.first?.task.container.id == "other")
        let previous = try await service.report(for: projectScope, simulate: false)
        #expect(previous.candidates.isEmpty && previous.limits.isEmpty)
    }

    @Test(arguments: Change.allCases)
    func forecastCannotAdvanceAnUnavailableReminder(_ change: Change) async throws {
        let service = DeadlineCapacityService(planning: planning)
        let original = harness.planDay(11, 21)
        harness.planStore.assign(task.id, to: original)
        let scopes = [calendarScope, projectScope]
        var choices: [DeadlineForecastReport.Candidate] = []
        for scope in scopes {
            let report = try await service.report(for: scope, simulate: false)
            choices.append(try #require(report.candidates.first { $0.id == task.id }))
        }
        changeReminder(change)
        for (scope, choice) in zip(scopes, choices) {
            let report = try await service.report(for: scope, simulate: false)
            #expect(report.candidates.isEmpty && report.limits.isEmpty)
            await #expect(throws: DeadlineCapacityService.ForecastError.self) {
                try await service.advance(choice, to: harness.today, in: scope)
            }
        }
        #expect(harness.planStore.confirmsAssignment(task.id, to: original) && harness.taskList.items.contains(task))
        #expect(harness.calendarStore.writes.isEmpty && harness.accessStore.reminderRequests == 0)
    }

    @Test func forecastChecksAgainAfterTheAsynchronousRead() async throws {
        let service = DeadlineCapacityService(planning: planning)
        let report = try await service.report(for: calendarScope, simulate: false)
        let choice = try #require(report.candidates.first { $0.id == task.id })
        let gate = Gate()
        harness.accessStore.reminderGate = gate
        let advance = Task { try await service.advance(choice, to: harness.today, in: calendarScope) }
        await gate.waitUntilEntered()
        changeReminder(.completed)
        gate.open()
        await #expect(throws: DeadlineCapacityService.ForecastError.self) { try await advance.value }
        #expect(harness.planStore.assignment(for: task.id) == nil)

        harness.accessStore.openRecords[0].isCompleted = false
        harness.accessStore.openRecords[0].title = "New title"
        let refreshed = try await service.report(for: calendarScope, simulate: false)
        let updated = try #require(refreshed.candidates.first)
        #expect(updated.task.title == "New title")
        try await service.advance(updated, to: harness.today, in: calendarScope)
        #expect(harness.planStore.confirmsAssignment(task.id, to: harness.today))
    }
}
