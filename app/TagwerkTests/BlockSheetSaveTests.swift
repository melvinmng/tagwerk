import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct BlockSheetSaveTests {
    @Test func failedWriteKeepsEditedValuesAndRetryCreatesExactlyOneBlock() async throws {
        let task = makeTask("Review", source: .local)
        let harness = try ProbeHarness(tasks: [task])
        let model = await harness.makeModel()
        var draft = BlockSheetDraft(start: harness.at(18, 11), minutes: 60)
        draft.start = harness.at(18, 14, 15)
        draft.minutes = 45
        harness.calendarStore.createBlockError = TaskWriteError.failed("Calendar unavailable")

        let firstAttempt = draft.beginSave()
        let first = try #require(firstAttempt)
        #expect(draft.isSaving)
        let duplicate = draft.beginSave()
        #expect(duplicate == nil)
        let failure = await model.createBlock(for: task, start: first.start, minutes: first.minutes)
        let dismissOnFailure = draft.finishSave(failure)
        #expect(!dismissOnFailure)
        #expect(!draft.isSaving)
        #expect(draft.errorMessage?.contains("Calendar unavailable") == true)
        #expect(draft.start == harness.at(18, 14, 15))
        #expect(draft.minutes == 45)
        #expect(model.lastError == nil)
        #expect(harness.calendarStore.storedEvents.isEmpty)
        #expect(harness.planStore.assignment(for: task.id) == nil)

        harness.calendarStore.createBlockError = nil
        let retryAttempt = draft.beginSave()
        let retry = try #require(retryAttempt)
        #expect(draft.errorMessage == nil)
        let success = await model.createBlock(for: task, start: retry.start, minutes: retry.minutes)
        let dismissOnSuccess = draft.finishSave(success)
        #expect(dismissOnSuccess)
        let lateTap = draft.beginSave()
        #expect(lateTap == nil)
        #expect(harness.calendarStore.writes == [.createBlock, .createBlock])
        #expect(harness.calendarStore.storedEvents.count == 1)
        let block = try #require(harness.calendarStore.storedEvents.first)
        #expect(block.start == harness.at(18, 14, 15))
        #expect(block.end == harness.at(18, 15))
        #expect(harness.planStore.assignment(for: task.id) == harness.today)
        #expect(model.days.first?.blocks.map(\.id) == [block.id])
    }

    @Test func personalStartRejectsWithoutWritingAndAllowsTheFirstEligibleDay() async throws {
        let harness = try ProbeHarness()
        var issue = makeTask("Review", source: .github)
        let tomorrow = harness.today.adding(days: 1, calendar: harness.calendar)
        issue.earliestStartDay = tomorrow
        let github = FakeTaskProvider(source: .github, tasks: [issue])
        let tasks = TaskListModel(providers: [github], now: testNow, calendar: harness.calendar)
        await tasks.reload()
        let context = harness.container.mainContext
        let model = PlanningModel(taskList: tasks, calendarStore: harness.calendarStore, reminderStore: harness.accessStore,
                                  planStore: harness.planStore, efforts: RecurringEffortStore(context: context),
                                  blocks: harness.blocks, settings: harness.settings, marks: EventMarkStore(context: context),
                                  now: testNow, calendar: harness.calendar)
        var draft = BlockSheetDraft(start: harness.at(18, 16, 30), minutes: 35)
        let requestAttempt = draft.beginSave()
        let request = try #require(requestAttempt)
        let result = await model.createBlock(for: issue, start: request.start, minutes: request.minutes)
        let dismiss = draft.finishSave(result)
        #expect(!dismiss)
        #expect(!draft.isSaving)
        #expect(draft.errorMessage == String(localized: "Dieser Tag liegt vor dem persönlichen Startdatum."))
        #expect(draft.start == harness.at(18, 16, 30))
        #expect(draft.minutes == 35)
        #expect(harness.calendarStore.writes.isEmpty)
        #expect(harness.planStore.assignment(for: issue.id) == nil)
        #expect(model.lastError == nil)

        let allowed = await model.createBlock(for: issue, start: harness.at(19, 16, 30), minutes: 35)
        #expect(allowed == .created)
        #expect(harness.calendarStore.writes == [.createBlock])
        #expect(harness.planStore.assignment(for: issue.id) == tomorrow)
    }

    @Test func failedDropReportsTheErrorOutsideTheSheet() async throws {
        let task = makeTask("Review", source: .local)
        let harness = try ProbeHarness(tasks: [task])
        let model = await harness.makeModel()
        harness.calendarStore.createBlockError = TaskWriteError.failed("Calendar unavailable")

        await model.dropTask(key: task.id.key, atMinutes: 840, on: harness.today)

        #expect(model.lastError?.contains("Calendar unavailable") == true)
        #expect(harness.calendarStore.storedEvents.isEmpty)
        #expect(harness.planStore.assignment(for: task.id) == nil)
    }

    @Test func deniedAccessKeepsEmptyDurationAndExplainsCalendarPermission() async throws {
        let task = makeTask("Review", source: .local)
        let harness = try ProbeHarness(tasks: [task])
        let model = await harness.makeModel()
        harness.calendarStore.createBlockError = TaskWriteError.accessDenied
        var draft = BlockSheetDraft(start: harness.at(18, 14), minutes: nil)
        let requestAttempt = draft.beginSave()
        let request = try #require(requestAttempt)
        #expect(request.minutes == 60)
        let result = await model.createBlock(for: task, start: request.start, minutes: request.minutes)
        let dismiss = draft.finishSave(result)
        #expect(!dismiss)
        #expect(draft.minutes == nil)
        #expect(draft.errorMessage == String(localized: "Für Zeitblöcke braucht Tagwerk vollen Kalenderzugriff."))
    }
}
