import Foundation
import RemindersKit
import TagwerkCore

/// Values shown in the form. The draft's optional alarms describe a write, not the current selection.
struct EventEditSnapshot: Equatable {
    let title: String
    let location: String
    let notes: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarID: String
    let reminders: [ReminderOffset]

    init(_ draft: EventDraft, reminders: [ReminderOffset]) {
        title = draft.title
        location = draft.location ?? ""
        notes = draft.notes ?? ""
        start = draft.start
        end = draft.end
        isAllDay = draft.isAllDay
        calendarID = draft.calendarID
        self.reminders = reminders
    }
}
