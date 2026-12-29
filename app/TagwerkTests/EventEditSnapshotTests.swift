import Foundation
import RemindersKit
import TagwerkCore
import Testing
@testable import Tagwerk

struct EventEditSnapshotTests {
    private let draft = EventDraft(title: "Review", start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 3600),
                                   isAllDay: false, calendarID: "work", notes: nil, location: nil, url: nil)

    private func snapshot(changing edit: (inout EventDraft) -> Void) -> EventEditSnapshot {
        var copy = draft
        edit(&copy)
        return EventEditSnapshot(copy, reminders: [])
    }

    @Test func eachFieldAloneProtectsTheDraft() {
        let initial = EventEditSnapshot(draft, reminders: [])
        #expect(snapshot { $0.title = "" } != initial)
        #expect(snapshot { $0.location = "Office" } != initial)
        #expect(snapshot { $0.notes = "Agenda" } != initial)
        #expect(snapshot { $0.start.addTimeInterval(60) } != initial)
        #expect(snapshot { $0.end.addTimeInterval(60) } != initial)
        #expect(snapshot { $0.isAllDay = true } != initial)
        #expect(snapshot { $0.calendarID = "home" } != initial)
    }

    @Test func restoringValuesAllowsImmediateDismissal() {
        let initial = EventEditSnapshot(draft, reminders: [])
        var edited = draft
        edited.location = "Office"
        edited.notes = "Agenda"
        edited.moveStart(to: draft.start.addingTimeInterval(600))
        edited.moveStart(to: draft.start)
        edited.location = ""
        edited.notes = ""
        #expect(EventEditSnapshot(edited, reminders: []) == initial)
    }

    @Test func reminderSelectionIsIndependentOfTheLastWriteAttempt() {
        let selected: [ReminderOffset] = [.before(amount: 15, unit: .minutes)]
        let initial = EventEditSnapshot(draft, reminders: selected)
        var edited = draft
        edited.alarms = []
        #expect(EventEditSnapshot(edited, reminders: []) != initial)
        #expect(EventEditSnapshot(edited, reminders: selected) == initial)
    }
}
