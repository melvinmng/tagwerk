#if DEBUG && targetEnvironment(simulator)
import Foundation
import RemindersKit
import TagwerkCore

/// A calendar store for the UI tests that reports the events of one calendar as read-only, like a subscribed calendar. Everything
/// else is passed on to the real store; a write to such an event is refused as the real store refuses it.
@MainActor
final class ReadOnlyCalendarStore: CalendarStore {
    private let store: CalendarStore
    var calendarAccessState: AccessState { store.calendarAccessState }
    private let calendarTitle: String

    init(wrapping store: CalendarStore, calendarTitle: String) {
        self.store = store
        self.calendarTitle = calendarTitle
    }

    private func readOnly(_ event: CalendarEvent) -> CalendarEvent {
        guard store.eventCalendars().contains(where: { $0.id == event.calendarID && $0.title == calendarTitle }) else { return event }
        var event = event
        event.isEditable = false
        return event
    }

    func events(in interval: DateInterval, calendarIDs: Set<String>?) -> [CalendarEvent] {
        store.events(in: interval, calendarIDs: calendarIDs).map(readOnly)
    }

    func eventWindow(in interval: DateInterval, calendarIDs: Set<String>?) -> CalendarEventWindow {
        let locked = Set(store.eventCalendars().filter { $0.title == calendarTitle }.map(\.id))
        return store.eventWindow(in: interval, calendarIDs: calendarIDs).mapEvents { event in
            var result = event
            if locked.contains(event.calendarID) { result.isEditable = false }
            return result
        }
    }

    func event(id: String) -> CalendarEvent? { store.event(id: id).map(readOnly) }
    func planCalendar(id: String?) -> ListInfo? { store.planCalendar(id: id) }
    func createPlanCalendar(named: String) throws -> ListInfo { try store.createPlanCalendar(named: named) }
    func writableCalendars() -> [ListInfo] { store.writableCalendars().filter { $0.title != calendarTitle } }
    func eventCalendars() -> [ListInfo] { store.eventCalendars() }
    func createBlock(_ draft: BlockDraft, in calendarID: String) throws -> CalendarEvent { try store.createBlock(draft, in: calendarID) }
    func createEvent(_ draft: EventDraft) throws -> CalendarEvent { try store.createEvent(draft) }
    func alarms(ofEvent id: String) -> [ReminderOffset] { store.alarms(ofEvent: id) }
    func replaceableAlarms(ofEvent id: String) -> [StoredAlarm]? { store.replaceableAlarms(ofEvent: id) }

    func replaceAlarms(ofEvent id: String, with alarms: [StoredAlarm], wholeSeries: Bool) throws {
        if let event = event(id: id) { try CalendarBlockRules.checkEditable(event) }
        try store.replaceAlarms(ofEvent: id, with: alarms, wholeSeries: wholeSeries)
    }

    func updateEvent(id: String, with draft: EventDraft, span: EventSpan, expectedVersion: String?) throws -> CalendarEvent {
        if let event = event(id: id) { try CalendarBlockRules.checkEditable(event) }
        return try store.updateEvent(id: id, with: draft, span: span, expectedVersion: expectedVersion)
    }

    func deleteEvent(id: String, span: EventSpan, expectedVersion: String?) throws {
        if let event = event(id: id) { try CalendarBlockRules.checkEditable(event) }
        try store.deleteEvent(id: id, span: span, expectedVersion: expectedVersion)
    }
}
#endif
