import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The day planner in the app: acceptance tests AT-14 to AT-21 and the evidence for A10 (plan 2026-12-12, "Abnahmetests").
/// The day is the one of the mockups: Wednesday 18.11.2026, now 08:30, work 09:00–18:00, lunch 12:00–13:00, buffer 10 minutes,
/// a locked appointment 10:00–10:30 and the dentist 16:00–17:00, six open tasks planned for the day.
@MainActor
struct DayPlannerFlowTests {
    let container: ModelContainer
    let settings: AppSettings
    let calendarStore = FakeCalendarStore()
    let local: FakeTaskProvider
    let taskList: TaskListModel
    let planStore: PlanStore
    let blocks: BlockPlanner
    let store: SuggestionStore
    let responder = FakePlanResponder()
    let calendar = testCalendar()
    let today = PlanDay(year: 2026, month: 11, day: 18)
    let planning: PlanningModel
    let planner: AIPlanner
    let dayPlanner: DayPlanner

    static func taskID(_ number: Int) -> TaskID { TaskID(source: .local, rawValue: "\(number)") }

    private static func item(_ number: Int, _ title: String, minutes: Int, priority: Priority, due: DueDate? = nil) -> TaskItem {
        TaskItem(id: taskID(number), title: title, notes: nil, due: due, priority: priority, estimateMinutes: minutes,
                        isCompleted: false, container: TaskContainer(id: "local", name: "local", colorHex: nil), url: nil,
                        version: "1", editableFields: [.title, .notes, .due, .priority])
    }

    init() async throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        settings.planCalendarID = "plan"
        settings.bufferMinutes = 10
        let calendar = testCalendar()
        let noon = DueDate(year: 2026, month: 11, day: 18, hour: 12, minute: 0)
        local = FakeTaskProvider(source: .local, tasks: [
            Self.item(1, "Angebot Müller prüfen", minutes: 60, priority: .p1, due: noon),
            Self.item(2, "Konzept Onboarding", minutes: 90, priority: .p2),
            Self.item(3, "Code-Review PR 412", minutes: 60, priority: .p2),
            Self.item(4, "E-Mails beantworten", minutes: 30, priority: .p3),
            Self.item(5, "Quartalsbericht lesen", minutes: 120, priority: .p3),
            Self.item(6, "Reisekosten einreichen", minutes: 30, priority: .p3),
        ])
        taskList = TaskListModel(providers: [local], now: { calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 8, minute: 30))! },
                                 calendar: calendar)
        planStore = PlanStore(context: container.mainContext)
        blocks = BlockPlanner(store: calendarStore, planStore: planStore, links: EventLinkStore(context: container.mainContext),
                              settings: settings, calendar: calendar)
        store = SuggestionStore(context: container.mainContext)
        let now = { calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 8, minute: 30))! }
        planning = PlanningModel(taskList: taskList, calendarStore: calendarStore, reminderStore: FakeAccessStore(),
                                 planStore: planStore, efforts: RecurringEffortStore(context: container.mainContext),
                                 blocks: blocks, settings: settings, marks: EventMarkStore(context: container.mainContext),
                                 suggestions: store, now: now, calendar: calendar)
        planner = AIPlanner(responder: responder, model: { "gpt-test" }, planning: planning, store: store)
        dayPlanner = DayPlanner(planning: planning, planner: planner, store: store)

        var locked = CalendarEvent(id: "locked", externalID: nil, calendarID: "locked", title: "Team-Jour-fixe", start: at(10, 0),
                                   end: at(10, 30), isAllDay: false, url: nil, isBusy: true, version: "1")
        locked.isEditable = false
        let dentist = CalendarEvent(id: "dentist", externalID: nil, calendarID: "work", title: "Zahnarzt", start: at(16, 0),
                                    end: at(17, 0), isAllDay: false, url: nil, isBusy: true, version: "1")
        calendarStore.storedEvents = [locked, dentist]
        await taskList.reload()
        for number in 1...6 { planStore.assign(Self.taskID(number), to: today) }
        let high: [Int] = [1, 2, 3, 5]
        for number in high { planning.taskLoads.setManual(.high, for: Self.taskID(number)) }
        planning.taskLoads.setManual(.low, for: Self.taskID(4))
        planning.scope = .day
        planning.anchor = today
        await planning.reload()
    }

    @Test func measuredHistoryRecomputesTheNetDurationOnlyAfterATap() async throws {
        let task = local.tasks[2]
        local.tasks = [task]
        await taskList.reload()
        let yesterday = at(9, 0).addingTimeInterval(-86_400)
        _ = try calendarStore.createBlock(BlockDraft(title: task.title, start: yesterday,
                                                      end: yesterday.addingTimeInterval(30 * 60), taskID: task.id), in: "plan")
        let focus = FocusStore(context: container.mainContext)
        let now = at(8, 30)
        let tracker = EffortTracker(store: focus, blocks: blocks, calendarStore: calendarStore, settings: settings, now: { now })
        planner.expectedMinutes = { tracker.expectedMinutes(for: $0) }
        for index in 1...3 {
            focus.add(EffortSampleRecord(taskKey: "local:sample-\(index)", source: .local, labels: [],
                                         estimateMinutes: 30, actualMinutes: 45, method: .blocks,
                                         completedAt: now.addingTimeInterval(TimeInterval(-index * 86_400))))
        }
        settings.effortHistoryInPlanning = false
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let original = try #require(dayPlanner.openBatch(on: today))
        let first = try #require(original.suggestions.first { $0.taskKey == task.id.key })
        #expect(first.minutes == 30)
        #expect(!first.reason.contains(DayPlanText.historyAdjustment))
        #expect(!dayPlanner.isOutdated(original))

        settings.effortHistoryInPlanning = true
        #expect(dayPlanner.offersRecompute(original))
        #expect(dayPlanner.runCount == 1)
        #expect(planner.makeInput(scope: .day, only: [task.id]).tasks.first?.remainingMinutes == 30)
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        let adjusted = try #require(dayPlanner.openBatch(on: today))
        let suggestion = try #require(adjusted.suggestions.first { $0.taskKey == task.id.key })
        #expect(suggestion.minutes == 60)
        #expect(suggestion.reason.hasPrefix(DayPlanText.historyAdjustment))
        #expect(suggestion.reasonCode == first.reasonCode)
        let bar = try #require(planning.facts(for: suggestion).bar)
        #expect(bar.total == 90 && bar.planned == 30 && bar.suggested == 60 && bar.open == 0)
        #expect(!dayPlanner.isOutdated(adjusted))
        #expect(local.tasks.first?.estimateMinutes == 60)
        settings.effortHistoryInPlanning = false
        #expect(dayPlanner.isOutdated(adjusted))
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        let restored = try #require(dayPlanner.openBatch(on: today))
        #expect(restored.basis == original.basis)
        #expect(restored.suggestions.first?.minutes == 30)
        #expect(restored.suggestions.first?.reason == first.reason)
    }

    @Test(arguments: [true, false], [true, false])
    func acceptingRechecksWorkCoveredOutsideTheProposedSlot(single: Bool, historyEnabled: Bool) async throws {
        let task = local.tasks[2]
        let other = local.tasks[3]
        local.tasks = [task, other]
        await taskList.reload()
        settings.effortHistoryInPlanning = historyEnabled
        planner.expectedMinutes = { _ in [task.id.key: 45] }
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let batch = try #require(dayPlanner.openBatch(on: today))
        let suggestion = try #require(batch.suggestions.first { $0.taskKey == task.id.key })
        let minutes = historyEnabled ? 45 : 60
        #expect(suggestion.minutes == minutes)
        // The entire proposed slot is still free. Another device reserved the work yesterday.
        let start = at(9, 0).addingTimeInterval(-86_400)
        calendarStore.storedEvents.append(CalendarEvent(
            id: "prior", externalID: nil, calendarID: "plan", title: task.title, start: start,
            end: start.addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: false,
            url: TaskLinkURL.make(task.id), isBusy: true, version: "1"))

        let outcome = if single { await dayPlanner.accept(suggestion) } else { await dayPlanner.apply(day: today) }
        let result = try #require(outcome)
        #expect(result.applied == (single ? 0 : 1))
        #expect(result.failed.map(\.taskKey) == [task.id.key])
        #expect(result.failed.first?.code == UnscheduledCode.failedOnApply)
        #expect(result.failed.first?.reason == DayPlanText.failedOnApplyReason(PlanViolation.Reason.noRemainingEffort.text))
        #expect(result.failed.first?.adjustedRemainingMinutes == 0)
        #expect(result.announcement.contains(PlanViolation.Reason.noRemainingEffort.text))
        #expect(!result.announcement.contains(DayPlanText.appliedAnnouncement))
        if single {
            let entry = try #require(dayPlanner.openBatch(on: today)?.unscheduled.first)
            #expect(entry.adjustedRemainingMinutes == 0)
            #expect(planning.facts(for: entry, on: today).effort?.contains(CapacityText.duration(0)) == true)
        }
        #expect(calendarStore.writes.count == (single ? 0 : 1))
        #expect(calendarStore.storedEvents.filter { $0.url == TaskLinkURL.make(task.id) }.map(\.id) == ["prior"])
        let applied = planning.appliedPlans.plan(on: today)?.blocks.map(\.taskKey) ?? []
        #expect(applied == (single ? [] : [other.id.key]))
        #expect(responder.calls.isEmpty)
    }

    @Test func acceptingKeepsWorkAboveTheNominalEstimateWhenHistoryIsEnabled() async throws {
        let task = local.tasks[2]
        local.tasks = [task]
        await taskList.reload()
        settings.effortHistoryInPlanning = true
        planner.expectedMinutes = { _ in [task.id.key: 90] }
        let start = at(9, 0).addingTimeInterval(-86_400)
        calendarStore.storedEvents.append(CalendarEvent(
            id: "prior", externalID: nil, calendarID: "plan", title: task.title, start: start,
            end: start.addingTimeInterval(60 * 60), isAllDay: false, url: TaskLinkURL.make(task.id), isBusy: true, version: "1"))
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let suggestion = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        #expect(suggestion.minutes == 30)
        let result = await dayPlanner.accept(suggestion)
        #expect(result?.applied == 1)
        #expect(calendarStore.writes == [.createBlock])
    }

    @Test func acceptingKeepsThePreviewWhenCalendarAccessIsRevoked() async throws {
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let suggestion = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        calendarStore.calendarAccessState = .writeOnly
        let result = await dayPlanner.accept(suggestion)
        #expect(result?.applied == 0)
        #expect(calendarStore.writes.isEmpty)
        #expect(dayPlanner.openBatch(on: today)?.suggestions.contains(suggestion) == true)
    }

    @Test func manuallyResizedBlockSurvivesNewHistoryAndApply() async throws {
        let task = local.tasks[2]
        local.tasks = [task]
        await taskList.reload()
        settings.effortHistoryInPlanning = true
        planner.expectedMinutes = { _ in [task.id.key: 45] }
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let suggestion = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        #expect(suggestion.minutes == 45)
        let error = await planner.moveSuggestion(suggestion, day: today, start: 9 * 60, minutes: 25)
        try #require(error == nil)
        planner.expectedMinutes = { _ in [task.id.key: 90] }
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        let batch = try #require(dayPlanner.openBatch(on: today))
        let kept = try #require(batch.suggestions.first)
        #expect(kept.minutes == 25)
        #expect(kept.adjustedTotalMinutes == 90)
        #expect(kept.reason == DayPlanText.manualBlockReason(adjusted: true))
        #expect(planning.facts(for: kept).bar?.open == 65)
        #expect(!dayPlanner.isOutdated(batch))
        settings.effortHistoryInPlanning = false
        #expect(dayPlanner.isOutdated(batch))
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        let unadjusted = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        #expect(unadjusted.minutes == 25)
        #expect(unadjusted.adjustedTotalMinutes == nil)
        #expect(unadjusted.reason == DayPlanText.manualBlockReason(adjusted: false))
        #expect(planning.facts(for: unadjusted).bar?.open == 35)
        _ = await dayPlanner.apply(day: today)
        #expect(written()[task.id.key] == "09:00+25")
        #expect(responder.calls.isEmpty)
    }

    @Test(arguments: [true, false])
    func resetAfterRecomputeRestoresPlacementReason(historyEnabled: Bool) async throws {
        let task = local.tasks[2]
        local.tasks = [task]
        await taskList.reload()
        settings.effortHistoryInPlanning = true
        planner.expectedMinutes = { _ in [task.id.key: 45] }
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let original = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        let error = await planner.moveSuggestion(original, day: today, start: 9 * 60, minutes: 25)
        try #require(error == nil)
        settings.effortHistoryInPlanning = historyEnabled
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        let moved = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        #expect(moved.reason == DayPlanText.manualBlockReason(adjusted: historyEnabled))
        await planner.resetSuggestion(moved)
        let restored = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        #expect(!restored.isMovedByUser)
        #expect(restored.position == original.position)
        let base = String(original.reason.dropFirst(DayPlanText.historyAdjustment.count + 1))
        #expect(restored.reason == (historyEnabled ? original.reason : base))
    }

    @Test(arguments: [true, false])
    func dailyHistoryUsesThePlannedOccurrenceInsteadOfTodaysBlocks(historyEnabled: Bool) async throws {
        let tomorrow = today.adding(days: 1, calendar: calendar)
        var task = Self.item(7, "Daily", minutes: 60, priority: .p2)
        task.recurrence = Recurrence(rule: .daily(interval: 1), start: today, end: nil, count: nil)
        local.tasks = [task]
        await taskList.reload()
        await planning.setRecurringEffort(60, task: task.id, day: today, forAll: true)
        _ = try calendarStore.createBlock(BlockDraft(title: task.title, start: at(9, 0), end: at(10, 0), taskID: task.id),
                                          in: "plan")
        planStore.assign(task.id, to: tomorrow)
        planning.anchor = tomorrow
        settings.effortHistoryInPlanning = historyEnabled
        let key = task.id.key
        planner.expectedMinutes = { _ in [key: 45] }
        await dayPlanner.propose(day: tomorrow, trigger: .simulatedForTests)
        #expect(planning.blockedMinutesByTask[task.id] == 60)
        let batch = try #require(dayPlanner.openBatch(on: tomorrow))
        let suggestion = try #require(batch.suggestions.first { $0.taskKey == key })
        #expect(suggestion.minutes == (historyEnabled ? 45 : 60))
        #expect(planning.facts(for: suggestion).bar?.planned == 0)
        #expect(!dayPlanner.isOutdated(batch))
        let result = await dayPlanner.accept(suggestion)
        #expect(result?.applied == 1)
        #expect(result?.failed.isEmpty == true)
    }

    @Test(arguments: [0, 30])
    func completedMondayDoesNotCoverWednesdaysLocalOccurrence(preparation: Int) async throws {
        let monday = today.adding(days: -2, calendar: calendar)
        let tuesday = today.adding(days: -1, calendar: calendar)
        let completedAt = monday.date(wallMinutes: 660, calendar: calendar)
        let provider = LocalTaskProvider(context: container.mainContext, calendar: calendar, now: { completedAt })
        let rule = Recurrence(rule: .weekly(interval: 1, weekdays: [2, 4]), start: monday, end: nil, count: 2)
        let due = DueDate(year: monday.year, month: monday.month, day: monday.day, hour: 16)
        let task = try await provider.create(TaskDraft(title: "Review", due: due, recurrence: rule))
        await taskList.register(provider)
        planning.efforts.setForAll(90, task: task.id, from: monday)
        try blocks.createBlock(for: task, start: monday.date(wallMinutes: 540, calendar: calendar), minutes: 90)
        let advanced = try #require(await taskList.complete(task.id))
        #expect(advanced.recurrence?.start == today)
        if preparation > 0 {
            try blocks.createBlock(for: advanced, start: tuesday.date(wallMinutes: 540, calendar: calendar), minutes: preparation)
        }

        settings.effortHistoryInPlanning = false
        planner.expectedMinutes = { _ in [task.id.key: 75] }
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        #expect(planning.blockedMinutesByTask[task.id, default: 0] == preparation)
        #expect(planning.loadedBlockedMinutes(of: task.id, on: today) == preparation)
        #expect(planning.blockedMinutes(of: task.id, on: today) == preparation)
        let batch = try #require(dayPlanner.openBatch(on: today))
        let suggestion = try #require(batch.suggestions.first { $0.taskKey == task.id.key })
        #expect(suggestion.minutes == 90 - preparation)
        #expect(planning.facts(for: suggestion).bar?.planned == preparation)
        #expect(!dayPlanner.isOutdated(batch))
        let week = try await DeadlineCapacityService(planning: planning).weekOverview(start: monday)
        #expect(week.row(for: task.id)?.occurrenceMinutes == suggestion.minutes)

        settings.effortHistoryInPlanning = true
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        let adjusted = try #require(dayPlanner.openBatch(on: today)?.suggestions.first { $0.taskKey == task.id.key })
        #expect(adjusted.minutes == 75 - preparation)
        #expect(planning.facts(for: adjusted).bar?.planned == preparation)
    }

    @Test func cancelledWorkDoesNotReduceThePreviewOrPreventAcceptance() async throws {
        let task = local.tasks[2]
        local.tasks = [task]
        await taskList.reload()
        var cancelled = CalendarEvent(id: "cancelled", externalID: nil, calendarID: "plan", title: task.title,
                                      start: at(9, 0), end: at(10, 0), isAllDay: false, url: TaskLinkURL.make(task.id),
                                      isBusy: true, version: "1")
        cancelled.isCancelled = true
        calendarStore.storedEvents.append(cancelled)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let suggestion = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        #expect(suggestion.minutes == 60)
        #expect(planning.facts(for: suggestion).bar?.planned == 0)
        #expect(planning.blockedMinutesByTask[task.id] == nil)
        let result = await dayPlanner.apply(day: today)
        #expect(result?.applied == 1)
        #expect(result?.announcement == DayPlanText.appliedAnnouncement)
        #expect(calendarStore.writes == [.createBlock])
        #expect(calendarStore.storedEvents.contains(cancelled))
    }

    @Test(arguments: [true, false])
    func unplacedWorkUsesTheOccurrenceRemainderWithoutAnAdjustment(historyEnabled: Bool) async throws {
        let tomorrow = today.adding(days: 1, calendar: calendar)
        var task = Self.item(7, "Weekly", minutes: 60, priority: .p2)
        task.recurrence = Recurrence(rule: .weekly(interval: 1, weekdays: [5]),
                                     start: tomorrow.adding(days: -7, calendar: calendar), end: nil, count: nil)
        local.tasks = [task]
        await taskList.reload()
        await planning.setRecurringEffort(60, task: task.id, day: today, forAll: true)
        await planning.setRecurringEffort(120, task: task.id, day: tomorrow, forAll: false)
        calendarStore.storedEvents.append(CalendarEvent(
            id: "preparation", externalID: nil, calendarID: "plan", title: task.title, start: at(9, 0),
            end: at(9, 30), isAllDay: false, url: TaskLinkURL.make(task.id), isBusy: true, version: "1"))
        planStore.assign(task.id, to: tomorrow)
        planStore.setOverride(.hours(WorkHours(startMinutes: 540, endMinutes: 600)), on: tomorrow)
        planning.anchor = tomorrow
        settings.effortHistoryInPlanning = historyEnabled
        await dayPlanner.propose(day: tomorrow, trigger: .simulatedForTests)
        let batch = try #require(dayPlanner.openBatch(on: tomorrow))
        let entry = try #require(batch.unscheduled.first { $0.taskKey == task.id.key })
        #expect(entry.adjustedRemainingMinutes == 90)
        #expect(!entry.reason.contains(DayPlanText.historyAdjustment))
        let summary = DayPlanText.leftOutLine(count: 1, firstTitle: task.title, minutes: 90)
        var legacy = entry
        legacy.adjustedRemainingMinutes = nil
        let reads = calendarStore.readCount
        for item in [entry, legacy] {
            #expect(DayPlanText.leftOutSummary([item], planning: planning, on: tomorrow) == summary)
            #expect(planning.facts(for: item, on: tomorrow).effort?.contains(CapacityText.duration(90)) == true)
        }
        #expect(calendarStore.readCount == reads)
        #expect(calendarStore.writes.isEmpty)
        await planning.setRecurringEffort(150, task: task.id, day: tomorrow, forAll: false)
        #expect(DayPlanText.leftOutSummary([entry], planning: planning, on: tomorrow) == summary)
        #expect(planning.facts(for: entry, on: tomorrow).effort?.contains(CapacityText.duration(90)) == true)
        #expect(planning.facts(for: legacy, on: tomorrow).effort?.contains(CapacityText.duration(120)) == true)
    }

    @Test func rejectingAdjustedWorkShowsNetMinutesInSummaryAndDetails() async throws {
        let task = local.tasks[2]
        local.tasks = [task]
        await taskList.reload()
        let yesterday = at(9, 0).addingTimeInterval(-86_400)
        _ = try calendarStore.createBlock(BlockDraft(title: task.title, start: yesterday,
                                                      end: yesterday.addingTimeInterval(15 * 60), taskID: task.id), in: "plan")
        settings.effortHistoryInPlanning = true
        planner.expectedMinutes = { _ in [task.id.key: 45] }
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let suggestion = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        #expect(suggestion.minutes == 30)
        await dayPlanner.reject(suggestion)
        let batch = try #require(dayPlanner.openBatch(on: today))
        let entry = try #require(batch.unscheduled.first)
        #expect(entry.adjustedRemainingMinutes == 30)
        let summary = DayPlanText.leftOutSummary(batch.unscheduled, planning: planning, on: today)
        #expect(summary == DayPlanText.leftOutLine(count: 1, firstTitle: task.title, minutes: 30))
        #expect(planning.facts(for: entry).effort?.contains(CapacityText.duration(30)) == true)
        planner.expectedMinutes = { _ in [task.id.key: 90] }
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        let refreshed = try #require(dayPlanner.openBatch(on: today))
        #expect(refreshed.suggestions.isEmpty)
        #expect(refreshed.unscheduled.first?.adjustedRemainingMinutes == 75)
        #expect(!dayPlanner.isOutdated(refreshed))

        planner.expectedMinutes = { _ in [task.id.key: 60] }
        for enabled in [true, false] {
            settings.effortHistoryInPlanning = enabled
            await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
            let current = try #require(dayPlanner.openBatch(on: today))
            let rejected = try #require(current.unscheduled.first)
            #expect(rejected.adjustedRemainingMinutes == 45)
            let line = DayPlanText.leftOutSummary(current.unscheduled, planning: planning, on: today)
            #expect(line == DayPlanText.leftOutLine(count: 1, firstTitle: task.title, minutes: 45))
            #expect(planning.facts(for: rejected).effort?.contains(CapacityText.duration(45)) == true)
            #expect(!dayPlanner.isOutdated(current))
        }

        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let nominal = try #require(dayPlanner.openBatch(on: today)?.suggestions.first)
        await dayPlanner.reject(nominal)
        #expect(dayPlanner.openBatch(on: today)?.unscheduled.first?.adjustedRemainingMinutes == 45)
    }

    @Test func changedHistoryInvalidatesThePreviewAndExplainsUnplacedWork() async throws {
        let task = Self.item(3, "Synthetic", minutes: 120, priority: .p2)
        local.tasks = [task]
        await taskList.reload()
        settings.effortHistoryInPlanning = true
        planner.expectedMinutes = { _ in [task.id.key: 60] }
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let batch = try #require(dayPlanner.openBatch(on: today))
        #expect(batch.suggestions.first?.minutes == 60)
        planner.expectedMinutes = { _ in [task.id.key: 240] }
        #expect(dayPlanner.isOutdated(batch))
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        let updated = try #require(dayPlanner.openBatch(on: today))
        let entry = try #require(updated.unscheduled.first { $0.taskKey == task.id.key })
        #expect(entry.adjustedRemainingMinutes == 240)
        #expect(entry.reason.hasPrefix(DayPlanText.historyAdjustment))
        #expect(!dayPlanner.isOutdated(updated))
    }

    @Test func visibleRepeatsAndOverdueWorkParticipateWithoutCapacityEntries() async throws {
        local.tasks = (7...10).map { number in
            let day = number < 9 ? 18 : 17
            var item = Self.item(number, "Repeat", minutes: 15, priority: .p2,
                                 due: DueDate(year: 2026, month: 11, day: day))
            item.estimateMinutes = nil
            item.recurrence = Recurrence(rule: .daily(interval: 1), start: today, end: nil, count: nil)
            return item
        }
        await taskList.reload()
        await planning.setRecurringEffort(30, task: Self.taskID(7), day: today, forAll: true)
        await planning.reload()
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let batch = try #require(store.batches().first { $0.origin == .rules })
        let keys = Set(batch.suggestions.map(\.taskKey) + batch.unscheduled.map(\.taskKey))
        #expect(keys == Set(local.tasks.map { $0.id.key }))
        #expect(batch.suggestions.first { $0.taskKey == Self.taskID(7).key }?.minutes == 30)
        #expect(batch.suggestions.first { $0.taskKey == Self.taskID(8).key }?.minutes == planning.defaultTaskMinutes)
    }

    @Test func waitingPreviewUsesRealPlacementsAndPreservesManualBlock() async throws {
        let task = local.tasks[0]
        let mark = WaitingMarkValue(taskKey: task.id.key, personName: "Anna", friendID: nil, note: "Private", followUp: today,
                                    createdAt: testNow(), updatedAt: testNow(), title: task.title, containerName: "Local",
                                    urlString: nil, detachedSince: nil, detachedReason: nil, detachedDetail: "", since: today)
        taskList.waitingInputs = { [mark] }
        await taskList.reload()
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let batch = try #require(store.batches().first)
        #expect(batch.waitingKeys == [task.id.key])
        #expect(!batch.suggestions.contains { $0.taskKey == task.id.key })
        let eligible = Set(local.tasks.dropFirst().map { $0.id.key })
        let short = batch.alternatives(on: today, freeMinutes: 239, eligible: eligible)
        let long = batch.alternatives(on: today, freeMinutes: 240, eligible: eligible)
        #expect(short.count == 2 && long.count > 2)
        #expect(long.allSatisfy { batch.suggestions.contains($0) && eligible.contains($0.taskKey) })
        #expect(!dayPlanner.isOutdated(batch))
        #expect(written().isEmpty)
        await planning.createBlock(for: task, start: at(9, 0), minutes: 30)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        #expect(written()[task.id.key] == "09:00+30")
        #expect(taskList.waitingMarks[task.id.key]?.followUp == today)
        #expect(taskList.items.first { $0.id == task.id }?.due == task.due)
    }

    @Test func spaciousDayFillsGapsFromUnassignedTasksOnly() async throws {
        local.tasks = Array(local.tasks.prefix(1))
        local.tasks[0].blockerLogins = []
        local.tasks += (7...11).map { Self.item($0, "Extra \($0)", minutes: 20, priority: .p2) }
        planStore.assign(Self.taskID(11), to: today.adding(days: 1, calendar: calendar))
        await taskList.reload()
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let batch = try #require(store.batches().first)
        #expect(Set(batch.suggestions.map(\.taskKey)) == Set((7...10).map { Self.taskID($0).key }))
        #expect(!dayPlanner.isOutdated(batch))
        #expect(written().isEmpty)
        #expect(planStore.assignments(in: today...today).keys.allSatisfy { !batch.taskKeys.contains($0.key) })
    }

    @Test func onlyBlockedTaskRemainsVisibleUntilDependencyCloses() async throws {
        local.tasks = Array(local.tasks.prefix(1))
        local.tasks[0].blockerLogins = []
        local.tasks[0].openBlockerReferences = ["demo/test#42 · Reference run"]
        await taskList.reload()
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let batch = try #require(store.batches().first)
        #expect(batch.waitingKeys == ["local:1"])
        #expect(batch.suggestions.isEmpty && !batch.isEmpty)
        await planner.plan(scope: .day, anchor: today)
        let ai = try #require(store.batches().first { $0.origin == .ai })
        #expect(ai.waitingKeys == batch.waitingKeys && ai.suggestions.isEmpty)
        #expect(responder.calls.isEmpty)
        local.tasks[0].blockerLogins = nil
        local.tasks[0].openBlockerReferences = nil
        await taskList.reload()
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        #expect(plan()["local:1"] != nil)
        #expect(written().isEmpty)
    }

    private func at(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: hour, minute: minute))!
    }

    /// "09:00" style text of a suggestion's start.
    private func clock(_ minutes: Int?) -> String { String(format: "%02d:%02d", (minutes ?? 0) / 60, (minutes ?? 0) % 60) }

    private func plan() -> [String: String] {
        let batch = store.batches().first { $0.origin == .rules }
        return Dictionary(uniqueKeysWithValues: (batch?.suggestions ?? []).map { ($0.taskKey, "\(clock($0.startMinutes))+\($0.minutes ?? 0)") })
    }

    /// The blocks of the plan calendar by task key: "09:00+30".
    private func written() -> [String: String] {
        var result: [String: String] = [:]
        for event in calendarStore.storedEvents {
            guard let id = event.url.flatMap(TaskLinkURL.parse) else { continue }
            let start = calendar.dateComponents([.hour, .minute], from: event.start)
            result[id.key] = String(format: "%02d:%02d+%d", start.hour ?? 0, start.minute ?? 0, Int(event.end.timeIntervalSince(event.start) / 60))
        }
        return result
    }

    private let expectedPlan = [
        "local:4": "09:00+30", "local:1": "10:40+60", "local:2": "13:00+90", "local:3": "14:30+60", "local:6": "17:10+30",
    ]

    // MARK: A10, plan Task 3.0

    @Test func acceptAll_ofAHandBuiltBatch_needsNoAI() async throws {
        let suggestion = PlanSuggestion(id: UUID(), kind: .block, taskKey: "local:4", title: "E-Mails beantworten", day: today,
                                        startMinutes: 9 * 60, minutes: 30, reason: "von Hand gebaut")
        store.replace(with: SuggestionBatch(id: UUID(), scope: .day, days: [today], createdAt: .now, suggestions: [suggestion],
                                            unscheduled: [], risks: [], estimates: [:]))
        await planning.reload()
        await planner.acceptAll(scope: .day)
        #expect(written() == ["local:4": "09:00+30"])
        #expect(responder.calls.isEmpty)
        #expect(store.batches().allSatisfy { $0.suggestions.isEmpty })
    }

    // MARK: AT-14 only on a tap

    @Test func nothingIsPlannedWithoutATap() async throws {
        let events = calendarStore.storedEvents
        func expectQuiet() {
            #expect(dayPlanner.runCount == 0)
            #expect(!store.batches().contains { $0.origin == .rules })
            #expect(calendarStore.storedEvents == events)
        }
        await planning.reload()
        expectQuiet()
        // The app becoming active reloads the lists and the plan (TagwerkApp, scene phase .active).
        await taskList.reload()
        await planning.reload()
        expectQuiet()
        // A task is created, changed and completed.
        local.tasks.append(Self.item(7, "Neu", minutes: 15, priority: .p4))
        await taskList.reload()
        await planning.reload()
        expectQuiet()
        local.tasks[local.tasks.count - 1].estimateMinutes = 45
        await taskList.reload()
        await planning.reload()
        expectQuiet()
        local.tasks[local.tasks.count - 1].isCompleted = true
        await taskList.reload()
        await planning.reload()
        expectQuiet()
        // An appointment is added.
        let extra = CalendarEvent(id: "extra", externalID: nil, calendarID: "work", title: "Anruf", start: at(14, 0), end: at(14, 30),
                                  isAllDay: false, url: nil, isBusy: true, version: "1")
        calendarStore.storedEvents.append(extra)
        let eventsWithExtra = calendarStore.storedEvents
        await planning.reload()
        #expect(dayPlanner.runCount == 0)
        #expect(calendarStore.storedEvents == eventsWithExtra)
        // The settings and the rating of a task change.
        settings.dayPlannerRules = DayPlannerRules(variety: .strong, focusMinutes: 60, recoveryMinutes: 15)
        planning.taskLoads.setManual(.low, for: Self.taskID(2))
        await planning.reload()
        #expect(dayPlanner.runCount == 0)
        #expect(!store.batches().contains { $0.origin == .rules })
        // Only the tap plans.
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        #expect(dayPlanner.runCount == 1)
        #expect(store.batches().contains { $0.origin == .rules })
    }

    // MARK: AT-15 the preview writes nothing

    @Test func preview_writesNothing() async throws {
        let events = calendarStore.storedEvents
        let assignments = planStore.assignments(in: PlanDay(year: 1, month: 1, day: 1)...PlanDay(year: 9999, month: 12, day: 31))
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let rules = store.batches().filter { $0.origin == .rules }
        #expect(rules.count == 1)
        let batch = try #require(rules.first)
        #expect(batch.suggestions.count == 5)
        #expect(batch.unscheduled.count == 1)
        #expect(batch.unscheduled.first?.taskKey == "local:5")
        #expect(batch.unscheduled.first?.code == "takenByHigherRank")
        #expect(batch.warnings.count == 1)
        #expect(plan() == expectedPlan)
        #expect(calendarStore.storedEvents == events)
        #expect(planStore.assignments(in: PlanDay(year: 1, month: 1, day: 1)...PlanDay(year: 9999, month: 12, day: 31)) == assignments)
        #expect(planning.appliedPlans.plan(on: today) == nil)
        await dayPlanner.discard(day: today)
        #expect(store.batches().isEmpty)
        #expect(calendarStore.storedEvents == events)
    }

    @Test func suggestionsCarryTheirReasonAndDemand() async throws {
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let suggestions = try #require(store.batches().first?.suggestions)
        let byKey = Dictionary(uniqueKeysWithValues: suggestions.map { ($0.taskKey, $0) })
        #expect(byKey["local:1"]?.reasonCode == "deadline")
        #expect(byKey["local:4"]?.reasonCode == "firstFit")
        #expect(byKey["local:1"]?.load == .high)
        #expect(byKey["local:4"]?.load == .low)
        #expect(byKey["local:6"]?.load == nil)
        #expect(byKey["local:1"]?.reason.contains("12:00") == true)
        let allRuleBased = suggestions.allSatisfy(\.isRuleBased)
        #expect(allRuleBased)
    }

    @Test func aTaskWithAPartialBlockDoesNotReceiveAnotherBlockThatDay() async throws {
        let task = Self.taskID(2)
        let partial = CalendarEvent(id: "partial", externalID: nil, calendarID: "plan", title: "Konzept Onboarding",
                                    start: at(13, 0), end: at(13, 30), isAllDay: false,
                                    url: TaskLinkURL.make(task), isBusy: true, version: "1")
        calendarStore.storedEvents.append(partial)

        await dayPlanner.propose(day: today, trigger: .simulatedForTests)

        let batch = try #require(store.batches().first)
        #expect(!batch.taskKeys.contains(task.key))
        #expect(calendarStore.storedEvents.contains(partial))
        #expect(dayPlanner.runCount == 1)
    }

    private func movementPreview() async throws -> PlanSuggestion {
        settings.dayPlannerRules.movement = MovementRule(isEnabled: true, durationMinutes: 15)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let movement = store.batches().first?.suggestions.first(where: \.isMovement)
        return try #require(movement)
    }

    @Test func movementIsAnUnlinkedBusyEventAndUndoRestoresCapacity() async throws {
        let before = try #require(planning.days.first?.capacity.availableMinutes)
        let suggestion = try await movementPreview()
        #expect(suggestion.taskID == nil)
        #expect(suggestion.originSymbol == "figure.walk")
        #expect(calendarStore.writes.isEmpty)
        let result = await dayPlanner.accept(suggestion)
        #expect(result?.applied == 1)
        #expect(result?.failed.isEmpty == true)
        let event = try #require(calendarStore.storedEvents.first { $0.calendarID == "plan" })
        #expect(event.url?.absoluteString == "tagwerk://recovery/2026-11-18")
        #expect(event.url.flatMap(TaskLinkURL.parse) == nil)
        #expect(event.start == at(15, 30))
        #expect(event.end == at(15, 45))
        let sameTitle = Self.item(7, event.title, minutes: 15, priority: .p2)
        #expect(resolveLinks(events: [event], tasks: [sameTitle], manual: [:]).isEmpty)
        let day = try #require(planning.days.first)
        #expect(day.events.contains { $0.id == event.id })
        #expect(day.links[event.id] == nil)
        // The last five buffered minutes overlap the dentist's buffer starting at 15:50.
        #expect(day.capacity.availableMinutes == before - 30)
        #expect(planning.canDrag(event))
        #expect(dayPlanner.status(on: today, in: day)?.unchanged == 1)
        await dayPlanner.undo(day: today)
        #expect(calendarStore.event(id: event.id) == nil)
        #expect(planning.days.first?.capacity.availableMinutes == before)
    }

    @Test func movementInBatchCanBeMovedAndIsKeptByUndo() async throws {
        _ = try await movementPreview()
        let result = await dayPlanner.apply(day: today)
        #expect(result?.applied == 6)
        let event = try #require(calendarStore.storedEvents.first { MovementRule.isMovementURL($0.url) })
        await planning.setTime(of: event, startMinutes: 1050, endMinutes: 1065, span: .thisEvent)
        let day = try #require(planning.days.first)
        #expect(dayPlanner.status(on: today, in: day)?.changed == 1)
        await dayPlanner.undo(day: today)
        #expect(calendarStore.event(id: event.id)?.start == at(17, 30))
        #expect(written().isEmpty)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        #expect(store.batches().first?.suggestions.contains(where: \.isMovement) == false)
    }

    @Test func movementIsRecheckedForNewEventsDuplicatesAndRuleChanges() async throws {
        for change in 0..<3 {
            let suggestion = try await movementPreview()
            var event = CalendarEvent(id: "new", externalID: nil, calendarID: "plan", title: "New",
                                      start: at(15, 30), end: at(15, 45), isAllDay: false, url: nil, isBusy: true, version: "1")
            if change == 1 {
                event.start = at(11, 0)
                event.end = at(11, 15)
                event.url = URL(string: "tagwerk://recovery/2026-11-17")
            }
            if change == 2 { settings.dayPlannerRules.movement.isEnabled = false }
            else { calendarStore.storedEvents.append(event) }
            let result = await dayPlanner.accept(suggestion)
            #expect(result?.applied == 0)
            #expect(result?.failed.first?.code == UnscheduledCode.failedOnApply)
            #expect(calendarStore.writes.isEmpty)
            calendarStore.storedEvents.removeAll { $0.id == event.id }
        }
    }

    @Test func rejectedMovementStaysOutWhenRecomputed() async throws {
        let suggestion = try await movementPreview()
        await dayPlanner.reject(suggestion)
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        #expect(plan() == expectedPlan)
        #expect(store.batches().first?.unscheduled.first { $0.taskKey == suggestion.taskKey }?.code == UnscheduledCode.rejectedByUser)
    }

    // MARK: AT-16 apply and undo

    @Test func applyThenUndo_restoresTheDay() async throws {
        let events = calendarStore.storedEvents
        let assignments = planStore.assignments(in: PlanDay(year: 1, month: 1, day: 1)...PlanDay(year: 9999, month: 12, day: 31))
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let outcome = await dayPlanner.apply(day: today)
        #expect(outcome?.applied == 5)
        #expect(outcome?.failed.isEmpty == true)
        #expect(written() == expectedPlan)
        #expect(Set(calendarStore.storedEvents.map(\.id)).isSuperset(of: ["locked", "dentist"]))
        #expect(calendarStore.storedEvents.filter { ["locked", "dentist"].contains($0.id) } == events)
        #expect(store.batches().isEmpty)
        #expect(planning.appliedPlans.plan(on: today)?.blocks.count == 5)
        let day = try #require(planning.days.first)
        let status = try #require(dayPlanner.status(on: today, in: day))
        #expect(status.total == 5 && status.unchanged == 5 && status.changed == 0)

        await dayPlanner.undo(day: today)
        #expect(written().isEmpty)
        #expect(calendarStore.storedEvents == events)
        #expect(planStore.assignments(in: PlanDay(year: 1, month: 1, day: 1)...PlanDay(year: 9999, month: 12, day: 31)) == assignments)
        #expect(planning.appliedPlans.plan(on: today) == nil)
        #expect(dayPlanner.runCount == 1)
    }

    @Test func undoKeepsTheRecordForABlockTheCalendarCouldNotDelete() async throws {
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        _ = await dayPlanner.apply(day: today)
        let task = Self.taskID(6)
        let index = try #require(calendarStore.storedEvents.firstIndex { $0.url.flatMap(TaskLinkURL.parse) == task })
        let eventID = calendarStore.storedEvents[index].id
        calendarStore.storedEvents[index].isEditable = false

        await dayPlanner.undo(day: today)
        #expect(written() == [task.key: "17:10+30"])
        #expect(planning.appliedPlans.plan(on: today)?.blocks.map(\.eventID) == [eventID])
        #expect(dayPlanner.lastUndoNotice == nil)
        #expect(dayPlanner.notice != nil)

        let remainingIndex = try #require(calendarStore.storedEvents.firstIndex { $0.id == eventID })
        calendarStore.storedEvents[remainingIndex].isEditable = true
        await dayPlanner.undo(day: today)
        #expect(written().isEmpty)
        #expect(planning.appliedPlans.plan(on: today) == nil)
        #expect(dayPlanner.notice == nil)
    }

    // MARK: AT-17 and AT-18 hand changes

    @Test func manualMove_doesNotPlanAgain_andUndoKeepsTheChangedBlock() async throws {
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        _ = await dayPlanner.apply(day: today)
        let travel = try #require(calendarStore.storedEvents.first { $0.url.flatMap(TaskLinkURL.parse)?.key == "local:6" })
        await planning.moveBlock(travel, toStartMinutes: 9 * 60 + 30, on: today)
        #expect(dayPlanner.runCount == 1)
        var expected = expectedPlan
        expected["local:6"] = "09:30+30"
        #expect(written() == expected)
        #expect(store.batches().isEmpty)
        let day = try #require(planning.days.first)
        let status = try #require(dayPlanner.status(on: today, in: day))
        #expect(status.changed == 1 && status.unchanged == 4)
        #expect(status.changedTaskKeys == ["local:6"])
        #expect(DayPlanText.changedByHand(status.changed).contains("1 Block von Hand geändert"))
        let movedBlock = try #require(day.blocks.first { $0.url.flatMap(TaskLinkURL.parse)?.key == "local:6" })
        let keptBlock = try #require(day.blocks.first { $0.url.flatMap(TaskLinkURL.parse)?.key == "local:4" })
        #expect(planning.isChangedByHand(movedBlock, taskID: Self.taskID(6)))
        #expect(!planning.isChangedByHand(keptBlock, taskID: Self.taskID(4)))

        await dayPlanner.undo(day: today)
        #expect(written() == ["local:6": "09:30+30"])
        #expect(planStore.assignment(for: Self.taskID(6)) == today)
        #expect(dayPlanner.lastUndoNotice == DayPlanText.undoneNotice(kept: 1))
        #expect(dayPlanner.lastUndoNotice?.contains("1 geänderter Block bleibt") == true)
        #expect(planning.appliedPlans.plan(on: today) == nil)
        #expect(dayPlanner.runCount == 1)
    }

    // MARK: AT-19 offline, without AI

    @Test func previewApplyAndUndo_callNoAI() async throws {
        planning.taskLoads.setEstimate(.high, for: Self.taskID(6))
        var rating = settings.dayPlannerSettings
        rating.aiRatingEnabled = false
        settings.dayPlannerSettings = rating
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        // A stored AI estimate is not used while the setting is off.
        let suggestion = try #require(store.batches().first?.suggestions.first { $0.taskKey == "local:6" })
        #expect(suggestion.load == nil)
        #expect(plan() == expectedPlan)
        _ = await dayPlanner.apply(day: today)
        #expect(written() == expectedPlan)
        await dayPlanner.undo(day: today)
        #expect(written().isEmpty)
        #expect(responder.calls.isEmpty)
    }

    @Test func aiRating_isUsedOnlyWhileSwitchedOn() async throws {
        planning.taskLoads.setEstimate(.high, for: Self.taskID(6))
        var rating = settings.dayPlannerSettings
        rating.aiRatingEnabled = true
        settings.dayPlannerSettings = rating
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let suggestion = try #require(store.batches().first?.suggestions.first { $0.taskKey == "local:6" })
        #expect(suggestion.load == .high)
    }

    // MARK: AT-20 a stale preview

    @Test func movingOnlyTheDeadline_marksPreviewStaleWithoutReplanning() async throws {
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let before = try #require(store.batches().first)
        #expect(!dayPlanner.isOutdated(before))

        let index = try #require(local.tasks.firstIndex { $0.id == Self.taskID(1) })
        local.tasks[index].due = DueDate(year: 2026, month: 11, day: 18, hour: 11)
        await taskList.reload()
        await planning.reload()

        let after = try #require(store.batches().first)
        #expect(after.suggestions == before.suggestions)
        #expect(dayPlanner.isOutdated(after))
        #expect(dayPlanner.offersRecompute(after))
        #expect(dayPlanner.runCount == 1)
        #expect(written().isEmpty)
    }

    @Test func stalePreview_staysAsItIs_andAppliesWhatStillFits() async throws {
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let before = try #require(store.batches().first)
        #expect(!dayPlanner.isOutdated(before))
        let extra = CalendarEvent(id: "extra", externalID: nil, calendarID: "work", title: "Anruf", start: at(13, 0), end: at(13, 30),
                                  isAllDay: false, url: nil, isBusy: true, version: "1")
        calendarStore.storedEvents.append(extra)
        await planning.reload()
        #expect(dayPlanner.runCount == 1)
        let after = try #require(store.batches().first)
        #expect(after.suggestions == before.suggestions)
        #expect(dayPlanner.isOutdated(after))
        #expect(dayPlanner.offersRecompute(after))

        let outcome = try #require(await dayPlanner.apply(day: today))
        #expect(outcome.applied == 4 && outcome.total == 5)
        #expect(outcome.failed.map(\.taskKey) == ["local:2"])
        #expect(outcome.failed.first?.code == "failedOnApply")
        var expected = expectedPlan
        expected["local:2"] = nil
        #expect(written() == expected)
        #expect(calendarStore.storedEvents.contains(extra))
    }

    // MARK: AT-21 rejecting one placement

    @Test func rejectingOnePlacement_keepsTheOthers_andRecomputeUsesTheRest() async throws {
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let review = try #require(store.batches().first?.suggestions.first { $0.taskKey == "local:3" })
        await dayPlanner.reject(review)
        var batch = try #require(store.batches().first)
        #expect(Dictionary(uniqueKeysWithValues: batch.suggestions.map { ($0.taskKey, clock($0.startMinutes)) })
                == ["local:4": "09:00", "local:1": "10:40", "local:2": "13:00", "local:6": "17:10"])
        #expect(Set(batch.unscheduled.map(\.taskKey)) == ["local:5", "local:3"])
        #expect(batch.unscheduled.first { $0.taskKey == "local:3" }?.code == "rejectedByUser")
        #expect(!batch.warnings.contains { if case .strainStretch = $0 { true } else { false } })
        #expect(dayPlanner.runCount == 1)
        #expect(dayPlanner.offersRecompute(batch))

        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        #expect(dayPlanner.runCount == 2)
        batch = try #require(store.batches().first)
        #expect(Dictionary(uniqueKeysWithValues: batch.suggestions.map { ($0.taskKey, clock($0.startMinutes)) })
                == ["local:4": "09:00", "local:1": "10:40", "local:2": "13:00", "local:6": "14:30"])
        #expect(Set(batch.unscheduled.map(\.taskKey)) == ["local:5", "local:3"])
        #expect(batch.unscheduled.first { $0.taskKey == "local:3" }?.code == "rejectedByUser")
    }

    @Test func aSuggestionMovedByHand_staysWhereItIs_whenRecomputing() async throws {
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let mails = try #require(store.batches().first?.suggestions.first { $0.taskKey == "local:4" })
        // The review occupies 14:30–15:30. A manual move must not displace another suggestion.
        let review = try #require(store.batches().first?.suggestions.first { $0.taskKey == "local:3" })
        let conflict = await planner.moveSuggestion(mails, day: today, start: 14 * 60 + 30, minutes: nil)
        #expect(conflict == PlanViolation.Reason.overlapsBlock.text)
        #expect(plan() == expectedPlan)
        await dayPlanner.reject(review)
        let moveError = await planner.moveSuggestion(mails, day: today, start: 14 * 60 + 30, minutes: nil)
        try #require(moveError == nil)
        await dayPlanner.reassess(batchContaining: mails.id)
        let moved = try #require(store.batches().first)
        #expect(!dayPlanner.isOutdated(moved))
        #expect(dayPlanner.offersRecompute(moved))
        #expect(dayPlanner.runCount == 1)
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        let batch = try #require(store.batches().first)
        let kept = try #require(batch.suggestions.first { $0.taskKey == "local:4" })
        #expect(!dayPlanner.isOutdated(batch))
        #expect(clock(kept.startMinutes) == "14:30")
        #expect(kept.isMovedByUser)
        // The planner leaves the time of the fixed suggestion alone and plans the others around it.
        let others = batch.suggestions.filter { $0.taskKey != "local:4" }
        for other in others {
            let start = other.startMinutes ?? 0, end = start + (other.minutes ?? 0)
            #expect(end <= 14 * 60 + 30 || start >= 15 * 60)
        }
    }

    @Test func singleAccept_addsToTheUndoState() async throws {
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let mails = try #require(store.batches().first?.suggestions.first { $0.taskKey == "local:4" })
        let review = try #require(store.batches().first?.suggestions.first { $0.taskKey == "local:3" })
        _ = await dayPlanner.accept(mails)
        _ = await dayPlanner.accept(review)
        #expect(written() == ["local:4": "09:00+30", "local:3": "14:30+60"])
        #expect(planning.appliedPlans.plan(on: today)?.blocks.count == 2)
        #expect(store.batches().first?.suggestions.count == 3)
        await dayPlanner.undo(day: today)
        #expect(written().isEmpty)
        // The rest of the preview is still there.
        #expect(store.batches().first?.suggestions.count == 3)
    }
}

extension DayPlannerFlowTests {
    private func experiment(at minutes: Int, aFirst: Bool = true) throws -> UUID {
        let setup = ExperimentPlan(kind: .buffer, question: "Private question", a: "Hold", b: "Normal",
                                   eligibility: "Lecture", metric: "Relaxed", low: "Low", high: "High",
                                   start: today, weeks: 4, weekdays: [today.weekday(in: calendar)], lectureEnd: minutes)
        return try planning.experiments.start(setup) { aFirst }
    }

    @Test func experimentHoldsOnlyTheRulePlannerAndNeverWritesAnEvent() async throws {
        let original = calendarStore.storedEvents
        let requestBefore = try planner.makeInput(scope: .day, only: nil).modelJSON()
        let id = try experiment(at: 540)
        try planning.experiments.record(.rating(4), id: id, on: today)
        let requestAfter = try planner.makeInput(scope: .day, only: nil).modelJSON()
        #expect(requestBefore == requestAfter)
        let day = try #require(planning.days.first)
        #expect(planning.localCapacity(day).freeMinutes == day.capacity.freeMinutes - 30)
        #expect(planning.experimentConflict(in: day) == false)
        #expect(day.planInput?.reservation == nil)
        #expect(planner.makeInput(scope: .day, only: nil).days.first?.reservation == nil)
        #expect(dayPlanner.runCount == 0)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let preview = try #require(dayPlanner.openBatch(on: today))
        #expect(!preview.suggestions.isEmpty)
        #expect(!preview.suggestions.contains { planning.conflictsWithReservation($0) })
        #expect(!dayPlanner.isOutdated(preview))
        try planning.experiments.toggleRelease(id: id, on: today)
        #expect(planning.localCapacity(day) == day.capacity)
        #expect(dayPlanner.isOutdated(preview))
        #expect(dayPlanner.runCount == 1)
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        #expect(plan() == expectedPlan)
        #expect(calendarStore.storedEvents == original)
        #expect(responder.calls.isEmpty)
    }

    @Test func disabledExperimentUsesRegularFocusPreselectionWithoutVariantBHint() throws {
        let modules = ModuleController(settings: settings, context: container.mainContext)
        let setup = ExperimentSamples.focusPlan(start: today, calendar: calendar)
        let id = try planning.experiments.start(setup) { false }
        func choice(hasBlock: Bool) -> FocusStartChoice {
            FocusStartSheet.initialChoice(base: settings.focusTimerSettings, lastMinutes: 45, hasBlock: hasBlock,
                                          suggestion: planning.experiments.focusSuggestion)
        }
        #expect(planning.experiments.focusSuggestion == .b && choice(hasBlock: false) == .minutes(50))
        modules.setEnabled(false, for: .experiments)
        #expect(planning.experiments.focusSuggestion == nil)
        #expect(choice(hasBlock: false) == .minutes(45) && choice(hasBlock: true) == .untilBlockEnd)
        #expect(planning.experiments.experiment(id)?.entry(on: today)?.arm == .b)
        modules.setEnabled(true, for: .experiments)
        #expect(planning.experiments.active?.id == id && choice(hasBlock: false) == .minutes(50))
    }

    @Test func disablingExperimentsRemovesEveryPlanningEffectWithoutChangingTheDraw() async throws {
        let modules = ModuleController(settings: settings, context: container.mainContext)
        let id = try experiment(at: 540)
        let day = try #require(planning.days.first)
        let input = try #require(day.planInput)
        let original = try #require(planning.experiments.experiment(id))
        #expect(planning.localPlanningInput(input).reservation == 540..<570)
        await dayPlanner.propose(day: today, trigger: .simulatedForTests)
        let withHold = try #require(dayPlanner.openBatch(on: today))
        modules.setEnabled(false, for: .experiments)
        #expect(planning.experiments.planned(on: today) == nil)
        #expect(planning.experiments.recordable(on: today) == nil)
        #expect(planning.experiments.buffer(on: today) == nil)
        #expect(!planning.experiments.canToggleRelease(id: id, on: today))
        #expect(planning.localPlanningInput(input).reservation == nil)
        #expect(planning.localCapacity(day) == day.capacity && planning.experimentConflict(in: day) == nil)
        #expect(dayPlanner.isOutdated(withHold))
        await dayPlanner.recompute(day: today, trigger: .simulatedForTests)
        #expect(plan() == expectedPlan)
        let regular = try #require(dayPlanner.openBatch(on: today))
        let first = try #require(regular.suggestions.first { $0.startMinutes == 540 })
        #expect(!planning.conflictsWithReservation(first))
        modules.setEnabled(true, for: .experiments)
        #expect(dayPlanner.isOutdated(regular) && planning.conflictsWithReservation(first))
        #expect(planning.experiments.experiment(id) == original)
    }

    @Test func disabledExperimentLeavesDayAndWeekCapacityUnchanged() async throws {
        let modules = ModuleController(settings: settings, context: container.mainContext)
        let id = try experiment(at: 540)
        planning.scope = .week
        await planning.reload()
        let week = planning.days
        try #require(week.count == 7)
        let day = try #require(week.first { $0.day == today })
        let regularMinutes = week.reduce(0) { $0 + $1.capacity.freeMinutes }
        func localMinutes() -> Int {
            week.reduce(0) { $0 + planning.localCapacity($1).freeMinutes }
        }
        #expect(planning.localCapacityInput(day).reservation == 540..<570)
        #expect(planning.localCapacity(day).freeMinutes == day.capacity.freeMinutes - 30)
        #expect(localMinutes() == regularMinutes - 30)

        modules.setEnabled(false, for: .experiments)
        #expect(week.allSatisfy { planning.localCapacityInput($0) == $0.capacityInput })
        #expect(planning.localCapacity(day) == day.capacity)
        #expect(localMinutes() == regularMinutes)
        #expect(planning.experiments.experiment(id)?.entry(on: today)?.arm == .a)

        modules.setEnabled(true, for: .experiments)
        #expect(localMinutes() == regularMinutes - 30)
    }

    @Test func stalePreviewCannotFillAReactivatedReservationOnSingleOrBulkAcceptance() async throws {
        let id = try experiment(at: 540)
        for single in [true, false] {
            try planning.experiments.toggleRelease(id: id, on: today)
            await dayPlanner.propose(day: today, trigger: .simulatedForTests)
            let preview = try #require(dayPlanner.openBatch(on: today))
            let first = try #require(preview.suggestions.first { $0.startMinutes == 540 })
            try planning.experiments.toggleRelease(id: id, on: today)
            #expect(dayPlanner.isOutdated(preview))
            let outcome: DayPlanner.ApplyOutcome?
            if single {
                outcome = await dayPlanner.accept(first)
            } else {
                outcome = await dayPlanner.apply(day: today)
            }
            #expect(outcome?.failed.contains { $0.taskKey == first.taskKey } == true)
            #expect(written()[first.taskKey] == nil)
        }
    }

    @Test func overlapDoesNotDisplaceAnAppointmentAndBDoesNotHoldTime() throws {
        let original = calendarStore.storedEvents
        let first = try experiment(at: 585)
        let day = try #require(planning.days.first)
        #expect(planning.experimentConflict(in: day) == true)
        #expect(planning.localCapacity(day).breakdown.reservedMinutes == 5)
        try planning.experiments.stop(first)
        #expect(planning.localCapacity(day) == day.capacity)
        _ = try experiment(at: 540, aFirst: false)
        #expect(planning.localCapacity(day) == day.capacity)
        #expect(planning.experimentConflict(in: day) == nil)
        #expect(calendarStore.storedEvents == original)
    }
}
