import EventKit
import Foundation
import Testing
import TagwerkCore
@testable import RemindersKit

/// Uncommitted EventKit objects exercise the mapping without opening a real reminder list.
@MainActor
struct ReminderRestorationTests {
    private let calendar = Calendar(identifier: .gregorian)

    @Test func completionAndAlarmSurviveDeletionUndo() {
        let completed = Date(timeIntervalSince1970: 1_760_000_000)
        let due = DueDate(year: 2026, month: 4, day: 15, hour: 11)
        let item = ReminderRecord(id: "original", title: "Milk", notes: "1 l", due: due, ekPriority: 3,
                                  isCompleted: true, listID: "shop", lastModified: nil, completedAt: completed,
                                  alarms: [.before(amount: 20, unit: .minutes)])
        let reminder = EKReminder(eventStore: EKEventStore())
        EventKitGateway.applyRestoredFields(item, to: reminder, calendar: calendar)
        #expect(reminder.title == item.title)
        #expect(reminder.notes == item.notes)
        #expect(reminder.priority == 3)
        #expect(reminder.isCompleted)
        #expect(reminder.completionDate == completed)
        #expect(reminder.alarms?.map(\.relativeOffset) == [-1200])
    }

    @Test func absoluteAlarmWithoutDueDateKeepsItsTime() {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let item = ReminderRecord(id: "original", title: "Coffee", notes: nil, due: nil, ekPriority: 1,
                                  isCompleted: false, listID: "shop", lastModified: nil, alarms: [.absolute(date)])
        let reminder = EKReminder(eventStore: EKEventStore())
        EventKitGateway.applyRestoredFields(item, to: reminder, calendar: calendar)
        #expect(reminder.dueDateComponents == nil)
        #expect(reminder.alarms?.count == 1)
        #expect(reminder.alarms?.first?.absoluteDate == date)
    }

    @Test func restorationDoesNotInventADueTimeAlarm() {
        let item = ReminderRecord(id: "original", title: "Oats", notes: nil,
                                  due: DueDate(year: 2026, month: 4, day: 15, hour: 11),
                                  ekPriority: 0, isCompleted: false, listID: "shop", lastModified: nil)
        let reminder = EKReminder(eventStore: EKEventStore())
        EventKitGateway.applyRestoredFields(item, to: reminder, calendar: calendar)
        #expect(!reminder.isCompleted)
        #expect(reminder.alarms?.isEmpty != false)
    }
}
