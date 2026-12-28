import Foundation
import TagwerkCore

/// A time block to write into the plan calendar.
public struct BlockDraft: Sendable, Equatable {
    public var title: String
    public var start: Date
    public var end: Date
    public var taskID: TaskID
    /// Alarms of the new block; an empty list writes none.
    public var alarms: [ReminderOffset]

    public init(title: String, start: Date, end: Date, taskID: TaskID, alarms: [ReminderOffset] = []) {
        self.title = title
        self.start = start
        self.end = end
        self.taskID = taskID
        self.alarms = alarms
    }
}

/// Which occurrences of a series a change affects (maps to `EKSpan`).
public enum EventSpan: Sendable, Hashable {
    case thisEvent, futureEvents
}

/// The editable fields of a calendar event.
public struct EventDraft: Sendable, Equatable {
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var calendarID: String
    public var notes: String?
    public var location: String?
    public var url: URL?
    /// Alarms of the event; `nil` leaves the alarms as they are. A list replaces the alarms of the event, except those
    /// Tagwerk cannot show (after the start, location based), which stay.
    public var alarms: [ReminderOffset]?

    public init(title: String, start: Date, end: Date, isAllDay: Bool, calendarID: String, notes: String?,
                location: String?, url: URL?, alarms: [ReminderOffset]? = nil) {
        self.alarms = alarms
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.calendarID = calendarID
        self.notes = notes
        self.location = location
        self.url = url
    }

    public init(_ event: CalendarEvent) {
        self.init(title: event.title, start: event.start, end: event.end, isAllDay: event.isAllDay,
                  calendarID: event.calendarID, notes: event.notes, location: event.location, url: event.url)
    }

    /// `false` when the event ends before it starts, which EventKit rejects.
    public var hasValidRange: Bool { end >= start }

    /// Moves the start and shifts the end by the same distance, so the duration stays (like Apple Calendar). An inverted
    /// range is repaired to an event without length.
    public mutating func moveStart(to newStart: Date) {
        let duration = max(0, end.timeIntervalSince(start))
        start = newStart
        end = newStart.addingTimeInterval(duration)
    }
}

/// One short-lived EventKit read. Resolve duplicate IDs after slicing so a copy
/// on an adjacent day or in a hidden calendar cannot change a visible event's ID.
public struct CalendarEventWindow: Sendable {
    private let interval: DateInterval
    private let calendarIDs: Set<String>?
    private let records: [CalendarEvent]

    public init(interval: DateInterval, calendarIDs: Set<String>?, events: [CalendarEvent]) {
        self.interval = interval
        self.calendarIDs = calendarIDs
        self.records = events
    }

    /// Store decorators can adjust the records without resolving IDs across the entire window.
    public func mapEvents(_ transform: (CalendarEvent) -> CalendarEvent) -> CalendarEventWindow {
        CalendarEventWindow(interval: interval, calendarIDs: calendarIDs, events: records.map(transform))
    }

    /// A missing result means the requested range or calendars need a separate fetch.
    public func events(in slice: DateInterval, calendarIDs selected: Set<String>?) -> [CalendarEvent]? {
        guard interval.start <= slice.start, slice.end <= interval.end else { return nil }
        if let calendarIDs {
            guard let selected, selected.isSubset(of: calendarIDs) else { return nil }
        }
        let matches = records.filter { event in
            event.start < slice.end && event.end > slice.start && (selected?.contains(event.calendarID) ?? true)
        }
        return CalendarBlockRules.uniqueIDs(matches)
    }
}

/// Read access to calendar events and write access to every writable calendar (design §13.10).
@MainActor
public protocol CalendarStore: AnyObject {
    var calendarAccessState: AccessState { get }
    func events(in interval: DateInterval, calendarIDs: Set<String>?) -> [CalendarEvent]
    /// Fetch adjacent periods in one call. Each smaller read resolves its own identifier collisions.
    func eventWindow(in interval: DateInterval, calendarIDs: Set<String>?) -> CalendarEventWindow
    func event(id: String) -> CalendarEvent?
    /// The plan calendar if it still exists and is writable.
    func planCalendar(id: String?) -> ListInfo?
    func createPlanCalendar(named: String) throws -> ListInfo
    /// Event calendars that allow changes.
    func writableCalendars() -> [ListInfo]
    /// All event calendars (names for the event detail).
    func eventCalendars() -> [ListInfo]
    func createBlock(_ draft: BlockDraft, in calendarID: String) throws -> CalendarEvent
    func createEvent(_ draft: EventDraft) throws -> CalendarEvent
    /// Throws a conflict when `expectedVersion` is stale, `.notFound` when gone, and refuses read-only events.
    func updateEvent(id: String, with draft: EventDraft, span: EventSpan, expectedVersion: String?) throws -> CalendarEvent
    func deleteEvent(id: String, span: EventSpan, expectedVersion: String?) throws
    /// The time alarms of an event (one occurrence for a series), for the editor.
    func alarms(ofEvent id: String) -> [ReminderOffset]
    /// The alarms of an event that Tagwerk can replace (time based: before the start or at a fixed moment), exactly as stored. For a
    /// series these are the alarms of the series. `nil` when the event is not found or the store cannot read alarms.
    func replaceableAlarms(ofEvent id: String) -> [StoredAlarm]?
    /// Replaces the alarms Tagwerk can replace (see `replaceableAlarms`) by `alarms`; the others (location based, after the start)
    /// stay. `wholeSeries` writes the alarms to the series the event belongs to instead of to one occurrence. Refuses read-only
    /// events and invitations, throws `.notFound` for an event that is gone.
    func replaceAlarms(ofEvent id: String, with alarms: [StoredAlarm], wholeSeries: Bool) throws
}

public extension CalendarStore {
    func eventWindow(in interval: DateInterval, calendarIDs: Set<String>?) -> CalendarEventWindow {
        CalendarEventWindow(interval: interval, calendarIDs: calendarIDs, events: events(in: interval, calendarIDs: calendarIDs))
    }

    /// Stores without alarm support report none.
    func alarms(ofEvent id: String) -> [ReminderOffset] { [] }

    func replaceableAlarms(ofEvent id: String) -> [StoredAlarm]? { nil }

    func replaceAlarms(ofEvent id: String, with alarms: [StoredAlarm], wholeSeries: Bool) throws {
        throw TaskWriteError.failed(String(localized: "Dieser Kalender kann nicht geändert werden.", bundle: .module))
    }

    /// Moves one occurrence of a time block, keeping its other fields.
    func moveBlock(id: String, to start: Date, end: Date, expectedVersion: String?) throws -> CalendarEvent {
        guard let current = event(id: id) else { throw TaskWriteError.notFound }
        var draft = EventDraft(current)
        draft.start = start
        draft.end = end
        return try updateEvent(id: id, with: draft, span: .thisEvent, expectedVersion: expectedVersion)
    }

    func deleteBlock(id: String, expectedVersion: String?) throws {
        try deleteEvent(id: id, span: .thisEvent, expectedVersion: expectedVersion)
    }
}

/// Pure rules shared by the EventKit implementation and tests.
public enum CalendarBlockRules {
    /// The note of a block Tagwerk wrote, in the app language of that moment.
    public static var blockNotes: String { blockNotes(in: .app) }

    /// The note of a block in `language`; existing blocks keep the language they were written in.
    public static func blockNotes(in language: VoiceLanguage) -> String {
        Localized.string("Geplant mit Tagwerk", in: language, bundle: .module)
    }

    /// Whether `notes` is the note of a Tagwerk block, whatever language it was written in.
    public static func isBlockNote(_ notes: String) -> Bool {
        VoiceLanguage.allCases.contains { notes == blockNotes(in: $0) }
    }

    public static func checkVersion(of event: CalendarEvent, expected: String?) throws {
        if let expected, expected != event.version {
            throw TaskWriteError.failed(String(localized: "Der Termin wurde inzwischen geändert.", bundle: .module))
        }
    }

    public static func checkEditable(_ event: CalendarEvent) throws {
        if !event.isEditable || event.isInvitation {
            throw TaskWriteError.failed(String(localized: "Dieser Termin kann in Tagwerk nicht geändert werden.", bundle: .module))
        }
    }

    /// Recurring events get one ID per occurrence: "<eventIdentifier>|<occurrence seconds>".
    public static func occurrenceID(eventIdentifier: String, occurrence: Date, isRecurring: Bool) -> String {
        isRecurring ? "\(eventIdentifier)|\(Int(occurrence.timeIntervalSince1970))" : eventIdentifier
    }

    /// Events that share an ID within one fetch (seen with subscribed calendars) get their occurrence start
    /// appended, so every event stays distinguishable; unique IDs stay unchanged.
    /// The same item can also appear in two calendars of one account (e.g. Exchange: a lecture and its "Busy"
    /// copy) with one identifier; those IDs get the calendar as well (`<identifier>#<calendarID>|<seconds>`).
    public static func uniqueIDs(_ events: [CalendarEvent]) -> [CalendarEvent] {
        let groups = Dictionary(grouping: events, by: \.id)
        return events.map { event in
            guard let group = groups[event.id], group.count > 1 else { return event }
            var event = event
            let (identifier, occurrence) = parseOccurrenceID(event.id)
            let spansCalendars = Set(group.map(\.calendarID)).count > 1
            let scoped = spansCalendars ? "\(identifier)#\(event.calendarID)" : identifier
            event.id = occurrenceID(eventIdentifier: scoped, occurrence: occurrence ?? event.start, isRecurring: true)
            return event
        }
    }

    /// Splits `<identifier>#<calendarID>` (see `uniqueIDs`); plain identifiers have no calendar.
    public static func parseCalendarScope(_ identifier: String) -> (String, String?) {
        guard let separator = identifier.lastIndex(of: "#") else { return (identifier, nil) }
        return (String(identifier[..<separator]), String(identifier[identifier.index(after: separator)...]))
    }

    public static func parseOccurrenceID(_ id: String) -> (String, Date?) {
        guard let separator = id.lastIndex(of: "|"), let seconds = Int(id[id.index(after: separator)...]) else {
            return (id, nil)
        }
        return (String(id[..<separator]), Date(timeIntervalSince1970: TimeInterval(seconds)))
    }
}
