import Foundation
import Testing
@testable import TagwerkCore

/// Which reminders an ordinary calendar event gets: the one rule behind the bell, the notification plan and the detail sheet.
struct EventReminderPolicyTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        return calendar
    }()
    let oneHour: ReminderOffset = .before(amount: 1, unit: .hours)
    let oneDay: ReminderOffset = .before(amount: 1, unit: .days)
    let fifteenMinutes: ReminderOffset = .before(amount: 15, unit: .minutes)

    private func date(_ day: Int, _ hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func event(id: String = "e", day: Int = 14, allDay: Bool = false, editable: Bool = true, invitation: Bool = false,
                       recurring: Bool = false) -> CalendarEvent {
        let start = allDay ? calendar.startOfDay(for: date(day)) : date(day)
        var event = CalendarEvent(id: id, externalID: nil, calendarID: "c", title: "Termin", start: start,
                                  end: start.addingTimeInterval(allDay ? 86_400 : 3600), isAllDay: allDay, url: nil, isBusy: true, version: "1")
        event.isEditable = editable
        event.isInvitation = invitation
        event.isRecurring = recurring
        return event
    }

    private func defaults(timed: [ReminderOffset] = [], allDay: [ReminderOffset] = []) -> ReminderDefaults {
        var result = ReminderDefaults()
        result.set(timed, for: .event, isAllDay: false)
        result.set(allDay, for: .event, isAllDay: true)
        return result
    }

    private func offsets(_ event: CalendarEvent, lists: [String: [ReminderOverride]] = [:], defaults: ReminderDefaults) -> [ReminderOffset] {
        let series = CalendarBlockRulesStub.series(of: event.id)
        return EventReminderPolicy.notificationOffsets(for: event, seriesKey: series, lists: lists, defaults: defaults, calendar: calendar)
    }

    private func list(_ id: String, scope: ReminderOverride.Scope, _ offsets: [ReminderOffset],
                      storage: ReminderOverride.Storage = .tagwerk) -> [String: [ReminderOverride]] {
        let key = ReminderOverride.key(eventSeries: CalendarBlockRulesStub.series(of: id))
        return [key: [ReminderOverride(itemKey: key, scope: scope, storage: storage, offsets: offsets)]]
    }

    // MARK: Who follows the default

    @Test func changeableEvent_hasNoDefaultNotifications() {
        #expect(EventReminderPolicy.isChangeable(event()))
        #expect(EventReminderPolicy.defaultNotifications(for: event(), defaults: defaults(timed: [oneHour])).isEmpty)
    }

    @Test func readOnlyEventAndInvitation_followTheDefault() {
        let setting = defaults(timed: [oneHour], allDay: [oneDay])
        #expect(EventReminderPolicy.defaultNotifications(for: event(editable: false), defaults: setting) == [oneHour])
        #expect(EventReminderPolicy.defaultNotifications(for: event(invitation: true), defaults: setting) == [oneHour])
        #expect(EventReminderPolicy.defaultNotifications(for: event(allDay: true, editable: false), defaults: setting) == [oneDay])
    }

    @Test func theDefaultNone_givesNothing() {
        #expect(offsets(event(editable: false), defaults: defaults()).isEmpty)
    }

    // MARK: Resolution

    @Test func readOnlyEvent_withoutAListOfItsOwn_getsTheDefault() {
        #expect(offsets(event(editable: false), defaults: defaults(timed: [oneHour, fifteenMinutes]))
                == ReminderOffset.normalized([oneHour, fifteenMinutes], isAllDay: false))
    }

    @Test func readOnlyEvent_ownListReplacesTheDefault() {
        let lists = list("e", scope: .occurrence("e"), [oneDay])
        #expect(offsets(event(editable: false), lists: lists, defaults: defaults(timed: [oneHour])) == [oneDay])
    }

    /// An empty list of its own is "none", not "no list": the default must not come back.
    @Test func readOnlyEvent_ownEmptyListMeansNone() {
        let lists = list("e", scope: .occurrence("e"), [])
        #expect(offsets(event(editable: false), lists: lists, defaults: defaults(timed: [oneHour])).isEmpty)
    }

    @Test func changeableEvent_withoutAList_plansNothingWhateverTheDefaultSays() {
        #expect(offsets(event(), defaults: defaults(timed: [oneHour])).isEmpty)
    }

    @Test func changeableEvent_withAList_getsIt() {
        #expect(offsets(event(), lists: list("e", scope: .occurrence("e"), [oneHour]), defaults: defaults()) == [oneHour])
    }

    @Test func listOfAnotherEvent_doesNotApply() {
        #expect(offsets(event(editable: false), lists: list("other", scope: .occurrence("other"), [oneDay]),
                        defaults: defaults(timed: [oneHour])) == [oneHour])
    }

    // MARK: Recurring events

    @Test func series_listFromADay_appliesOnlyFromThatDay() {
        let first = event(id: "serie|\(Int(date(14).timeIntervalSince1970))", day: 14, recurring: true)
        let later = event(id: "serie|\(Int(date(21).timeIntervalSince1970))", day: 21, recurring: true)
        let earlier = event(id: "serie|\(Int(date(7).timeIntervalSince1970))", day: 7, recurring: true)
        let lists = list("serie", scope: .seriesFrom(PlanDay(date: first.start, calendar: calendar)), [oneDay])
        #expect(offsets(first, lists: lists, defaults: defaults()) == [oneDay])
        #expect(offsets(later, lists: lists, defaults: defaults()) == [oneDay])
        #expect(offsets(earlier, lists: lists, defaults: defaults()).isEmpty)
    }

    @Test func series_occurrenceList_appliesOnlyToThatOccurrence() {
        let first = event(id: "serie|\(Int(date(14).timeIntervalSince1970))", day: 14, recurring: true)
        let later = event(id: "serie|\(Int(date(21).timeIntervalSince1970))", day: 21, recurring: true)
        let lists = list(first.id, scope: .occurrence(first.id), [oneHour])
        #expect(offsets(first, lists: lists, defaults: defaults()) == [oneHour])
        #expect(offsets(later, lists: lists, defaults: defaults()).isEmpty)
    }

    /// The alarms Tagwerk wrote to an event are not notifications: a list stored as `.eventKit` plans nothing.
    @Test func listStoredAsCalendarAlarms_isNoNotification() {
        let lists = list("e", scope: .occurrence("e"), [oneHour], storage: .eventKit)
        #expect(offsets(event(editable: false), lists: lists, defaults: defaults(timed: [oneDay])).isEmpty)
    }

    // MARK: All-day events

    @Test func allDayEvent_followsItsOwnDefaultList() {
        let setting = defaults(timed: [oneHour], allDay: [oneDay])
        #expect(offsets(event(allDay: true, editable: false), defaults: setting) == [oneDay])
    }
}

/// The identifier of the series of an event ID ("<identifier>|<seconds>"), as `seriesIdentifier(of:)` of the app takes it.
private enum CalendarBlockRulesStub {
    static func series(of id: String) -> String {
        guard let separator = id.lastIndex(of: "|"), Int(id[id.index(after: separator)...]) != nil else { return id }
        return String(id[..<separator])
    }
}
