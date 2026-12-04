import Foundation
import Testing
import RemindersKit
import TagwerkCore

/// The alarms a calendar event carries after it was read (the data path of the reminder bell).
@MainActor
struct EventAlarmFieldTests {
    let store = FakeCalendarStore()
    let calendar = testCalendar()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func newEvent(alarms: [ReminderOffset]?) throws -> CalendarEvent {
        var draft = EventDraft(title: "Dentist", start: at(19, 10), end: at(19, 11), isAllDay: false, calendarID: "plan",
                               notes: nil, location: nil, url: nil)
        draft.alarms = alarms
        return try store.createEvent(draft)
    }

    @Test func newEvent_hasNoAlarms() {
        let event = CalendarEvent(id: "e", externalID: nil, calendarID: "plan", title: "T", start: at(19, 10), end: at(19, 11),
                                  isAllDay: false, url: nil, isBusy: true, version: "1")
        #expect(event.alarms.isEmpty)
    }

    @Test func readEvent_carriesTheAlarmsOfItsDraft() throws {
        let alarms: [ReminderOffset] = [.before(amount: 15, unit: .minutes), .before(amount: 1, unit: .days)]
        let created = try newEvent(alarms: alarms)
        let read = store.events(in: DateInterval(start: at(19, 0), end: at(20, 0)), calendarIDs: nil)
        #expect(read.map(\.id) == [created.id])
        #expect(read.first?.alarms == alarms)
    }

    @Test func readEvent_withoutAlarms_carriesNone() throws {
        let created = try newEvent(alarms: nil)
        let read = store.events(in: DateInterval(start: at(19, 0), end: at(20, 0)), calendarIDs: nil)
        #expect(read.first?.id == created.id)
        #expect(read.first?.alarms.isEmpty == true)
    }

    @Test func updateEvent_withoutAlarmsInTheDraft_keepsThemOnTheEvent() throws {
        let alarms: [ReminderOffset] = [.before(amount: 1, unit: .hours)]
        let created = try newEvent(alarms: alarms)
        var draft = EventDraft(title: "Dentist (moved)", start: at(19, 14), end: at(19, 15), isAllDay: false, calendarID: "plan",
                               notes: nil, location: nil, url: nil)
        draft.alarms = nil
        let updated = try store.updateEvent(id: created.id, with: draft, span: .thisEvent, expectedVersion: nil)
        #expect(updated.alarms == alarms)
        #expect(store.event(id: created.id)?.alarms == alarms)
    }

    @Test func updateEvent_withAlarms_replacesThem() throws {
        let created = try newEvent(alarms: [.before(amount: 1, unit: .hours)])
        var draft = EventDraft(title: "Dentist", start: at(19, 10), end: at(19, 11), isAllDay: false, calendarID: "plan",
                               notes: nil, location: nil, url: nil)
        draft.alarms = []
        let updated = try store.updateEvent(id: created.id, with: draft, span: .thisEvent, expectedVersion: nil)
        #expect(updated.alarms.isEmpty)
        #expect(store.event(id: created.id)?.alarms.isEmpty == true)
    }

    @Test func movedBlock_stillCarriesItsAlarms() throws {
        let alarms: [ReminderOffset] = [.before(amount: 15, unit: .minutes)]
        let block = try store.createBlock(
            BlockDraft(title: "Focus", start: at(19, 10), end: at(19, 11), taskID: TaskID(source: .local, rawValue: "t"), alarms: alarms),
            in: "plan")
        let moved = try store.moveBlock(id: block.id, to: at(20, 9), end: at(20, 10), expectedVersion: nil)
        #expect(moved.alarms == alarms)
        #expect(store.event(id: block.id)?.alarms == alarms)
    }

    @Test func createdBlock_carriesItsAlarmsOnTheReturnedEvent() throws {
        let alarms: [ReminderOffset] = [.before(amount: 2, unit: .hours)]
        let block = try store.createBlock(
            BlockDraft(title: "Focus", start: at(19, 10), end: at(19, 11), taskID: TaskID(source: .local, rawValue: "t"), alarms: alarms),
            in: "plan")
        #expect(block.alarms == alarms)
    }

    @Test func eventByID_carriesTheSameAlarmsAsTheRangeRead() throws {
        let created = try newEvent(alarms: [.before(amount: 1, unit: .days), .before(amount: 0, unit: .minutes)])
        let byID = store.event(id: created.id)
        let byRange = store.events(in: DateInterval(start: at(19, 0), end: at(20, 0)), calendarIDs: nil).first
        #expect(byID?.alarms == byRange?.alarms)
        #expect(byID?.alarms.count == 2)
    }

    @Test func storedEvents_stayUnchangedByTheAlarmLookup() throws {
        let created = try newEvent(alarms: [.before(amount: 1, unit: .hours)])
        _ = store.events(in: DateInterval(start: at(19, 0), end: at(20, 0)), calendarIDs: nil)
        #expect(store.storedEvents.first { $0.id == created.id }?.alarms.isEmpty == true)
    }
}
