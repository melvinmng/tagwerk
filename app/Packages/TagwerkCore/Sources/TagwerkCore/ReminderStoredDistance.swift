import Foundation

/// What the calendar keeps of a reminder at a time of day on an entry with a time (plan KE6b): EventKit stores an alarm as a
/// distance to the start, not as a time of day. "1 day before at 18:00" for an event at 10:00 is kept as "16 hours before" and
/// moves with the event.
public enum ReminderStoredDistance: Equatable, Sendable {
    /// Stored as this distance, in its largest whole unit as it is read back ("16 Stunden vorher").
    case distance(ReminderOffset)
    /// The moment lies after the start; the calendar cannot keep it as an alert before the event.
    case afterStart

    /// `nil` for all-day entries and for everything that is not a time of day: a distance before is stored as it is, and a fixed
    /// moment is not created in Tagwerk.
    public static func of(_ offset: ReminderOffset, start: Date, isAllDay: Bool, calendar: Calendar) -> ReminderStoredDistance? {
        guard !isAllDay, case .at = offset, let moment = offset.fireDate(anchor: start, isAllDay: false, calendar: calendar) else { return nil }
        // The same rounding and unit as when an alarm is read back (AlarmMapping.offset), so preview and row say the same.
        let minutesBefore = Int((start.timeIntervalSince(moment) / 60).rounded())
        guard minutesBefore >= 0 else { return .afterStart }
        return .distance(ReminderOffset.largestUnit(minutes: minutesBefore))
    }

    /// The sentence under the preview; `nil` when there is nothing to say.
    public static func note(for offset: ReminderOffset, start: Date, isAllDay: Bool, subject: ReminderSubject,
                            locale: Locale = .current, calendar: Calendar = .current) -> String? {
        let language = VoiceLanguage.from(locale: locale)
        switch of(offset, start: start, isAllDay: isAllDay, calendar: calendar) {
        case nil:
            return nil
        case .distance(let distance)?:
            let text = ReminderText.describe(distance, subject: subject, isAllDay: false, locale: locale, calendar: calendar)
            return Localized.string("Der Kalender speichert das als „\(text)“. Verschiebst du den Termin, verschiebt sich der Hinweis mit.",
                                    in: language, bundle: .module)
        case .afterStart?:
            return Localized.string("Liegt nach dem Beginn. Der Kalender kann das nicht als Hinweis vor dem Termin speichern.",
                                    in: language, bundle: .module)
        }
    }
}
