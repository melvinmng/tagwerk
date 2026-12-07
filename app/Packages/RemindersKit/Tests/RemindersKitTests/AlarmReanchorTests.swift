import EventKit
import Foundation
import Testing
import TagwerkCore
@testable import RemindersKit

/// Alarms in the Reminders app are distances from the due date. A time-of-day reminder ("1 day before at 18:00") has to be
/// written again when the due time changes (or appears or disappears), or it fires at another time of day.
struct AlarmReanchorTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    private let eveningBefore = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)

    @Test @MainActor func changedDueTime_keepsTheTimeOfDay() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -20 * 3600))  // 18:00 the day before a 14:00 due time

        let changed = EventKitGateway.reanchorAlarms(of: reminder, offsets: [eveningBefore], oldAnchor: date(20, 14), oldIsAllDay: false,
                                                      newAnchor: date(20, 10), newIsAllDay: false, calendar: calendar)

        #expect(changed)
        #expect(reminder.alarms?.map(\.relativeOffset) == [-16 * 3600])  // still 18:00 the day before
    }

    @Test @MainActor func dueTimeRemoved_keepsTheTimeOfDayFromTheStartOfDay() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -20 * 3600))

        EventKitGateway.reanchorAlarms(of: reminder, offsets: [eveningBefore], oldAnchor: date(20, 14), oldIsAllDay: false,
                                       newAnchor: date(20), newIsAllDay: true, calendar: calendar)

        #expect(reminder.alarms?.map(\.relativeOffset) == [-6 * 3600])  // 18:00 the day before, from midnight
    }

    @Test @MainActor func dueTimeAdded_keepsTheTimeOfDay() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: 9 * 3600))  // 09:00 on the day of an all-day due date

        EventKitGateway.reanchorAlarms(of: reminder, offsets: [.at(daysBefore: 0, hour: 9, minute: 0)], oldAnchor: date(20),
                                       oldIsAllDay: true, newAnchor: date(20, 14), newIsAllDay: false, calendar: calendar)

        #expect(reminder.alarms?.map(\.relativeOffset) == [-5 * 3600])
    }

    @Test @MainActor func distancesAndForeignAlarmsStay() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -2 * 3600))   // "2 hours before" moves with the due time on purpose
        reminder.addAlarm(EKAlarm(relativeOffset: -20 * 3600))
        reminder.addAlarm(EKAlarm(absoluteDate: date(19, 8)))

        EventKitGateway.reanchorAlarms(of: reminder, offsets: [.before(amount: 2, unit: .hours), eveningBefore],
                                       oldAnchor: date(20, 14), oldIsAllDay: false, newAnchor: date(20, 10), newIsAllDay: false,
                                       calendar: calendar)

        let relative = (reminder.alarms ?? []).filter { $0.absoluteDate == nil }.map(\.relativeOffset).sorted()
        #expect(relative == [-16 * 3600, -2 * 3600])
        #expect(reminder.alarms?.contains { $0.absoluteDate == date(19, 8) } == true)
    }

    @Test @MainActor func unchangedAnchor_writesNothing() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -20 * 3600))
        let changed = EventKitGateway.reanchorAlarms(of: reminder, offsets: [eveningBefore], oldAnchor: date(20, 14), oldIsAllDay: false,
                                                     newAnchor: date(21, 14), newIsAllDay: false, calendar: calendar)
        #expect(!changed)
    }
}
