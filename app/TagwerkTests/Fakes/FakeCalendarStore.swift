import Foundation
import RemindersKit
import TagwerkCore

/// In-memory calendar; tests can change versions to simulate edits in the Calendar app.
@MainActor
final class FakeCalendarStore: CalendarStore {
    var calendarAccessState: AccessState = .fullAccess
    var storedEvents: [CalendarEvent] = []
    /// Runs at the start of every update, so a test can change the calendar between a read and the write.
    var beforeUpdate: (() -> Void)?
    var calendars: [ListInfo] = [ListInfo(id: "plan", title: "Tagwerk", colorHex: nil, kind: .calDAV)]
    private var counter = 0
    /// Alarms by event ID, set by `createEvent` and `updateEvent` when the draft carries alarms.
    var alarmsByEvent: [String: [ReminderOffset]] = [:]
    /// The span of every `updateEvent`, in order.
    private(set) var updateSpans: [EventSpan] = []
    /// A call that changes the calendar.
    enum Write: Equatable { case createEvent, createBlock, updateEvent, deleteEvent, replaceAlarms }
    /// Every call that changes the calendar, in order. Reads are not listed.
    private(set) var writes: [Write] = []
    /// Makes `createEvent` throw this error (after it was counted), to test a failing write.
    var createEventError: Error?
    var createBlockError: Error?
    /// How often events were read with `events(in:calendarIDs:)`.
    private(set) var readCount = 0

    func alarms(ofEvent id: String) -> [ReminderOffset] { alarmsByEvent[id] ?? [] }

    /// The event as a read returns it: with the alarms of `alarmsByEvent`. `storedEvents` itself stays without alarms.
    private func withAlarms(_ event: CalendarEvent) -> CalendarEvent {
        var result = event
        result.alarms = alarmsByEvent[event.id] ?? []
        return result
    }

    func events(in interval: DateInterval, calendarIDs: Set<String>?) -> [CalendarEvent] {
        readCount += 1
        guard calendarAccessState == .fullAccess else { return [] }
        return storedEvents.filter { $0.end > interval.start && $0.start < interval.end && (calendarIDs?.contains($0.calendarID) ?? true) }
            .map(withAlarms)
    }

    func event(id: String) -> CalendarEvent? { storedEvents.first { $0.id == id }.map(withAlarms) }

    func planCalendar(id: String?) -> ListInfo? { calendars.first { $0.id == id } }

    var planCreationError: Error?

    func createPlanCalendar(named: String) throws -> ListInfo {
        if let planCreationError { throw planCreationError }
        let info = ListInfo(id: "new-plan", title: named, colorHex: nil, kind: .calDAV)
        calendars.append(info)
        return info
    }

    func createBlock(_ draft: BlockDraft, in calendarID: String) throws -> CalendarEvent {
        writes.append(.createBlock)
        if let createBlockError { throw createBlockError }
        counter += 1
        let event = CalendarEvent(id: "block-\(counter)", externalID: nil, calendarID: calendarID, title: draft.title,
                                  start: draft.start, end: draft.end, isAllDay: false, url: TaskLinkURL.make(draft.taskID),
                                  isBusy: true, version: "v\(counter)")
        storedEvents.append(event)
        if !draft.alarms.isEmpty { alarmsByEvent[event.id] = draft.alarms }
        return withAlarms(event)
    }

    func writableCalendars() -> [ListInfo] { calendars }

    func eventCalendars() -> [ListInfo] { calendars }

    func createEvent(_ draft: EventDraft) throws -> CalendarEvent {
        writes.append(.createEvent)
        if let createEventError { throw createEventError }
        counter += 1
        var event = CalendarEvent(id: "event-\(counter)", externalID: nil, calendarID: draft.calendarID, title: draft.title,
                                  start: draft.start, end: draft.end, isAllDay: draft.isAllDay, url: draft.url,
                                  isBusy: true, version: "v\(counter)")
        event.notes = draft.notes
        event.location = draft.location
        storedEvents.append(event)
        if let alarms = draft.alarms { alarmsByEvent[event.id] = alarms }
        return withAlarms(event)
    }

    /// `.futureEvents` applies the title and the time shift to every later occurrence of the same series ("<id>|<seconds>").
    func updateEvent(id: String, with draft: EventDraft, span: EventSpan, expectedVersion: String?) throws -> CalendarEvent {
        beforeUpdate?()
        writes.append(.updateEvent)
        guard let index = storedEvents.firstIndex(where: { $0.id == id }) else { throw TaskWriteError.notFound }
        let current = storedEvents[index]
        try CalendarBlockRules.checkEditable(current)
        try CalendarBlockRules.checkVersion(of: current, expected: expectedVersion)
        let shift = draft.start.timeIntervalSince(current.start)
        let length = draft.end.timeIntervalSince(draft.start)
        let series = CalendarBlockRules.parseOccurrenceID(id).0
        updateSpans.append(span)
        for position in storedEvents.indices {
            let other = storedEvents[position]
            let affected = position == index
                || (span == .futureEvents && current.isRecurring
                    && CalendarBlockRules.parseOccurrenceID(other.id).0 == series && other.start > current.start)
            guard affected else { continue }
            counter += 1
            storedEvents[position].title = draft.title
            storedEvents[position].start = other.start.addingTimeInterval(shift)
            storedEvents[position].end = storedEvents[position].start.addingTimeInterval(length)
            storedEvents[position].isAllDay = draft.isAllDay
            storedEvents[position].url = draft.url
            storedEvents[position].notes = draft.notes
            storedEvents[position].location = draft.location
            storedEvents[position].calendarID = draft.calendarID
            storedEvents[position].version = "v\(counter)"
            if let alarms = draft.alarms { alarmsByEvent[storedEvents[position].id] = alarms }
        }
        return withAlarms(storedEvents[index])
    }

    func deleteEvent(id: String, span: EventSpan, expectedVersion: String?) throws {
        writes.append(.deleteEvent)
        guard let index = storedEvents.firstIndex(where: { $0.id == id }) else { throw TaskWriteError.notFound }
        let current = storedEvents[index]
        try CalendarBlockRules.checkEditable(current)
        try CalendarBlockRules.checkVersion(of: current, expected: expectedVersion)
        let series = CalendarBlockRules.parseOccurrenceID(id).0
        storedEvents.removeAll { other in
            other.id == id || (span == .futureEvents && current.isRecurring
                               && CalendarBlockRules.parseOccurrenceID(other.id).0 == series && other.start > current.start)
        }
    }

    /// Counted like every other write; the fake cannot change alarms of stored events, as before.
    func replaceAlarms(ofEvent id: String, with alarms: [StoredAlarm], wholeSeries: Bool) throws {
        writes.append(.replaceAlarms)
        throw TaskWriteError.failed("This calendar cannot be changed.")
    }
}
