import EventKit
import Foundation
import Testing
@testable import RemindersKit

/// The alarm at the due time that a new reminder with a time of day carries, and how Tagwerk removes just that one.
struct DueTimeAlarmTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    @Test @MainActor func removesOnlyTheFixedAlarmAtTheAnchor() {
        let reminder = EKReminder(eventStore: EKEventStore())
        let anchor = date(20, 14)
        reminder.addAlarm(EKAlarm(absoluteDate: anchor))
        reminder.addAlarm(EKAlarm(absoluteDate: anchor.addingTimeInterval(-900)))
        reminder.addAlarm(EKAlarm(relativeOffset: -3600))

        #expect(EventKitGateway.removeDueTimeAlarms(from: reminder, anchor: anchor))

        #expect(reminder.alarms?.count == 2)
        #expect(reminder.alarms?.contains { $0.absoluteDate == anchor } == false)
        #expect(reminder.alarms?.contains { $0.relativeOffset == -3600 } == true)
    }

    @Test @MainActor func reportsNothingToRemoveWithoutSuchAlarm() {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.addAlarm(EKAlarm(relativeOffset: -3600))
        #expect(!EventKitGateway.removeDueTimeAlarms(from: reminder, anchor: date(20, 14)))
        #expect(reminder.alarms?.count == 1)
    }
}
