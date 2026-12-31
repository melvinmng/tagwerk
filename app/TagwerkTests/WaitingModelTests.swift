import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The actions on waiting marks: set, move, end and answer, each with its capsule and its "Rückgängig". The wiring of the store to
/// the task list is the one the app uses; the plan is the real `PlanningModel` on in-memory stores.
@MainActor
struct WaitingModelTests {
    let container: ModelContainer
    let settings: AppSettings
    let calendarStore = FakeCalendarStore()
    let accessStore = FakeAccessStore()
    let local: FakeTaskProvider
    let github: FakeTaskProvider
    let taskList: TaskListModel
    let planStore: PlanStore
    let blocks: BlockPlanner
    let store: WaitingStore
    let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
    let calendar = testCalendar()
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        settings.planCalendarID = "plan"
        settings.bufferMinutes = 0
        local = FakeTaskProvider(source: .local, tasks: [
            makeTask("Fahrrad", source: .local),
            makeTask("Bericht", source: .local),
            makeTask("Abgabe", source: .local, due: DueDate(year: 2026, month: 11, day: 19)),
            makeTask("Heute fällig", source: .local, due: DueDate(year: 2026, month: 11, day: 18)),
        ])
        var issue = makeTask("Export", source: .github)
        issue.assignees = ["octo"]
        github = FakeTaskProvider(source: .github, tasks: [issue])
        github.viewerLogin = "octo"
        taskList = TaskListModel(providers: [local, github], now: testNow, calendar: calendar)
        planStore = PlanStore(context: container.mainContext)
        blocks = BlockPlanner(store: calendarStore, planStore: planStore, links: EventLinkStore(context: container.mainContext),
                              settings: settings, calendar: calendar)
        store = WaitingStore(context: container.mainContext, now: testNow, calendar: calendar)
    }

    private func system() async -> (waiting: WaitingModel, planning: PlanningModel) {
        WaitingWiring.connect(store: store, taskList: taskList)
        await taskList.reload()
        let planning = PlanningModel(taskList: taskList, calendarStore: calendarStore, reminderStore: accessStore, planStore: planStore,
                                     efforts: RecurringEffortStore(context: container.mainContext), blocks: blocks, settings: settings,
                                     marks: EventMarkStore(context: container.mainContext), now: testNow, calendar: calendar)
        await planning.reload()
        let waiting = WaitingModel(store: store, taskList: taskList, planning: planning, undo: undo, defaultDays: { 3 })
        return (waiting, planning)
    }

    private func id(_ title: String, _ source: TaskSource = .local) -> TaskID { TaskID(source: source, rawValue: title) }

    private func task(_ title: String, _ source: TaskSource = .local) throws -> TaskItem {
        try #require(taskList.items.first { $0.id == id(title, source) })
    }

    private func day(_ offset: Int) -> PlanDay { today.adding(days: offset, calendar: calendar) }

    private func at(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    private var caption: String { undo.notice.map { String(localized: $0.caption) } ?? "" }

    /// Runs the button of the capsule and waits for the undo to finish.
    private func performUndo(until condition: () -> Bool) async {
        undo.perform()
        await waitUntil(condition)
    }

    // MARK: Setting a mark

    @Test(arguments: [false, true], [false, true])
    func failedSaveKeepsDraftAndPlanningUntilRetry(bulk: Bool, failRead: Bool) async throws {
        let (waiting, planning) = await system()
        let first = try task("Fahrrad")
        let second = try task("Bericht")
        let items = bulk ? [first, second] : [first]
        for (index, item) in items.enumerated() {
            _ = try blocks.createBlock(for: item, start: at(19, 9 + index * 2), minutes: 60)
        }
        let original = store.set(WaitingDraft(note: "Original", followUp: today), for: first)
        waiting.requestSheet(forAll: items.map(\.id))
        let request = try #require(waiting.sheet)
        let sheet = waiting.makeSheetModel(for: request)
        sheet.personName = "Mira"
        sheet.note = "Draft"
        sheet.choice = .days(7)
        sheet.deleteFutureBlocks = true
        let draft = sheet.draft
        let revision = store.revision
        let lastKey = try #require(sheet.tasks.last?.id.key)
        if failRead {
            store.beforeRead = { key in
                if key == lastKey { throw WaitingStore.Failure.read }
            }
        } else {
            store.beforeSave = { throw WaitingStore.Failure.write }
        }

        await waiting.save(draft, for: sheet.tasks, deleteFutureBlocks: sheet.deletesBlocks)

        store.beforeRead = nil
        store.beforeSave = nil
        #expect(waiting.failure == (failRead ? .read : .write))
        #expect(waiting.sheet?.id == request.id)
        #expect(sheet.draft == draft && sheet.deletesBlocks)
        #expect(store.revision == revision)
        #expect(undo.notice == nil)
        try container.mainContext.save()
        #expect(store.marks() == [original])
        for item in items {
            #expect(planStore.assignment(for: item.id) == day(1))
            #expect(planning.futureBlockCount(for: item.id) == 1)
        }

        await waiting.save(sheet.draft, for: sheet.tasks, deleteFutureBlocks: sheet.deletesBlocks)

        #expect(waiting.failure == nil && waiting.sheet == nil)
        #expect(store.revision == revision + 1)
        for item in items {
            #expect(store.mark(for: item.id)?.note == draft.note)
            #expect(planStore.assignment(for: item.id) == nil)
            #expect(planning.futureBlockCount(for: item.id) == 0)
        }
        undo.perform()
        #expect(store.marks() == [original])
        for item in items {
            #expect(planStore.assignment(for: item.id) == day(1))
            #expect(planning.futureBlockCount(for: item.id) == 0)
        }
    }

    @Test func failedReadDoesNotOpenBlankEditorOverExistingMark() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        let original = store.set(WaitingDraft(note: "Original"), for: item)
        store.beforeRead = { _ in throw WaitingStore.Failure.read }
        waiting.requestSheet(for: item)
        #expect(waiting.sheet == nil && waiting.failure == .read)
        store.beforeRead = nil
        waiting.requestSheet(for: item)
        #expect(waiting.sheet?.existing == original && waiting.failure == nil)
    }

    @Test(arguments: [false, true])
    func editorKeepsBlocksOnFailedWriteOrUnchangedMarkRead(unchanged: Bool) async throws {
        let (waiting, planning) = await system()
        let item = try task("Fahrrad")
        let original = store.set(WaitingDraft(note: "Original", followUp: day(7)), for: item)
        _ = try blocks.createBlock(for: item, start: at(19, 9), minutes: 60)
        let sheet = entry(for: item, waiting: waiting)
        sheet.deleteFutureBlocks = true
        if unchanged {
            store.beforeRead = { _ in throw WaitingStore.Failure.read }
        } else {
            sheet.note = "Draft"
            store.beforeSave = { throw WaitingStore.Failure.write }
        }

        let failure = await waiting.applyEditorResult(sheet, isOn: true, task: item, isListed: true)

        store.beforeRead = nil
        store.beforeSave = nil
        #expect(failure == (unchanged ? .read : .write))
        #expect(store.mark(for: item.id) == original)
        #expect(planStore.assignment(for: item.id) == day(1))
        #expect(planning.futureBlockCount(for: item.id) == 1)
        #expect(undo.notice == nil)
        let retry = await waiting.applyEditorResult(sheet, isOn: true, task: item, isListed: true)
        #expect(retry == nil)
        #expect(store.mark(for: item.id)?.note == (unchanged ? "Original" : "Draft"))
        #expect(planning.futureBlockCount(for: item.id) == 0)
    }

    @Test func failedDateChangeKeepsPickerAndUndoFailureKeepsCurrentDay() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        let original = store.set(WaitingDraft(followUp: today), for: item)
        planStore.assign(item.id, to: today)
        waiting.askMoveDate(item)
        let request = try #require(waiting.moveDateRequest)
        store.beforeSave = { throw WaitingStore.Failure.write }
        await waiting.confirmMoveDate(request, to: day(7))
        #expect(waiting.moveDateRequest?.id == request.id && waiting.failure == .write)
        #expect(store.mark(for: item.id) == original && undo.notice == nil)
        #expect(planStore.assignment(for: item.id) == today)
        store.beforeSave = nil
        await waiting.confirmMoveDate(request, to: day(7))
        #expect(waiting.moveDateRequest == nil && waiting.failure == nil)
        store.beforeSave = { throw WaitingStore.Failure.write }
        undo.perform()
        #expect(waiting.failure == .write)
        #expect(store.mark(for: item.id)?.followUp == day(7))
        #expect(planStore.assignment(for: item.id) == nil)
    }

    @Test func linkedBlockerStartsOneLocalFollowUpAndKeepsTheDay() async throws {
        github.tasks[0].blockerLogins = ["alex", "alias"]
        taskList.blockerContact = { _ in ("contact:1", "Alex Weber") }
        let (waiting, planning) = await system()
        let issue = try task("Export", .github)
        planStore.assign(issue.id, to: today)
        let initial = try #require(store.mark(for: issue.id))
        #expect(initial.isGitHubFollowUp && initial.followUp == day(3))
        #expect(initial.personName == "Alex Weber")
        #expect(taskList.followUpReminders.map(\.day) == [day(3)])
        #expect(taskList.waitingBadge(for: issue)?.text == WaitingText.waitingLabel(person: "Alex Weber"))
        #expect(taskList.activeItems.contains { $0.id == issue.id })
        waiting.requestSheet(for: issue)
        let request = try #require(waiting.sheet)
        let entry = waiting.makeSheetModel(for: request)
        #expect(entry.isGitHubFollowUp && entry.choice == .days(3))
        #expect(!entry.showsPlanning && !entry.rests(withDue: issue.due))
        entry.choice = .days(7)
        await waiting.applyEditorResult(entry, isOn: true, task: issue, isListed: true)
        await taskList.reload()
        #expect(store.mark(for: issue.id)?.followUp == day(7))
        #expect(planning.plannedDay(of: issue.id) == today)
        #expect(store.marks().count == 1)
        github.tasks[0].blockerLogins = nil
        await taskList.reload()
        #expect(store.mark(for: issue.id) == nil)
        let released = try task("Export", .github)
        #expect(!taskList.waitsForDayPlan(released))
    }

    @Test func githubFollowUpTracksTheDeadlineUntilOverridden() async throws {
        github.tasks[0].blockerLogins = ["alex"]
        github.tasks[0].due = DueDate(year: 2026, month: 12, day: 2)
        let (waiting, _) = await system()
        let issue = try task("Export", .github)
        #expect(store.mark(for: issue.id)?.followUp == day(11))
        github.tasks[0].due = DueDate(year: 2026, month: 11, day: 26)
        await taskList.reload()
        #expect(taskList.followUpReminders.map(\.day) == [day(5)])
        let updated = try task("Export", .github)
        await waiting.moveFollowUp(updated, beforeDue: 1)
        #expect(store.mark(for: issue.id)?.followUp == day(7))
        github.tasks[0].due = DueDate(year: 2026, month: 11, day: 28)
        await taskList.reload()
        #expect(store.mark(for: issue.id)?.followUp == day(9))
        await waiting.moveFollowUp(issue, to: day(4))
        github.tasks[0].due = DueDate(year: 2026, month: 11, day: 29)
        await taskList.reload()
        #expect(store.mark(for: issue.id)?.followUp == day(4))
    }

    @Test func automaticFollowUpHonorsSettingsAndManualOverrides() async throws {
        github.tasks[0].blockerLogins = ["alex"]
        let issue = github.tasks[0]
        WaitingWiring.connect(store: store, taskList: taskList, defaultDays: { 7 })
        await taskList.reload()
        #expect(store.mark(for: issue.id)?.followUp == day(7))
        store.setFollowUp(nil, for: issue.id)
        await taskList.reload()
        #expect(store.mark(for: issue.id)?.followUp == nil)
        let manual = store.set(WaitingDraft(personName: "Jo", note: "Manual", followUp: day(1)), for: issue)
        await taskList.reload()
        #expect(store.mark(for: issue.id) == manual)
        github.tasks[0].blockerLogins = nil
        await taskList.reload()
        #expect(store.mark(for: issue.id) == manual)
    }

    @Test func set_dormant_removesPlannedDayFromToday() async throws {
        let (waiting, _) = await system()
        planStore.assign(id("Fahrrad"), to: today)
        planStore.assign(id("Bericht"), to: day(1))
        planStore.assign(id("Abgabe"), to: day(-1))
        let items = [try task("Fahrrad"), try task("Bericht"), try task("Abgabe")]
        await waiting.save(WaitingDraft(personName: "Anna", followUp: day(7)), for: items, deleteFutureBlocks: false)
        // Today and tomorrow go; the day in the past is history and stays.
        #expect(planStore.assignment(for: id("Fahrrad")) == nil)
        #expect(planStore.assignment(for: id("Bericht")) == nil)
        #expect(planStore.assignment(for: id("Abgabe")) == day(-1))
        #expect(store.mark(for: id("Fahrrad"))?.personName == "Anna")
    }

    @Test func set_keepsFutureBlocksByDefaultAndUndoCannotRestoreDeletedBlocks() async throws {
        let (waiting, planning) = await system()
        let keep = try task("Fahrrad")
        let drop = try task("Bericht")
        _ = try blocks.createBlock(for: keep, start: at(19, 9), minutes: 60)
        _ = try blocks.createBlock(for: drop, start: at(19, 11), minutes: 60)
        let first = entry(for: keep, waiting: waiting)
        await waiting.save(first.draft, for: first.tasks, deleteFutureBlocks: first.deletesBlocks)
        #expect(planStore.assignment(for: keep.id) == nil)
        let second = entry(for: drop, waiting: waiting)
        second.deleteFutureBlocks = true
        await waiting.save(second.draft, for: second.tasks, deleteFutureBlocks: second.deletesBlocks)
        #expect(planning.futureBlockCount(for: drop.id) == 0)
        await performUndo { planStore.assignment(for: drop.id) == day(1) }
        #expect(store.mark(for: drop.id) == nil)
        #expect(planStore.assignment(for: drop.id) == day(1))
        #expect(planning.futureBlockCount(for: keep.id) == 1)
        #expect(planning.futureBlockCount(for: drop.id) == 0)
    }

    @Test func set_followUpToday_keepsPlanning() async throws {
        let (waiting, planning) = await system()
        planStore.assign(id("Fahrrad"), to: day(1))
        let item = try task("Fahrrad")
        _ = try blocks.createBlock(for: item, start: at(19, 9), minutes: 60)
        // A follow-up that is due at once does not rest: nothing is taken off the plan.
        await waiting.save(WaitingDraft(followUp: today), for: [item], deleteFutureBlocks: true)
        #expect(planStore.assignment(for: item.id) == day(1))
        #expect(planning.futureBlockCount(for: item.id) == 1)
        #expect(store.mark(for: item.id) != nil)
    }

    @Test func set_ownDueTodayDoesNotRest_keepsPlanning() async throws {
        let (waiting, _) = await system()
        planStore.assign(id("Heute fällig"), to: today)
        await waiting.save(WaitingDraft(personName: "Anna", followUp: day(5)), for: [try task("Heute fällig")], deleteFutureBlocks: true)
        #expect(planStore.assignment(for: id("Heute fällig")) == today)
    }

    @Test func set_undo_restoresPreviousMarkAndDay() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        planStore.assign(item.id, to: day(1))
        let first = store.set(WaitingDraft(personName: "Lea", note: "alt", followUp: day(2)), for: item)
        await waiting.save(WaitingDraft(personName: "Anna", note: "neu", followUp: day(9)), for: [item], deleteFutureBlocks: false)
        #expect(planStore.assignment(for: item.id) == nil)
        await performUndo { store.mark(for: item.id)?.personName == "Lea" && planStore.assignment(for: item.id) == day(1) }
        #expect(store.mark(for: item.id) == first)
        #expect(planStore.assignment(for: item.id) == day(1))
    }

    @Test func set_undo_ofANewMark_removesIt() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        await waiting.save(WaitingDraft(personName: "Anna", followUp: day(4)), for: [item], deleteFutureBlocks: false)
        #expect(store.mark(for: item.id) != nil)
        await performUndo { store.mark(for: item.id) == nil }
        #expect(store.mark(for: item.id) == nil)
    }

    @Test func set_showsCapsuleWartet() async throws {
        let (waiting, _) = await system()
        await waiting.save(WaitingDraft(followUp: day(3)), for: [try task("Fahrrad")], deleteFutureBlocks: false)
        #expect(caption == "Wartet")
        #expect(undo.notice?.title == "Fahrrad")
        #expect(waiting.sheet == nil)
    }

    @Test func set_recurringTaskIsSkipped() async throws {
        let (waiting, _) = await system()
        var series = try task("Bericht")
        series.recurrence = Recurrence(rule: .daily(interval: 1), start: today, end: nil, count: nil)
        #expect(!waiting.canWait(series))
        await waiting.save(WaitingDraft(followUp: day(3)), for: [series], deleteFutureBlocks: false)
        #expect(store.mark(for: series.id) == nil)
        #expect(undo.notice == nil)
    }

    @Test func set_neverTouchesTheProvider() async throws {
        let (waiting, _) = await system()
        await waiting.save(WaitingDraft(personName: "Anna", followUp: day(3)), for: [try task("Fahrrad"), try task("Export", .github)],
                           deleteFutureBlocks: false)
        await waiting.moveFollowUp(try task("Export", .github), to: day(9))
        await waiting.backToFlow(try task("Fahrrad"))
        #expect(local.appliedEdits.isEmpty && local.createdDrafts.isEmpty && local.deleted.isEmpty)
        #expect(github.appliedEdits.isEmpty && github.createdDrafts.isEmpty && github.deleted.isEmpty)
    }

    // MARK: Changes while the undo capsule is visible

    @Test func bulkUndoOnlyRestoresUnchangedTasksAndAnnouncesSkippedCount() async throws {
        let (waiting, _) = await system()
        let unchanged = try task("Fahrrad")
        let edited = try task("Bericht")
        let replanned = try task("Abgabe")
        let tasks = [unchanged, edited, replanned]
        for item in tasks { planStore.assign(item.id, to: today) }
        let original = store.set(WaitingDraft(note: "Original", followUp: today), for: unchanged)
        waiting.requestSheet(forAll: tasks.map(\.id))
        let request = try #require(waiting.sheet)
        let sheet = waiting.makeSheetModel(for: request)
        sheet.choice = .days(7)
        await waiting.save(sheet.draft, for: sheet.tasks, deleteFutureBlocks: false)
        let kept = try #require(store.mark(for: replanned.id))
        let newer = store.set(WaitingDraft(note: "Changed", followUp: day(7)), for: edited)
        planStore.assign(replanned.id, to: day(4))

        undo.perform()

        #expect(store.mark(for: unchanged.id) == original)
        #expect(planStore.assignment(for: unchanged.id) == today)
        #expect(store.mark(for: edited.id) == newer)
        #expect(planStore.assignment(for: edited.id) == nil)
        #expect(store.mark(for: replanned.id) == kept)
        #expect(planStore.assignment(for: replanned.id) == day(4))
        let notice = try #require(undo.notice)
        #expect(!notice.showsAction)
        #expect(notice.spokenText == "Teilweise rückgängig gemacht: 2 geänderte Aufgaben übersprungen")
    }

    @Test func movingFollowUpDoesNotReviveDeletedMarkOrDay() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(followUp: today), for: item)
        planStore.assign(item.id, to: today)
        await waiting.moveFollowUp(item, to: day(5))
        store.remove(item.id)

        undo.perform()

        #expect(store.mark(for: item.id) == nil)
        #expect(planStore.assignment(for: item.id) == nil)
        #expect(caption == "Rückgängig nicht möglich")
    }

    @Test func answerUndoPreservesNewMarkAndLeavesItsPlanAlone() async throws {
        let (waiting, _) = await system()
        let item = try task("Bericht")
        store.set(WaitingDraft(personName: "Anna", followUp: today), for: item)
        await waiting.answered(item, next: .planTomorrow)
        let newer = store.set(WaitingDraft(personName: "Lea", followUp: today), for: item)

        undo.perform()

        #expect(store.mark(for: item.id) == newer)
        #expect(planStore.assignment(for: item.id) == day(1))
        #expect(undo.notice?.showsAction == false)
    }

    @Test(arguments: [true, false])
    func answerUndoRespectsReschedulingAndUnplanning(reschedule: Bool) async throws {
        let (waiting, _) = await system()
        let item = try task("Bericht")
        store.set(WaitingDraft(followUp: today), for: item)
        planStore.assign(item.id, to: day(3))
        await waiting.answered(item, next: .planToday)
        if reschedule { planStore.assign(item.id, to: day(1)) } else { planStore.unassign(item.id) }

        undo.perform()

        #expect(store.mark(for: item.id) == nil)
        #expect(planStore.assignment(for: item.id) == (reschedule ? day(1) : nil))
        #expect(undo.notice?.spokenText == "Rückgängig nicht möglich: 1 geänderte Aufgabe übersprungen")
    }

    @Test func backToFlowUndoSkipsCompletedTaskEvenWhenMarkAndDayStillMatch() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(followUp: today), for: item)
        await waiting.backToFlow(item)
        _ = await taskList.complete(item.id)

        undo.perform()

        #expect(!taskList.items.contains { $0.id == item.id })
        #expect(store.mark(for: item.id) == nil)
        #expect(caption == "Rückgängig nicht möglich")
    }

    @Test func remoteAnswerUndoKeepsNewFollowUpAndDay() async throws {
        github.tasks[0].blockerLogins = ["alex"]
        taskList.blockerContact = { _ in ("contact:1", "Alex") }
        let (waiting, _) = await system()
        let issue = try task("Export", .github)
        await waiting.answered(issue, next: .planToday)
        let updated = try #require(store.setFollowUp(day(6), for: issue.id))

        undo.perform()

        #expect(store.mark(for: issue.id) == updated)
        #expect(planStore.assignment(for: issue.id) == today)
        #expect(caption == "Rückgängig nicht möglich")
    }

    // MARK: Ending a mark

    @Test func backToFlow_removesMark_undoRestoresPersonDateNote() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        let original = store.set(WaitingDraft(personName: "Hr. Brandt", note: "Rückruf", followUp: day(5)), for: item)
        await waiting.backToFlow(item)
        #expect(store.mark(for: item.id) == nil)
        #expect(caption == "Zurück im Ablauf")
        await performUndo { store.mark(for: item.id) != nil }
        let restored = try #require(store.mark(for: item.id))
        #expect(restored.personName == "Hr. Brandt" && restored.note == "Rückruf" && restored.followUp == day(5))
        #expect(restored == original)
    }

    @Test func backToFlow_taskIsUnplannedAgain() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(personName: "Anna", followUp: day(5)), for: item)
        #expect(!taskList.activeItems.contains { $0.id == item.id })
        await waiting.backToFlow(item)
        #expect(taskList.activeItems.contains { $0.id == item.id })
        #expect(taskList.waitingState(of: item) == .none)
    }

    // MARK: Answer received

    @Test func answered_planToday_removesMarkAndPlans_undoRestoresMarkAndPreviousDay() async throws {
        let (waiting, _) = await system()
        // Not planned before: planned for today, and unplanned again after "Rückgängig".
        let unplanned = try task("Fahrrad")
        store.set(WaitingDraft(personName: "Anna", followUp: today), for: unplanned)
        await waiting.answered(unplanned, next: .planToday)
        #expect(store.mark(for: unplanned.id) == nil)
        #expect(planStore.assignment(for: unplanned.id) == today)
        #expect(caption == "Zurück im Ablauf")
        await performUndo { store.mark(for: unplanned.id) != nil && planStore.assignment(for: unplanned.id) == nil }
        #expect(store.mark(for: unplanned.id)?.personName == "Anna")
        #expect(planStore.assignment(for: unplanned.id) == nil)

        // Planned for the day after tomorrow before: back there after "Rückgängig".
        let planned = try task("Bericht")
        planStore.assign(planned.id, to: day(2))
        store.set(WaitingDraft(personName: "Lea", followUp: today), for: planned)
        await waiting.answered(planned, next: .planToday)
        #expect(planStore.assignment(for: planned.id) == today)
        await performUndo { store.mark(for: planned.id) != nil && planStore.assignment(for: planned.id) == day(2) }
        #expect(planStore.assignment(for: planned.id) == day(2))
        #expect(store.mark(for: planned.id)?.personName == "Lea")
    }

    @Test func answered_planTomorrow() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(followUp: today), for: item)
        await waiting.answered(item, next: .planTomorrow)
        #expect(store.mark(for: item.id) == nil)
        #expect(planStore.assignment(for: item.id) == day(1))
    }

    @Test func answered_unplanned_isBackToFlow() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(followUp: today), for: item)
        await waiting.answered(item, next: .unplanned)
        #expect(store.mark(for: item.id) == nil)
        #expect(planStore.assignment(for: item.id) == nil)
        #expect(caption == "Zurück im Ablauf")
    }

    @Test func answered_complete_usesTaskListComplete_andUndoRestoresMark() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(personName: "Anna", note: "Angebot", followUp: day(0)), for: item)
        await waiting.answered(item, next: .complete)
        #expect(!taskList.items.contains { $0.id == item.id })
        #expect(store.mark(for: item.id) == nil)
        // The capsule is the one of the completion, and its "Rückgängig" brings task and mark back.
        await taskList.undoComplete()
        #expect(taskList.items.contains { $0.id == item.id })
        #expect(store.mark(for: item.id)?.personName == "Anna")
    }

    @Test func answered_complete_isNotOfferedOffline() async throws {
        let (waiting, _) = await system()
        let issue = try task("Export", .github)
        store.set(WaitingDraft(personName: "Mira", followUp: today), for: issue)
        github.offlineSince = testNow()
        await taskList.reload(only: [.github])
        #expect(!waiting.canComplete(issue))
        await waiting.answered(issue, next: .complete)
        #expect(taskList.items.contains { $0.id == issue.id })
        #expect(github.appliedEdits.isEmpty)
        // The marks stay editable offline.
        await waiting.moveFollowUp(issue, to: day(6))
        #expect(store.mark(for: issue.id)?.followUp == day(6))
    }

    // MARK: Moving the follow-up

    @Test func manualDatePickerPreselectsFutureFollowUpAndCancellationDoesNotWrite() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        let mark = store.set(WaitingDraft(personName: "Anna", followUp: day(7)), for: item)
        let revision = store.revision
        planStore.assign(item.id, to: today)

        waiting.askMoveDate(item)
        let request = try #require(waiting.moveDateRequest)
        #expect(request.initialDay == day(7))
        waiting.moveDateRequest = nil
        await waiting.confirmMoveDate(request, to: day(9))

        #expect(store.revision == revision)
        #expect(store.mark(for: item.id) == mark)
        #expect(planStore.assignment(for: item.id) == today)
        #expect(undo.notice == nil)
    }

    @Test(arguments: [-3, 0, nil] as [Int?])
    func manualDatePickerSuggestsTomorrowForReachedOrMissingFollowUps(offset: Int?) async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(followUp: offset.map(day)), for: item)

        waiting.askMoveDate(item)
        let request = try #require(waiting.moveDateRequest)
        #expect(request.initialDay == day(1))
        await waiting.confirmMoveDate(request, to: request.initialDay)

        #expect(store.mark(for: item.id)?.followUp == day(1))
        #expect(undo.notice != nil)
    }

    @Test func manualDatePickerPreservesRelativeFollowUpUntilTheDayChanges() async throws {
        let index = try #require(local.tasks.firstIndex { $0.id == id("Abgabe") })
        local.tasks[index].due = DueDate(year: 2026, month: 11, day: 28)
        let (waiting, planning) = await system()
        let originalTask = try task("Abgabe")
        store.set(WaitingDraft(followUp: day(7), leadDays: 3), for: originalTask)
        local.tasks[index].due = DueDate(year: 2026, month: 11, day: 26)
        await taskList.reload()
        let mark = try #require(store.mark(for: originalTask.id))
        let revision = store.revision
        let plannedDay = day(1)
        _ = try blocks.createBlock(for: originalTask, start: at(19, 9), minutes: 60)

        waiting.askMoveDate(originalTask)
        let request = try #require(waiting.moveDateRequest)
        #expect(request.initialDay == day(5))
        await waiting.confirmMoveDate(request, to: request.initialDay)

        #expect(waiting.moveDateRequest == nil)
        #expect(store.revision == revision)
        #expect(store.mark(for: originalTask.id) == mark)
        #expect(store.mark(for: originalTask.id)?.leadDays == 3)
        #expect(planStore.assignment(for: originalTask.id) == plannedDay)
        #expect(planning.futureBlockCount(for: originalTask.id) == 1)
        #expect(undo.notice == nil)

        waiting.askMoveDate(originalTask)
        let changedRequest = try #require(waiting.moveDateRequest)
        await waiting.confirmMoveDate(changedRequest, to: day(4))
        #expect(store.mark(for: originalTask.id)?.followUp == day(4))
        #expect(store.mark(for: originalTask.id)?.leadDays == nil)
        #expect(planStore.assignment(for: originalTask.id) == nil)
        #expect(planning.futureBlockCount(for: originalTask.id) == 1)
        #expect(caption.hasPrefix("Nachfassen "))

        await performUndo { store.mark(for: originalTask.id) == mark && planStore.assignment(for: originalTask.id) == plannedDay }
        #expect(store.mark(for: originalTask.id) == mark)
        #expect(planStore.assignment(for: originalTask.id) == plannedDay)
    }

    @Test func moveFollowUp_toLaterDay_makesDormant_andRemovesTodaysPlan() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(personName: "Anna", followUp: day(-1)), for: item)
        planStore.assign(item.id, to: today)
        #expect(taskList.waitingState(of: item) == .followUpDue)
        await waiting.moveFollowUp(item, to: day(7))
        #expect(taskList.waitingState(of: item) == .dormant)
        #expect(planStore.assignment(for: item.id) == nil)
        #expect(store.mark(for: item.id)?.followUp == day(7))
        #expect(caption.hasPrefix("Nachfassen "))
    }

    @Test func moveFollowUp_undoRestoresDateAndPlan() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(personName: "Anna", followUp: day(-1)), for: item)
        planStore.assign(item.id, to: today)
        await waiting.moveFollowUp(item, inDays: 7)
        #expect(store.mark(for: item.id)?.followUp == day(7))
        await performUndo { store.mark(for: item.id)?.followUp == day(-1) && planStore.assignment(for: item.id) == today }
        #expect(store.mark(for: item.id)?.followUp == day(-1))
        #expect(planStore.assignment(for: item.id) == today)
    }

    @Test func moveFollowUp_toNone_isAllowed() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(personName: "Anna", followUp: day(3)), for: item)
        await waiting.moveFollowUp(item, to: nil)
        #expect(store.mark(for: item.id)?.followUp == nil)
        #expect(caption == "Ohne Nachfassdatum")
        // Without a follow-up day the task still rests until its own due day.
        #expect(taskList.waitingState(of: item) == .dormant)
    }

    @Test(arguments: [TaskSource.local, .github])
    func clearingRelativeFollowUpKeepsTheMarkAndUndoRestoresTheRule(source: TaskSource) async throws {
        github.tasks[0].blockerLogins = ["anna"]
        github.tasks[0].due = DueDate(year: 2026, month: 11, day: 19)
        taskList.blockerContact = { _ in ("contact:1", "Anna") }
        let (waiting, _) = await system()
        let item = try task(source.isRemote ? "Export" : "Abgabe", source)
        let provider = source.isRemote ? github : local
        let index = try #require(provider.tasks.firstIndex { $0.id == item.id })
        let draft = WaitingDraft(personName: "Anna", friendID: UUID(), note: "Angebot", followUp: today, leadDays: 1)
        let original = store.set(draft, for: item, isGitHubFollowUp: source.isRemote)

        await waiting.moveFollowUp(item, to: nil)
        #expect(caption == "Ohne Nachfassdatum")
        provider.tasks[index].due = DueDate(year: 2026, month: 11, day: 23)
        await taskList.reload(only: [source])
        let cleared = try #require(store.mark(for: item.id))
        #expect(cleared.followUp == nil && cleared.leadDays == (source.isRemote ? 0 : nil))
        #expect(cleared.personName == draft.personName && cleared.friendID == draft.friendID && cleared.note == draft.note)

        await performUndo { store.mark(for: item.id) == original }
        #expect(store.mark(for: item.id) == original)
        await taskList.reload(only: [source])
        #expect(store.mark(for: item.id)?.followUp == day(4))
        #expect(provider.appliedEdits.isEmpty)
    }

    @Test func moveFollowUp_withoutAMark_doesNothing() async throws {
        let (waiting, _) = await system()
        await waiting.moveFollowUp(try task("Fahrrad"), to: day(3))
        #expect(store.marks().isEmpty)
        #expect(undo.notice == nil)
    }

    @Test func newNotice_replacesTheOlderOne() async throws {
        let (waiting, _) = await system()
        let first = try task("Fahrrad"), second = try task("Bericht")
        await waiting.save(WaitingDraft(followUp: day(3)), for: [first], deleteFutureBlocks: false)
        #expect(undo.notice?.title == "Fahrrad")
        await waiting.save(WaitingDraft(followUp: day(3)), for: [second], deleteFutureBlocks: false)
        // One capsule at a time: the newer one replaced the older one.
        #expect(undo.notice?.title == "Bericht")
    }

    // MARK: Marks of vanished tasks

    @Test func removeDetached_undoRestores() async throws {
        let (waiting, _) = await system()
        let item = try task("Export", .github)
        store.set(WaitingDraft(personName: "Mira", followUp: day(3)), for: item)
        var saved = item
        saved.assignees = ["mira"]
        taskList.didSave(saved)
        let mark = try #require(taskList.detachedWaitingMarks.first)
        waiting.removeDetached(mark)
        #expect(store.mark(for: item.id) == nil)
        #expect(caption == "Vermerk entfernt")
        await performUndo { store.mark(for: item.id) != nil }
        #expect(store.mark(for: item.id)?.personName == "Mira")
        #expect(store.mark(for: item.id)?.detachedReason == .handedOver)
    }

    @Test func detachedUndoPreservesReplacementMark() async throws {
        let (waiting, _) = await system()
        let item = try task("Export", .github)
        store.set(WaitingDraft(personName: "Anna"), for: item)
        var saved = item
        saved.assignees = ["mira"]
        taskList.didSave(saved)
        let detached = try #require(taskList.detachedWaitingMarks.first)
        waiting.removeDetached(detached)
        let replacement = store.set(WaitingDraft(personName: "Mira"), for: saved)

        undo.perform()

        #expect(store.mark(for: item.id) == replacement)
        #expect(caption == "Rückgängig nicht möglich")
    }

    @Test func handOverNotice_andDetachedRow_coexist() async throws {
        let (_, _) = await system()
        var notices: [HandedOverNotice] = []
        taskList.onHandedOverNotice = { notices.append($0) }
        let item = try task("Export", .github)
        store.set(WaitingDraft(personName: "Mira", followUp: day(3)), for: item)
        var saved = item
        saved.assignees = ["mira"]
        taskList.didSave(saved)
        // The capsule "Vergeben" appears as before, and the mark stays as a hint row.
        #expect(notices.count == 1)
        #expect(taskList.detachedWaitingMarks.map(\.taskKey) == [item.id.key])
        #expect(store.mark(for: item.id)?.detachedReason == .handedOver)
    }

    // MARK: Editor and selection

    private func entry(for item: TaskItem, waiting: WaitingModel) -> WaitingSheetModel {
        waiting.makeSheetModel(for: WaitingModel.SheetRequest(tasks: [item], skippedRecurring: 0, existing: store.mark(for: item.id)))
    }

    @Test func editorDraft_isAppliedOnlyAfterSave() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        let sheet = entry(for: item, waiting: waiting)
        sheet.personName = "Lea"
        // The editor is open: nothing is written before the save.
        #expect(store.mark(for: item.id) == nil)
        await waiting.applyEditorResult(sheet, isOn: true, task: item, isListed: true)
        #expect(store.mark(for: item.id)?.personName == "Lea")
        #expect(store.mark(for: item.id)?.followUp == day(3))
    }

    @Test func editorDraft_switchedOff_withoutAMark_changesNothing() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        await waiting.applyEditorResult(entry(for: item, waiting: waiting), isOn: false, task: item, isListed: true)
        #expect(store.mark(for: item.id) == nil)
        #expect(undo.notice == nil)
    }

    @Test func editorDraft_switchedOff_endsTheMark() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(personName: "Anna", followUp: day(7)), for: item)
        await waiting.applyEditorResult(entry(for: item, waiting: waiting), isOn: false, task: item, isListed: true)
        #expect(store.mark(for: item.id) == nil)
        #expect(caption == "Zurück im Ablauf")
    }

    @Test func overdueLeadSurvivesSavingAndReopeningWithoutDuplicatingThePlannerRow() async throws {
        local.tasks.append(makeTask("Review", source: .local, due: DueDate(year: 2026, month: 11, day: 15)))
        let (waiting, planning) = await system()
        let item = try task("Review")
        let sheet = entry(for: item, waiting: waiting)
        sheet.choice = .beforeDue(1)
        #expect(store.mark(for: item.id) == nil)
        await waiting.applyEditorResult(sheet, isOn: true, task: item, isListed: true)
        #expect(store.mark(for: item.id)?.followUp == day(-4))
        await taskList.reload()
        await planning.reload()
        let revision = store.revision
        let reopened = entry(for: item, waiting: waiting)
        #expect(reopened.choice == .beforeDue(1))
        #expect(reopened.followUp == day(-4))
        #expect(reopened.pickedDate == day(1))
        #expect(taskList.followUpItems.map(\.id) == [item.id])
        #expect(taskList.waitingBadge(for: item)?.text.hasPrefix("Nachfassen seit ") == true)
        #expect(planning.overdue.filter { $0.id == item.id }.count == 1)
        #expect(!planning.followUps.contains { $0.id == item.id })
        await waiting.applyEditorResult(reopened, isOn: true, task: item, isListed: true)
        #expect(store.revision == revision)
        #expect(local.appliedEdits.isEmpty)
    }

    @Test func reloadCorrectsOnlyRelativeMarksAndKeepsRemoteOverrides() async throws {
        github.tasks[0].blockerLogins = ["alex"]
        github.tasks[0].due = DueDate(year: 2026, month: 11, day: 17)
        let issue = github.tasks[0]
        // A previously clamped relative mark still carries its original lead.
        store.set(WaitingDraft(followUp: today, leadDays: 3), for: issue, isGitHubFollowUp: true)
        let (waiting, _) = await system()
        #expect(store.mark(for: issue.id)?.followUp == day(-4))
        for override in [day(5), nil] {
            await waiting.moveFollowUp(issue, to: override)
            await taskList.reload()
            let mark = try #require(store.mark(for: issue.id))
            #expect(mark.leadDays == 0 && mark.followUp == override)
            let reopened = entry(for: issue, waiting: waiting)
            #expect(reopened.draft.followUp == override && reopened.draft.leadDays == nil)
        }
        #expect(github.appliedEdits.isEmpty && github.createdDrafts.isEmpty && github.deleted.isEmpty)
    }

    @Test func editorDraft_unchanged_writesNothing() async throws {
        let (waiting, _) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(personName: "Anna", followUp: day(7)), for: item)
        await waiting.applyEditorResult(entry(for: item, waiting: waiting), isOn: true, task: item, isListed: true)
        #expect(undo.notice == nil)
    }

    @Test func editorDraft_canDeleteBlocksWithoutChangingTheMark() async throws {
        let (waiting, planning) = await system()
        let item = try task("Fahrrad")
        store.set(WaitingDraft(personName: "Anna", followUp: day(7)), for: item)
        _ = try blocks.createBlock(for: item, start: at(19, 9), minutes: 60)
        let sheet = entry(for: item, waiting: waiting)
        #expect(!sheet.deletesBlocks)
        sheet.deleteFutureBlocks = true
        #expect(planning.futureBlockCount(for: item.id) == 1)
        await waiting.applyEditorResult(sheet, isOn: true, task: item, isListed: true)
        #expect(planning.futureBlockCount(for: item.id) == 0)
        #expect(store.mark(for: item.id)?.personName == "Anna")
        #expect(undo.notice == nil)
    }

    @Test func editorDraft_removingTheDueDateReleasesTheDayWithoutRewritingTheMark() async throws {
        let (waiting, planning) = await system()
        var item = try task("Heute fällig")
        store.set(WaitingDraft(personName: "Anna", followUp: day(7)), for: item)
        planStore.assign(item.id, to: today)
        _ = try blocks.createBlock(for: item, start: at(19, 9), minutes: 60)
        let sheet = entry(for: item, waiting: waiting)
        item.due = nil
        sheet.updateEditorDue(item.due)
        await waiting.applyEditorResult(sheet, isOn: true, task: item, isListed: true)
        #expect(planStore.assignment(for: item.id) == nil)
        #expect(planning.futureBlockCount(for: item.id) == 1)
        #expect(store.mark(for: item.id)?.personName == "Anna")
        #expect(undo.notice == nil)
    }

    @Test func editorDraft_notAppliedWhenTheTaskLeftTheLists() async throws {
        let (waiting, _) = await system()
        let item = try task("Export", .github)
        let sheet = entry(for: item, waiting: waiting)
        await waiting.applyEditorResult(sheet, isOn: true, task: item, isListed: false)
        #expect(store.mark(for: item.id) == nil)
    }

    @Test(arguments: [false, true])
    func bulk_onlyDeletesBlocksOfRestingTasksOnRequest(deleteBlocks: Bool) async throws {
        let (waiting, planning) = await system()
        let resting = try task("Fahrrad")
        let active = try task("Heute fällig")
        _ = try blocks.createBlock(for: resting, start: at(19, 9), minutes: 60)
        _ = try blocks.createBlock(for: active, start: at(19, 11), minutes: 60)
        let sheet = waiting.makeSheetModel(for: WaitingModel.SheetRequest(
            tasks: [resting, active], skippedRecurring: 0, existing: nil))
        sheet.choice = .days(3)
        if deleteBlocks { sheet.deleteFutureBlocks = true }
        await waiting.save(sheet.draft, for: sheet.tasks, deleteFutureBlocks: sheet.deletesBlocks)
        #expect(planning.futureBlockCount(for: resting.id) == (deleteBlocks ? 0 : 1))
        #expect(planning.futureBlockCount(for: active.id) == 1)
    }

    @Test func bulk_setsMarkForAllButRecurring() async throws {
        let (waiting, _) = await system()
        // The caller (`requestSheet(forAll:)`) already left the repeating task out and counted it.
        let request = WaitingModel.SheetRequest(tasks: [try task("Fahrrad"), try task("Abgabe")], skippedRecurring: 1, existing: nil)
        let sheet = waiting.makeSheetModel(for: request)
        #expect(sheet.skippedText == "1 wiederkehrende Aufgabe wird übersprungen")
        await waiting.save(sheet.draft, for: sheet.tasks, deleteFutureBlocks: false)
        #expect(store.mark(for: id("Abgabe"))?.followUp == day(-2))
        #expect(store.mark(for: id("Fahrrad"))?.followUp == day(3))
        #expect(store.mark(for: id("Bericht")) == nil)
    }

    @Test(arguments: [false, true])
    func bulk_expandingBlockDeletionRequiresNewConsent(confirmAgain: Bool) async throws {
        let (waiting, planning) = await system()
        let undated = try task("Fahrrad")
        let dueTomorrow = try task("Abgabe")
        _ = try blocks.createBlock(for: undated, start: at(19, 9), minutes: 60)
        _ = try blocks.createBlock(for: dueTomorrow, start: at(19, 11), minutes: 60)
        let sheet = waiting.makeSheetModel(for: WaitingModel.SheetRequest(
            tasks: [undated, dueTomorrow], skippedRecurring: 0, existing: nil))
        sheet.deleteFutureBlocks = true
        #expect(sheet.deletesBlocks && !sheet.rests(withDue: dueTomorrow.due))

        sheet.choice = .days(3)
        if confirmAgain { sheet.deleteFutureBlocks = true }
        await waiting.save(sheet.draft, for: sheet.tasks, deleteFutureBlocks: sheet.deletesBlocks)
        for item in sheet.tasks {
            #expect(store.mark(for: item.id)?.followUp == day(3))
            #expect(planning.futureBlockCount(for: item.id) == (confirmAgain ? 0 : 1))
        }
    }

    @Test func bulk_oneUndoRestoresAll() async throws {
        let (waiting, _) = await system()
        let sheet = waiting.makeSheetModel(for: WaitingModel.SheetRequest(
            tasks: [try task("Fahrrad"), try task("Bericht")], skippedRecurring: 0, existing: nil))
        await waiting.save(sheet.draft, for: sheet.tasks, deleteFutureBlocks: false)
        #expect(caption == "Wartet")
        #expect(undo.notice?.title == "2 Aufgaben")
        await performUndo { store.mark(for: id("Fahrrad")) == nil && store.mark(for: id("Bericht")) == nil }
        #expect(store.mark(for: id("Fahrrad")) == nil)
        #expect(store.mark(for: id("Bericht")) == nil)
    }
}
