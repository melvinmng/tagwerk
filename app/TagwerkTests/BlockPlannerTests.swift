import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct BlockPlannerTests {
    let container: ModelContainer
    let calendarStore = FakeCalendarStore()
    let planStore: PlanStore
    let settings: AppSettings
    let calendar = testCalendar()
    let issue = makeTask("Login-Fehler beheben", source: .github)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        planStore = PlanStore(context: container.mainContext)
        settings = try AppSettings.current(in: container.mainContext)
        settings.planCalendarID = "plan"
    }

    private func planner() -> BlockPlanner {
        BlockPlanner(store: calendarStore, planStore: planStore, links: EventLinkStore(context: container.mainContext),
                     settings: settings, calendar: calendar)
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    @Test func reloadKeepsBothBlockHorizonsIncludingAnOngoingBlock() throws {
        let blocks = planner()
        let now = at(18, 12)
        let start = now.addingTimeInterval(-60 * 86400)
        for offset in [-30, 0, 90, 130] {
            _ = try blocks.createBlock(for: issue, start: now.addingTimeInterval(Double(offset) * 86400 - 900), minutes: 45)
        }
        let history = blocks.blocksByTask(after: start)
        let future = blocks.blocksByTask(after: now)
        #expect(history[issue.id]?.count == 2)
        #expect(future[issue.id]?.count == 2)
        let reads = calendarStore.readCount
        let combined = blocks.blocksForReload(since: start, now: now)
        #expect(combined.sessions == history)
        #expect(combined.future == future)
        #expect(calendarStore.readCount == reads + 1)
    }

    @Test func sessionReadsIgnoreCancelledBlocksAndRequireCalendarAccess() {
        let blocks = planner()
        let now = at(18, 12)
        var cancelled = CalendarEvent(id: "cancelled", externalID: nil, calendarID: "plan", title: issue.title,
                                      start: at(19, 9), end: at(19, 10), isAllDay: false, url: TaskLinkURL.make(issue.id),
                                      isBusy: true, version: "1")
        cancelled.isCancelled = true
        var active = cancelled
        active.id = "active"
        active.isCancelled = false
        calendarStore.storedEvents = [cancelled, active]
        let combined = blocks.blocksForReload(since: at(17, 0), now: now)
        #expect(combined.sessions[issue.id] == [active])
        #expect(combined.future[issue.id] == [active])
        #expect(blocks.blocksByTask(after: now)[issue.id] == [active])
        #expect(blocks.futureBlocks(for: issue.id, after: now) == [active])

        calendarStore.calendarAccessState = .writeOnly
        let reads = calendarStore.readCount
        #expect(blocks.blocksForReload(since: at(17, 0), now: now).sessions.isEmpty)
        #expect(blocks.blocksByTask(after: now).isEmpty)
        #expect(blocks.futureBlocks(for: issue.id, after: now).isEmpty)
        #expect(calendarStore.readCount == reads)
    }

    @Test func createBlock_setsDayAssignmentTitleAndLink() throws {
        var github = issue
        github.url = URL(string: "https://github.com/beispiel/app/issues/42")
        let block = try planner().createBlock(for: github, start: at(19, 10), minutes: 90)
        #expect(block.title == "#42 Login-Fehler beheben")
        #expect(block.end == at(19, 11, 30))
        #expect(TaskLinkURL.parse(block.url!) == github.id)
        #expect(planStore.assignment(for: github.id) == PlanDay(year: 2026, month: 11, day: 19))
    }

    // MARK: Default reminder for time blocks (KE3b)

    private func setTimeBlockDefault(_ offsets: [ReminderOffset]) {
        var defaults = settings.reminderDefaults
        defaults.set(offsets, for: .timeBlock, isAllDay: false)
        settings.reminderDefaults = defaults
    }

    @Test func createBlock_defaultNone_writesNoAlarms() throws {
        let block = try planner().createBlock(for: issue, start: at(19, 10), minutes: 60)
        #expect(calendarStore.alarms(ofEvent: block.id).isEmpty)
    }

    @Test func createBlock_withDefault_writesTheDefault() throws {
        setTimeBlockDefault([.before(amount: 0, unit: .minutes), .before(amount: 15, unit: .minutes)])
        let block = try planner().createBlock(for: issue, start: at(19, 10), minutes: 60)
        #expect(Set(calendarStore.alarms(ofEvent: block.id)) == [.before(amount: 0, unit: .minutes), .before(amount: 15, unit: .minutes)])
    }

    @Test func createBlock_explicitEmptyList_writesNoneDespiteTheDefault() throws {
        setTimeBlockDefault([.before(amount: 15, unit: .minutes)])
        let block = try planner().createBlock(for: issue, start: at(19, 10), minutes: 60, alarms: [])
        #expect(calendarStore.alarms(ofEvent: block.id).isEmpty)
    }

    @Test func createBlock_explicitList_winsOverTheDefault() throws {
        setTimeBlockDefault([.before(amount: 15, unit: .minutes)])
        let block = try planner().createBlock(for: issue, start: at(19, 10), minutes: 60, alarms: [.before(amount: 1, unit: .hours)])
        #expect(calendarStore.alarms(ofEvent: block.id) == [.before(amount: 1, unit: .hours)])
    }

    /// Moving goes through `updateEvent` with a draft without alarms, which leaves them as they are.
    @Test func moveBlock_keepsTheAlarms() throws {
        setTimeBlockDefault([.before(amount: 15, unit: .minutes)])
        let sut = planner()
        let block = try sut.createBlock(for: issue, start: at(19, 14, 30), minutes: 60)
        try sut.moveFutureBlocks(of: issue.id, to: PlanDay(year: 2026, month: 11, day: 24), after: at(18, 12))
        #expect(calendarStore.event(id: block.id)?.start == at(24, 14, 30))
        #expect(calendarStore.alarms(ofEvent: block.id) == [.before(amount: 15, unit: .minutes)])
    }

    @Test func createBlock_withoutPlanCalendar_throws() {
        settings.planCalendarID = nil
        #expect(!planner().canWriteBlocks)
        #expect(throws: TaskWriteError.self) { try planner().createBlock(for: issue, start: at(19, 10), minutes: 30) }
    }

    @Test func moveFutureBlocks_keepsTimeAndSkipsPast() throws {
        let sut = planner()
        let past = try sut.createBlock(for: issue, start: at(17, 9), minutes: 60)
        let future = try sut.createBlock(for: issue, start: at(19, 14, 30), minutes: 60)
        try sut.moveFutureBlocks(of: issue.id, to: PlanDay(year: 2026, month: 11, day: 24), after: at(18, 12))
        #expect(calendarStore.event(id: past.id)?.start == at(17, 9))
        #expect(calendarStore.event(id: future.id)?.start == at(24, 14, 30))
        #expect(calendarStore.event(id: future.id)?.end == at(24, 15, 30))
    }

    @Test(arguments: [PlanDay(year: 2026, month: 3, day: 29), PlanDay(year: 2026, month: 10, day: 25)])
    func moveFutureBlocks_keepsLocalTimeOnClockChangeDays(target: PlanDay) throws {
        let sut = planner()
        let source = target.adding(days: -1, calendar: calendar)
        let cutoff = source.date(wallMinutes: 90, calendar: calendar)
        let ongoing = try sut.createBlock(for: issue, start: cutoff.addingTimeInterval(-900), minutes: 30)
        let early = try sut.createBlock(for: issue, start: cutoff, minutes: 120)
        let transition = try sut.createBlock(for: issue, start: source.date(wallMinutes: 150, calendar: calendar), minutes: 30)
        let morning = try sut.createBlock(for: issue, start: source.date(wallMinutes: 9 * 60, calendar: calendar), minutes: 45)
        let late = try sut.createBlock(for: issue, start: source.date(wallMinutes: 23 * 60 + 45, calendar: calendar), minutes: 30)

        try sut.moveFutureBlocks(of: issue.id, to: target, after: cutoff)

        #expect(calendarStore.event(id: ongoing.id) == ongoing)
        let movedEarly = try #require(calendarStore.event(id: early.id))
        #expect(movedEarly.start == target.date(wallMinutes: 90, calendar: calendar))
        #expect(movedEarly.end.timeIntervalSince(movedEarly.start) == 7200)
        #expect(calendarStore.event(id: transition.id)?.start == target.date(wallMinutes: 150, calendar: calendar))
        let movedMorning = try #require(calendarStore.event(id: morning.id))
        #expect(movedMorning.start == target.date(wallMinutes: 9 * 60, calendar: calendar))
        #expect(movedMorning.end == target.date(wallMinutes: 9 * 60 + 45, calendar: calendar))
        let tomorrow = target.adding(days: 1, calendar: calendar)
        #expect(calendarStore.event(id: late.id)?.end == tomorrow.date(wallMinutes: 15, calendar: calendar))
    }

    @Test func moveFutureBlocks_preservesSecondOccurrenceOnSameDay() throws {
        let sut = planner()
        let target = PlanDay(year: 2026, month: 10, day: 25)
        let secondOccurrence = target.startDate(in: calendar).addingTimeInterval(3.5 * 3600)
        let block = try sut.createBlock(for: issue, start: secondOccurrence, minutes: 30)

        try sut.moveFutureBlocks(of: issue.id, to: target, after: target.startDate(in: calendar))

        #expect(calendarStore.event(id: block.id)?.start == secondOccurrence)
    }

    @Test func deleteFutureBlocks_keepsPast() throws {
        let sut = planner()
        let past = try sut.createBlock(for: issue, start: at(17, 9), minutes: 60)
        _ = try sut.createBlock(for: issue, start: at(19, 9), minutes: 60)
        try sut.deleteFutureBlocks(of: issue.id, after: at(18, 0))
        #expect(calendarStore.storedEvents.map(\.id) == [past.id])
    }

    @Test func staleBlock_moveThrows() throws {
        let sut = planner()
        let block = try sut.createBlock(for: issue, start: at(19, 9), minutes: 60)
        _ = try calendarStore.moveBlock(id: block.id, to: at(19, 10), end: at(19, 11), expectedVersion: nil)  // edited elsewhere
        #expect(throws: TaskWriteError.self) {
            try sut.moveBlock(block, to: at(20, 9))
        }
    }

    @Test func manualLink_persists() {
        let links = EventLinkStore(context: container.mainContext)
        links.link(eventID: "e1", to: issue.id)
        #expect(EventLinkStore(context: container.mainContext).manualLinks() == ["e1": issue.id])
        links.unlink(eventID: "e1")
        #expect(links.manualLinks().isEmpty)
    }
}
