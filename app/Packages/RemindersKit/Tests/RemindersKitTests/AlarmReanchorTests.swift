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

    // MARK: Daylight-saving change (Europe/Berlin: 29 March 2026, 02:00 -> 03:00)

    private func march(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    @Test @MainActor func dateOnlyMoveAcrossTheChange_keepsTheTimeOfDay() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -20 * 3600))  // 18:00 the day before a 14:00 due time, in winter time

        let changed = EventKitGateway.reanchorAlarms(of: reminder, offsets: [eveningBefore], oldAnchor: march(27, 14), oldIsAllDay: false,
                                                      newAnchor: march(29, 14), newIsAllDay: false, calendar: calendar)

        #expect(changed)
        #expect(reminder.alarms?.map(\.relativeOffset) == [-19 * 3600])  // 18:00 CET to 14:00 CEST is 19 hours
    }

    @Test @MainActor func weeklyRepeatLandingOnTheChangeDay_keepsTheTimeOfDay() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -20 * 3600))  // 18:00 the day before a 14:00 due time

        // The repeating reminder was completed outside Tagwerk and moved from 22 to 29 March.
        let changed = EventKitGateway.reanchorAlarms(of: reminder, offsets: [eveningBefore], oldAnchor: march(22, 14), oldIsAllDay: false,
                                                      newAnchor: march(29, 14), newIsAllDay: false, calendar: calendar)

        #expect(changed)
        #expect(reminder.alarms?.map(\.relativeOffset) == [-19 * 3600])
    }

    @Test @MainActor func weeklyRepeatFromWinterToSummerTime_needsNoRewrite() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -20 * 3600))
        // 27 March (winter time) to 3 April (summer time): the day before at 18:00 is 20 hours before 14:00 on both.
        let changed = EventKitGateway.reanchorAlarms(of: reminder, offsets: [eveningBefore], oldAnchor: march(27, 14), oldIsAllDay: false,
                                                      newAnchor: calendar.date(from: DateComponents(year: 2026, month: 4, day: 3, hour: 14))!,
                                                      newIsAllDay: false, calendar: calendar)
        #expect(!changed)
        #expect(reminder.alarms?.map(\.relativeOffset) == [-20 * 3600])
    }

    @Test @MainActor func moveBackAcrossTheChange_restoresTheOriginalDistance() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -19 * 3600))

        EventKitGateway.reanchorAlarms(of: reminder, offsets: [eveningBefore], oldAnchor: march(29, 14), oldIsAllDay: false,
                                       newAnchor: march(27, 14), newIsAllDay: false, calendar: calendar)

        #expect(reminder.alarms?.map(\.relativeOffset) == [-20 * 3600])
    }

    @Test @MainActor func moveBesideTheChange_writesNothing() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -20 * 3600))
        // Both moments lie after the change: the distance is the same, so nothing is written.
        let changed = EventKitGateway.reanchorAlarms(of: reminder, offsets: [eveningBefore], oldAnchor: march(30, 14), oldIsAllDay: false,
                                                      newAnchor: march(31, 14), newIsAllDay: false, calendar: calendar)
        #expect(!changed)
    }

    @Test @MainActor func allDayMoveAcrossTheChange_keepsTheTimeOfDay() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: 9 * 3600))  // 09:00 on the day of an all-day due date

        EventKitGateway.reanchorAlarms(of: reminder, offsets: [.at(daysBefore: 0, hour: 9, minute: 0)], oldAnchor: march(28),
                                       oldIsAllDay: true, newAnchor: march(29), newIsAllDay: true, calendar: calendar)

        #expect(reminder.alarms?.map(\.relativeOffset) == [8 * 3600])  // 29 March has only 23 hours before 09:00
    }

    @Test @MainActor func repeatingCompletionAndUndoAcrossTheChange_endsAtTheOriginalDistance() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -20 * 3600))
        // Completed: the series moves on to 29 March; undone: back to 27 March.
        EventKitGateway.reanchorAlarms(of: reminder, offsets: [eveningBefore], oldAnchor: march(27, 14), oldIsAllDay: false,
                                       newAnchor: march(29, 14), newIsAllDay: false, calendar: calendar)
        EventKitGateway.reanchorAlarms(of: reminder, offsets: [eveningBefore], oldAnchor: march(29, 14), oldIsAllDay: false,
                                       newAnchor: march(27, 14), newIsAllDay: false, calendar: calendar)
        #expect(reminder.alarms?.map(\.relativeOffset) == [-20 * 3600])
    }

    @Test @MainActor func alarmsFromTheRemindersApp_stayEvenWhenTheyLookLikeNothingTagwerkWrote() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -17 * 3600))  // an alarm set in the Reminders app: no offset of Tagwerk fits
        reminder.addAlarm(EKAlarm(absoluteDate: march(26, 8)))

        let changed = EventKitGateway.reanchorAlarms(of: reminder, offsets: [eveningBefore], oldAnchor: march(27, 14), oldIsAllDay: false,
                                                      newAnchor: march(29, 14), newIsAllDay: false, calendar: calendar)

        #expect(!changed)
        #expect((reminder.alarms ?? []).filter { $0.absoluteDate == nil }.map(\.relativeOffset) == [-17 * 3600])
        #expect(reminder.alarms?.contains { $0.absoluteDate == march(26, 8) } == true)
    }
}
