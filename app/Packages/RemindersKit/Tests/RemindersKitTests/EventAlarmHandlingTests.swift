import EventKit
import Foundation
import Testing
import TagwerkCore
@testable import RemindersKit

/// Which events get the default alarms and how they are told apart: the key of a handled event, the window, the alarms written for a
/// default list. No store is touched; the events are invented.
struct EventAlarmHandlingTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(month: Int = 12, day: Int, hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func event(id: String = "e1", externalID: String? = "uid-1", calendarID: String = "cal", day: Int = 14, allDay: Bool = false,
                       recurring: Bool = false, editable: Bool = true, invitation: Bool = false, url: URL? = nil) -> CalendarEvent {
        let start = allDay ? calendar.startOfDay(for: date(day: day)) : date(day: day)
        var event = CalendarEvent(id: id, externalID: externalID, calendarID: calendarID, title: "Termin", start: start,
                                  end: start.addingTimeInterval(allDay ? 86_400 : 3600), isAllDay: allDay, url: url, isBusy: true, version: "1")
        event.isRecurring = recurring
        event.isEditable = editable
        event.isInvitation = invitation
        return event
    }

    private func occurrence(_ series: String, day: Int, externalID: String? = "uid-series") -> CalendarEvent {
        event(id: CalendarBlockRules.occurrenceID(eventIdentifier: series, occurrence: date(day: day), isRecurring: true),
              externalID: externalID, day: day, recurring: true)
    }

    // MARK: Key

    @Test func key_ofAnEvent_usesTheExternalIdentifierAndTheCalendar() {
        #expect(EventAlarmHandling.key(for: event()) == "cal|uid-1")
    }

    /// The event identifier can change after a sync; the external identifier does not.
    @Test func key_survivesAChangedEventIdentifier() {
        #expect(EventAlarmHandling.key(for: event(id: "old")) == EventAlarmHandling.key(for: event(id: "new")))
    }

    @Test func key_withoutExternalIdentifier_fallsBackToTheEventIdentifier() {
        #expect(EventAlarmHandling.key(for: event(id: "plain", externalID: nil)) == "cal|plain")
        #expect(EventAlarmHandling.key(for: event(id: "plain", externalID: "")) == "cal|plain")
    }

    @Test func key_ofAllOccurrencesOfASeries_isTheSame() {
        let keys = Set([occurrence("s1", day: 14), occurrence("s1", day: 21), occurrence("s1", day: 28)].map(EventAlarmHandling.key(for:)))
        #expect(keys.count == 1)
    }

    @Test func key_ofTwoSeries_differs() {
        #expect(EventAlarmHandling.key(for: occurrence("s1", day: 14, externalID: "a")) != EventAlarmHandling.key(for: occurrence("s2", day: 14, externalID: "b")))
    }

    /// One item can sit in two calendars of an account (Exchange); each copy is handled on its own.
    @Test func key_ofTheSameItemInTwoCalendars_differs() {
        #expect(EventAlarmHandling.key(for: event(calendarID: "a")) != EventAlarmHandling.key(for: event(calendarID: "b")))
    }

    /// An occurrence moved on its own has an occurrence part in its ID but no rule: it is not the series.
    @Test func key_ofADetachedOccurrence_isItsOwn() {
        var detached = event(id: CalendarBlockRules.occurrenceID(eventIdentifier: "s1", occurrence: date(day: 21), isRecurring: true),
                             externalID: "uid-series", day: 21)
        detached.isRecurring = false
        #expect(EventAlarmHandling.key(for: detached) != EventAlarmHandling.key(for: occurrence("s1", day: 14)))
    }

    /// An ID scoped to a calendar (`<identifier>#<calendar>`) is read through to the identifier.
    @Test func key_ofACalendarScopedID_usesTheIdentifier() {
        #expect(EventAlarmHandling.key(for: event(id: "plain#cal", externalID: nil)) == "cal|plain")
    }

    /// Moving an event does not make it a new one, so the default is not applied a second time.
    @Test func key_doesNotDependOnTheStart() {
        #expect(EventAlarmHandling.key(for: event(day: 14)) == EventAlarmHandling.key(for: event(day: 15)))
    }

    // MARK: Window

    @Test func window_startsToday_andEndsAYearAhead() {
        let window = EventAlarmHandling.window(now: date(day: 9, hour: 15), calendar: calendar)
        #expect(window.start == calendar.startOfDay(for: date(day: 9)))
        #expect(window.end == calendar.date(byAdding: .day, value: 365, to: window.start))
    }

    // MARK: Alarms for a default list

    @Test func storedAlarms_ofATimedEvent_areDistancesBeforeTheStart() {
        let alarms = EventAlarmHandling.storedAlarms(for: [.before(amount: 15, unit: .minutes), .before(amount: 1, unit: .days)],
                                                     event: event(), calendar: calendar)
        #expect(Set(alarms.compactMap(\.relativeOffset)) == [-900, -86_400])
    }

    @Test func storedAlarms_atATimeOfDay_countFromTheStartOfTheEvent() {
        // The day before at 18:00 for an event at 10:00 is 16 hours before.
        let alarms = EventAlarmHandling.storedAlarms(for: [.at(daysBefore: 1, hour: 18, minute: 0)], event: event(), calendar: calendar)
        #expect(alarms.compactMap(\.relativeOffset) == [-16 * 3600])
    }

    /// An alarm after the start of a timed event cannot be shown or removed by Tagwerk again: none is written.
    @Test func storedAlarms_afterTheStartOfATimedEvent_areLeftOut() {
        let alarms = EventAlarmHandling.storedAlarms(for: [.at(daysBefore: 0, hour: 18, minute: 0), .before(amount: 1, unit: .hours)],
                                                     event: event(), calendar: calendar)
        #expect(alarms.compactMap(\.relativeOffset) == [-3600])
    }

    @Test func storedAlarms_ofAnAllDayEvent_countFromTheStartOfTheDay() {
        let alarms = EventAlarmHandling.storedAlarms(for: [.at(daysBefore: 1, hour: 18, minute: 0), .at(daysBefore: 0, hour: 9, minute: 0)],
                                                     event: event(allDay: true), calendar: calendar)
        #expect(alarms.compactMap(\.relativeOffset).sorted() == [TimeInterval(-21_600), TimeInterval(32_400)])
    }

    @Test func storedAlarms_ofTheDefaultNone_areEmpty() {
        #expect(EventAlarmHandling.storedAlarms(for: [], event: event(), calendar: calendar).isEmpty)
    }

    // MARK: Candidates

    @Test func candidates_takeOnePerSeries() {
        let found = EventAlarmHandling.candidates(in: [occurrence("s1", day: 28), occurrence("s1", day: 14), occurrence("s1", day: 21)],
                                                  handled: [], skipping: { _ in false })
        #expect(found.count == 1)
        // The first occurrence stands for the series.
        #expect(found.first?.event.start == date(day: 14))
    }

    @Test func candidates_leaveHandledEventsAlone() {
        let handled = Set([EventAlarmHandling.key(for: event(externalID: "uid-1"))])
        let found = EventAlarmHandling.candidates(in: [event(externalID: "uid-1"), event(id: "e2", externalID: "uid-2")], handled: handled,
                                                  skipping: { _ in false })
        #expect(found.map(\.event.id) == ["e2"])
    }

    @Test func candidates_leaveReadOnlyEventsAndInvitationsAlone() {
        let events = [event(id: "ro", externalID: "a", editable: false), event(id: "inv", externalID: "b", invitation: true),
                      event(id: "ok", externalID: "c")]
        #expect(EventAlarmHandling.candidates(in: events, handled: [], skipping: { _ in false }).map(\.event.id) == ["ok"])
    }

    @Test func candidates_leaveSkippedEventsAlone() {
        let block = event(id: "block", externalID: "b", url: TaskLinkURL.make(TaskID(source: .local, rawValue: "A")))
        let events = [block, event(id: "plain", externalID: "p")]
        let found = EventAlarmHandling.candidates(in: events, handled: [], skipping: { $0.url != nil })
        #expect(found.map(\.event.id) == ["plain"])
    }

    // MARK: Stored alarms

    @Test func storedAlarms_areTheSameWhenTheyAgreeToTheSecond() {
        let left = [StoredAlarm(relativeOffset: -900), StoredAlarm(absoluteDate: date(day: 1))]
        let right = [StoredAlarm(absoluteDate: date(day: 1)), StoredAlarm(relativeOffset: -900.4)]
        #expect(StoredAlarm.areEquivalent(left, right))
        #expect(!StoredAlarm.areEquivalent(left, [StoredAlarm(relativeOffset: -900)]))
        #expect(StoredAlarm.areEquivalent([], []))
    }

    // MARK: Alarms of an EKEvent

    @Test func replaceableAlarms_ofAnEvent_skipLocationAlarmsAndAlarmsAfterTheStart() {
        let event = EKEvent(eventStore: EKEventStore())
        event.startDate = date(day: 14)
        event.endDate = date(day: 14, hour: 11)
        event.addAlarm(EKAlarm(relativeOffset: -900))
        event.addAlarm(EKAlarm(absoluteDate: date(day: 12)))
        event.addAlarm(EKAlarm(relativeOffset: 600))
        let place = EKAlarm(relativeOffset: -60)
        place.structuredLocation = EKStructuredLocation(title: "Büro")
        event.addAlarm(place)
        let stored = EventKitGateway.replaceableAlarms(of: event)
        #expect(Set(stored.map(\.signature)) == Set([StoredAlarm(relativeOffset: -900), StoredAlarm(absoluteDate: date(day: 12))].map(\.signature)))
    }
}
