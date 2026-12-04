import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The notifications of ordinary calendar events that carry a list of their own (plan KE4b). All data is invented.
@MainActor
struct NotificationSchedulerEventRemindersTests {
    final class ReadCounter { var reads = 0 }

    let container: ModelContainer
    let settings: AppSettings
    let overrides: ReminderOverrideStore
    let center = FakeNotificationCenter()
    let local = FakeTaskProvider(source: .local)
    let calendar = testCalendar()
    let reads = ReadCounter()

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        overrides = ReminderOverrideStore(context: container.mainContext)
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func event(_ id: String, day: Int, hour: Int = 10, calendarID: String = "work") -> CalendarEvent {
        let start = at(day, hour)
        return CalendarEvent(id: id, externalID: nil, calendarID: calendarID, title: "Termin \(id)", start: start,
                             end: start.addingTimeInterval(3600), isAllDay: false, url: nil, isBusy: true, version: "1")
    }

    /// `events` are what the calendars hold; `nil` simulates a missing calendar permission.
    private func makeScheduler(events: [CalendarEvent]?, deadlineEvents: [CalendarEvent] = []) -> NotificationScheduler {
        let reads = self.reads
        let list = TaskListModel(providers: [local])
        return NotificationScheduler(
            center: center, taskList: list,
            deadlineEvents: { _, ids in deadlineEvents.filter { ids.contains($0.calendarID) } },
            settings: settings, now: { testNow() }, calendar: calendar, locale: { Locale(identifier: "de_DE") },
            reminderOverrides: overrides,
            eventsWithReminders: { _ in
                reads.reads += 1
                return events
            })
    }

    private func lastAdded(_ id: String) -> PlannedNotification? { center.added.last { $0.id == id } }

    private func saveList(_ seriesID: String, scope: ReminderOverride.Scope, _ offsets: [ReminderOffset]) throws {
        try overrides.save(ReminderOverride(itemKey: ReminderOverride.key(eventSeries: seriesID), scope: scope, offsets: offsets))
    }

    @Test func eventWithList_getsARequest() async throws {
        let item = event("e1", day: 25)
        try saveList("e1", scope: .occurrence("e1"), [.before(amount: 1, unit: .hours)])
        await makeScheduler(events: [item]).reschedule()
        #expect(center.pendingIDs == ["tagwerk.event.e1#0"])
        #expect(center.pending["tagwerk.event.e1#0"]?.fireDate == at(25, 9))
        #expect(lastAdded("tagwerk.event.e1#0")?.body == "Termin heute um 10:00")
    }

    @Test func eventWithoutList_getsNoRequest() async throws {
        try saveList("other", scope: .occurrence("other"), [.before(amount: 1, unit: .hours)])
        await makeScheduler(events: [event("e1", day: 25)]).reschedule()
        #expect(center.pending.isEmpty)
    }

    @Test func noEventLists_readsNoCalendars() async throws {
        // A deadline list and a task list are no event lists.
        try overrides.save(ReminderOverride(itemKey: "deadline:d1", scope: .always, offsets: [.before(amount: 1, unit: .days)]))
        try overrides.save(ReminderOverride(itemKey: "task:local:A", scope: .always, offsets: [.before(amount: 1, unit: .days)]))
        let scheduler = makeScheduler(events: [event("e1", day: 25)])
        await scheduler.reschedule()
        #expect(reads.reads == 0)
        #expect(center.pending.isEmpty)
    }

    @Test func eventLists_readTheCalendarsOncePerRun() async throws {
        try saveList("e1", scope: .occurrence("e1"), [.before(amount: 1, unit: .hours)])
        let scheduler = makeScheduler(events: [event("e1", day: 25)])
        await scheduler.reschedule()
        #expect(reads.reads == 1)
    }

    @Test func removedList_removesTheRequest() async throws {
        let item = event("e1", day: 25)
        try saveList("e1", scope: .occurrence("e1"), [.before(amount: 1, unit: .hours)])
        let scheduler = makeScheduler(events: [item])
        await scheduler.reschedule()
        #expect(center.pendingIDs == ["tagwerk.event.e1#0"])
        try overrides.remove(itemKey: ReminderOverride.key(eventSeries: "e1"), scope: .occurrence("e1"))
        await scheduler.reschedule()
        #expect(center.pending.isEmpty)
    }

    @Test func eventThatDisappearsFromTheCalendar_losesItsRequest() async throws {
        try saveList("e1", scope: .occurrence("e1"), [.before(amount: 1, unit: .hours)])
        await makeScheduler(events: [event("e1", day: 25)]).reschedule()
        #expect(center.pendingIDs == ["tagwerk.event.e1#0"])
        await makeScheduler(events: []).reschedule()
        #expect(center.pending.isEmpty)
    }

    @Test func withoutCalendarAccess_keepsPendingEventRequests() async throws {
        try saveList("e1", scope: .occurrence("e1"), [.before(amount: 1, unit: .hours)])
        center.seed("tagwerk.event.e1#0", fireDate: at(25, 9))
        await makeScheduler(events: nil).reschedule()
        #expect(center.pendingIDs == ["tagwerk.event.e1#0"])
    }

    @Test func eventList_ofASeries_appliesToItsOccurrences() async throws {
        let first = event("serie|\(Int(at(25, 10).timeIntervalSince1970))", day: 25)
        let second = event("serie|\(Int(at(26, 10).timeIntervalSince1970))", day: 26)
        try saveList("serie", scope: .seriesFrom(PlanDay(year: 2026, month: 11, day: 25)), [.before(amount: 1, unit: .hours)])
        await makeScheduler(events: [first, second]).reschedule()
        #expect(center.pendingIDs == ["tagwerk.event.\(first.id)#0", "tagwerk.event.\(second.id)#0"])
    }

    @Test func eventThatIsAlsoADeadline_isPlannedOnceAsDeadline() async throws {
        settings.deadlineCalendarIDs = ["deadlines"]
        settings.deadlineCalendarNotifications = true
        let item = event("e1", day: 25, calendarID: "deadlines")
        try saveList("e1", scope: .occurrence("e1"), [.before(amount: 3, unit: .days)])
        await makeScheduler(events: [item], deadlineEvents: [item]).reschedule()
        // The deadline defaults decide; the list of the event rests.
        #expect(center.pendingIDs == ["tagwerk.event.e1#0"])
        #expect(lastAdded("tagwerk.event.e1#0")?.body.hasPrefix("Deadline") == true)
    }

    @Test func eventRequests_countAgainstTheSharedLimit() async throws {
        // 40 tasks, one per minute on 1 Dec at 10:00 (their default reminders fire a lead time before), plus ten event lists on 25 Nov.
        var defaults = settings.reminderDefaults
        defaults.set([.before(amount: 0, unit: .minutes)], for: .localTask, isAllDay: false)
        settings.reminderDefaults = defaults
        local.tasks = (0..<40).map { (minute: Int) in
            makeTask("T\(minute)", source: .local, due: DueDate(year: 2026, month: 12, day: 1, hour: 10, minute: minute))
        }
        var events: [CalendarEvent] = []
        for index in 0..<10 {
            let item = event("e\(index)", day: 25, hour: 10)
            events.append(item)
            try saveList(item.id, scope: .occurrence(item.id), [.before(amount: 1, unit: .hours)])
        }
        let list = TaskListModel(providers: [local])
        await list.reload()
        let reads = self.reads
        let scheduler = NotificationScheduler(
            center: center, taskList: list, deadlineEvents: { _, _ in [] }, settings: settings, now: { testNow() },
            calendar: calendar, locale: { Locale(identifier: "de_DE") }, reminderOverrides: overrides,
            eventsWithReminders: { _ in
                reads.reads += 1
                return events
            })
        await scheduler.reschedule()
        #expect(center.pending.count == NotificationScheduler.limit)
        #expect(center.pendingIDs.filter { $0.hasPrefix("tagwerk.event.") }.count == 10)
        #expect(center.pendingIDs.filter { $0.hasPrefix("tagwerk.task.") }.count == NotificationScheduler.limit - 10)
        #expect(scheduler.nextRefill != nil)
    }
}
