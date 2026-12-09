import Foundation
import TagwerkCore

/// An alarm of a calendar event exactly as the calendar keeps it: a distance to the start (negative is before) or a fixed moment.
/// Tagwerk stores the alarms it replaces in this form, so it can write them back unchanged.
public struct StoredAlarm: Codable, Hashable, Sendable {
    public var relativeOffset: TimeInterval?
    public var absoluteDate: Date?

    public init(relativeOffset: TimeInterval? = nil, absoluteDate: Date? = nil) {
        self.relativeOffset = relativeOffset
        self.absoluteDate = absoluteDate
    }

    /// Alarms are the same when they agree to the second; the calendar rounds, and a list read back must equal the list written.
    var signature: String {
        if let absoluteDate { return "a\(Int(absoluteDate.timeIntervalSince1970.rounded()))" }
        return "r\(Int((relativeOffset ?? 0).rounded()))"
    }

    /// Whether both lists hold the same alarms, in any order and ignoring duplicates.
    public static func areEquivalent(_ lhs: [StoredAlarm], _ rhs: [StoredAlarm]) -> Bool {
        Set(lhs.map(\.signature)) == Set(rhs.map(\.signature))
    }
}

/// Which events get Tagwerk's default alarms, and how they are told apart (plan "default reminders for calendar events").
public enum EventAlarmHandling {
    /// Events are looked at from the start of today this many days ahead. Chosen to cover a school or work year ahead without reading
    /// the years of far-off series; the planning shows far fewer days and the notification plan reads 60 days. A series counts when
    /// one of its occurrences is in the window, and is then handled as a whole.
    public static let windowDays = 365

    /// The interval of the events that are handled: from the start of today, `windowDays` ahead.
    public static func window(now: Date, calendar: Calendar) -> DateInterval {
        let start = calendar.startOfDay(for: now)
        return DateInterval(start: start, end: calendar.date(byAdding: .day, value: windowDays, to: start) ?? start)
    }

    /// The identity of an event for the set of handled events. It must survive what EventKit changes behind the app:
    /// - all occurrences of a series share one key (a series is handled once);
    /// - the calendar item's external identifier (the UID of the calendar server) is used where there is one, because the event
    ///   identifier can change after a sync; without it the event identifier stands in;
    /// - the calendar is part of the key, because one item can appear in two calendars of an account (Exchange);
    /// - a detached occurrence of a series (it has an own occurrence part in its ID but no rule) is its own key, so changing it does
    ///   not count as handling the series.
    /// An event that is deleted and created again gets a new identifier from the calendar and is handled again; the start is not part
    /// of the key, so moving an event does not apply the defaults a second time.
    public static func key(for event: CalendarEvent) -> String {
        let (scoped, occurrence) = CalendarBlockRules.parseOccurrenceID(event.id)
        let (identifier, _) = CalendarBlockRules.parseCalendarScope(scoped)
        let base = event.externalID.flatMap { $0.isEmpty ? nil : $0 } ?? identifier
        var key = "\(event.calendarID)|\(base)"
        if let occurrence, !event.isRecurring { key += "|\(Int(occurrence.timeIntervalSince1970))" }
        return key
    }

    /// The alarms Tagwerk writes for `offsets` on `event`. Alarms after the start of an event with a time are left out: Tagwerk cannot
    /// show them again, so it would not know it wrote them (see `AlarmMapping.offset`).
    public static func storedAlarms(for offsets: [ReminderOffset], event: CalendarEvent, calendar: Calendar) -> [StoredAlarm] {
        ReminderOffset.normalized(offsets, isAllDay: event.isAllDay).compactMap { offset in
            if case .absolute(let date) = offset { return StoredAlarm(absoluteDate: date) }
            // Rounded to whole seconds: the difference of two dates carries floating-point noise, and the calendar keeps whole seconds.
            guard let distance = AlarmMapping.relativeOffset(for: offset, anchor: event.start, isAllDay: event.isAllDay, calendar: calendar)
            else { return nil }
            let relative = distance.rounded()
            if !event.isAllDay, relative > 0 { return nil }
            return StoredAlarm(relativeOffset: relative)
        }
    }

    /// The events that still wait for their defaults: changeable, not handled yet (`handled` holds keys) and not skipped (Tagwerk
    /// blocks and linked events have their own default). One entry per key; for a series the first occurrence in `events`.
    public static func candidates(in events: [CalendarEvent], handled: Set<String>,
                                  skipping skip: (CalendarEvent) -> Bool) -> [(key: String, event: CalendarEvent)] {
        var seen = Set<String>()
        var result: [(key: String, event: CalendarEvent)] = []
        for event in events.sorted(by: { $0.start < $1.start }) {
            guard EventReminderPolicy.isChangeable(event), !skip(event) else { continue }
            let eventKey = Self.key(for: event)
            guard !handled.contains(eventKey), seen.insert(eventKey).inserted else { continue }
            result.append((eventKey, event))
        }
        return result
    }
}
