import Foundation
import Testing
@testable import TagwerkCore

struct EventReminderMarkTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        return calendar
    }()

    private func start(hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: hour))!
    }

    private func event(alarms: [ReminderOffset] = [], hour: Int = 10) -> CalendarEvent {
        var event = CalendarEvent(id: "e", externalID: nil, calendarID: "c", title: "Termin", start: start(hour: hour),
                                  end: start(hour: hour).addingTimeInterval(3600), isAllDay: false, url: nil, isBusy: true, version: "1")
        event.alarms = alarms
        return event
    }

    // MARK: Event

    @Test func event_withoutAlarms_hasNoMark() {
        #expect(EventReminderMark.of(event: event(), notificationOffsets: []) == nil)
    }

    @Test func event_withOneAlarm_hasABellWithOne() {
        let mark = EventReminderMark.of(event: event(alarms: [.before(amount: 15, unit: .minutes)]), notificationOffsets: [])
        #expect(mark == .reminders(count: 1))
    }

    /// The signature has no default behind it: an event carries a bell whatever the setting for calendar events says.
    @Test func event_alarmsEqualToTheEventDefault_stillHasTheBell() {
        let alarms: [ReminderOffset] = [.before(amount: 15, unit: .minutes)]
        #expect(EventReminderMark.of(event: event(alarms: alarms), notificationOffsets: []) == .reminders(count: 1))
    }

    @Test func event_withANotificationList_hasTheBell() {
        let mark = EventReminderMark.of(event: event(), notificationOffsets: [.before(amount: 1, unit: .hours)])
        #expect(mark == .reminders(count: 1))
    }

    @Test func event_withAlarmsAndANotificationList_countsBoth() {
        let mark = EventReminderMark.of(event: event(alarms: [.before(amount: 0, unit: .minutes), .before(amount: 1, unit: .days)]),
                                        notificationOffsets: [.before(amount: 1, unit: .hours)])
        #expect(mark == .reminders(count: 3))
    }

    @Test func event_neverHasTheCrossedBell() {
        #expect(EventReminderMark.of(event: event(), notificationOffsets: []) != EventReminderMark.none)
    }

    // MARK: Time block

    @Test func block_defaultNone_withoutAlarms_hasNoMark() {
        #expect(EventReminderMark.of(timeBlock: event(), timeBlockDefault: [], calendar: calendar) == nil)
    }

    @Test func block_defaultNone_withAnAlarm_hasTheBell() {
        let block = event(alarms: [.before(amount: 15, unit: .minutes)])
        #expect(EventReminderMark.of(timeBlock: block, timeBlockDefault: [], calendar: calendar) == .reminders(count: 1))
    }

    @Test func block_alarmsEqualToTheDefault_hasNoMark() {
        let alarms: [ReminderOffset] = [.before(amount: 15, unit: .minutes), .before(amount: 1, unit: .days)]
        #expect(EventReminderMark.of(timeBlock: event(alarms: alarms), timeBlockDefault: alarms, calendar: calendar) == nil)
    }

    @Test func block_sameDistanceInAnotherSpelling_hasNoMark() {
        let block = event(alarms: [.before(amount: 1, unit: .hours)])
        #expect(EventReminderMark.of(timeBlock: block, timeBlockDefault: [.before(amount: 60, unit: .minutes)], calendar: calendar) == nil)
    }

    @Test func block_alarmsDifferentFromTheDefault_hasTheBellWithItsCount() {
        let block = event(alarms: [.before(amount: 1, unit: .hours), .before(amount: 1, unit: .days)])
        let mark = EventReminderMark.of(timeBlock: block, timeBlockDefault: [.before(amount: 15, unit: .minutes)], calendar: calendar)
        #expect(mark == .reminders(count: 2))
    }

    @Test func block_withoutAlarms_whileADefaultIsSet_hasTheCrossedBell() {
        let mark = EventReminderMark.of(timeBlock: event(), timeBlockDefault: [.before(amount: 15, unit: .minutes)], calendar: calendar)
        #expect(mark == EventReminderMark.none)
    }

    /// "1 day before at 18:00" on a block at 10:00 is read back from the calendar as "16 hours before".
    @Test func block_defaultAtATimeOfDay_isComparedAsTheStoredDistance() {
        let block = event(alarms: [.before(amount: 16, unit: .hours)])
        #expect(EventReminderMark.of(timeBlock: block, timeBlockDefault: [.at(daysBefore: 1, hour: 18, minute: 0)], calendar: calendar) == nil)
    }

    /// A time of day after the start cannot be stored, so a block without alerts follows such a default.
    @Test func block_defaultAfterTheStart_isNotStored_andLeavesAnAlarmFreeBlockWithoutMark() {
        #expect(EventReminderMark.of(timeBlock: event(), timeBlockDefault: [.at(daysBefore: 0, hour: 18, minute: 0)], calendar: calendar) == nil)
    }
}

// MARK: Events Tagwerk cannot change (the bell of a read-only calendar)

extension EventReminderMarkTests {
    private func lockedEvent(alarms: [ReminderOffset], invitation: Bool = false, readOnlyCalendar: Bool = true) -> CalendarEvent {
        var locked = event(alarms: alarms)
        locked.isEditable = !readOnlyCalendar
        locked.isInvitation = invitation
        return locked
    }

    /// The calendar alarms of a read-only event are the organizer's or the server's: the sheet does not list them, so the bell does not count them.
    @Test func readOnlyEvent_calendarAlarmsDoNotMakeABell() {
        let mark = EventReminderMark.of(event: lockedEvent(alarms: [.before(amount: 15, unit: .minutes)]), notificationOffsets: [])
        #expect(mark == nil)
    }

    @Test func invitation_calendarAlarmsDoNotMakeABell() {
        let mark = EventReminderMark.of(event: lockedEvent(alarms: [.before(amount: 15, unit: .minutes)], invitation: true,
                                                           readOnlyCalendar: false), notificationOffsets: [])
        #expect(mark == nil)
    }

    @Test func readOnlyEvent_countsOnlyItsNotifications() {
        let mark = EventReminderMark.of(event: lockedEvent(alarms: [.before(amount: 15, unit: .minutes), .before(amount: 1, unit: .days)]),
                                        notificationOffsets: [.before(amount: 1, unit: .hours)])
        #expect(mark == .reminders(count: 1))
    }

    @Test func changeableEvent_stillCountsItsAlarms() {
        let mark = EventReminderMark.of(event: lockedEvent(alarms: [.before(amount: 15, unit: .minutes)], readOnlyCalendar: false),
                                        notificationOffsets: [])
        #expect(mark == .reminders(count: 1))
    }
}
