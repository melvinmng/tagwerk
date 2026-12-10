import Foundation
import Testing
@testable import TagwerkCore

/// Tagwerk notifications for ordinary calendar events that carry a list of their own (plan KE4b).
struct NotificationPlanEventRemindersTests {
    let calendar = makeCalendar()
    /// Wednesday, 18 Nov 2026, 08:00 in Berlin.
    var now: Date { at(18, 8, 0) }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { instant(2026, 11, day, hour, minute, in: calendar) }

    private func event(_ id: String, start: Date, allDay: Bool = false) -> CalendarEvent {
        CalendarEvent(id: id, externalID: nil, calendarID: "work", title: "Termin \(id)", start: start,
                      end: start.addingTimeInterval(3600), isAllDay: allDay, url: nil, isBusy: true, version: "1")
    }

    private func list(_ seriesID: String, _ offsets: [ReminderOffset], scope: ReminderOverride.Scope = .always,
                      storage: ReminderOverride.Storage = .tagwerk) -> [String: [ReminderOverride]] {
        let key = ReminderOverride.key(eventSeries: seriesID)
        return [key: [ReminderOverride(itemKey: key, scope: scope, storage: storage, offsets: offsets)]]
    }

    private func rules(overrides: [String: [ReminderOverride]] = [:], seriesKey: [String: String] = [:],
                       deadlines: Bool = true, limit: Int = 50, quietHours: QuietHours? = nil,
                       defaults: ReminderDefaults? = nil) -> NotificationRules {
        NotificationRules(leadTimeMinutes: 120, includesDeadlineCalendars: deadlines, limit: limit, minimumDelay: 0,
                          quietHours: quietHours, defaults: defaults, overrides: overrides, seriesKey: seriesKey)
    }

    private func result(tasks: [TaskItem] = [], deadlines: [CalendarEvent] = [], events: [CalendarEvent],
                        rules: NotificationRules, locale: String = "de_DE") -> NotificationPlanResult {
        notificationPlanResult(tasks: tasks, deadlineEvents: deadlines, eventReminders: events, rules: rules, now: now,
                               calendar: calendar, locale: Locale(identifier: locale))
    }

    @Test func eventReminder_withOwnList_isPlanned() {
        let item = event("e1", start: at(20, 10, 15))
        let plan = result(events: [item], rules: rules(overrides: list("e1", [.before(amount: 1, unit: .days)]))).notifications
        #expect(plan.count == 1)
        #expect(plan.first?.id == PlannedNotification.identifier(forEvent: "e1", index: 0))
        #expect(plan.first?.fireDate == at(19, 10, 15))
        #expect(plan.first?.title == "Termin e1")
        // Fires on the 19th, so the 20th is "tomorrow" from the notification's point of view.
        #expect(plan.first?.body == "Termin morgen um 10:15")
        #expect(plan.first?.target == .event(id: "e1", day: PlanDay(year: 2026, month: 11, day: 20)))
        #expect(plan.first?.source == nil)
    }

    @Test func eventReminder_withoutOwnList_plansNothing() {
        // The deadline default must not leak into ordinary events.
        var defaults = ReminderDefaults(timed: [.deadline: [.before(amount: 1, unit: .hours)]], allDay: [:])
        defaults.set([.before(amount: 1, unit: .hours)], for: .event, isAllDay: false)
        let item = event("e1", start: at(20, 10))
        #expect(result(events: [item], rules: rules(defaults: defaults)).notifications.isEmpty)
        // A list of another event does not apply either.
        let other = rules(overrides: list("other", [.before(amount: 1, unit: .hours)]))
        #expect(result(events: [item], rules: other).notifications.isEmpty)
    }

    @Test func eventReminder_emptyOwnList_plansNothing() {
        let item = event("e1", start: at(20, 10))
        #expect(result(events: [item], rules: rules(overrides: list("e1", []))).notifications.isEmpty)
    }

    @Test func eventReminder_withCalendarAlarmStorage_plansNothing() {
        let item = event("e1", start: at(20, 10))
        let alarms = list("e1", [.before(amount: 1, unit: .hours)], storage: .eventKit)
        #expect(result(events: [item], rules: rules(overrides: alarms)).notifications.isEmpty)
    }

    @Test func eventReminder_ofADeadline_isPlannedOnceAsDeadline() {
        let item = event("e1", start: at(20, 10))
        let defaults = ReminderDefaults(timed: [.deadline: [.before(amount: 2, unit: .hours)]], allDay: [:])
        let own = rules(overrides: list("e1", [.before(amount: 1, unit: .days), .before(amount: 30, unit: .minutes)]), defaults: defaults)
        let plan = result(deadlines: [item], events: [item], rules: own).notifications
        // Only the deadline list counts; the dormant event list stays stored but plans nothing.
        #expect(plan.map(\.id) == [PlannedNotification.identifier(forEvent: "e1", index: 0)])
        #expect(plan.map(\.fireDate) == [at(20, 8)])
        #expect(plan.first?.body == "Deadline heute um 10:00")
    }

    @Test func eventReminder_ofAMarkedEvent_whileDeadlinesAreOff_isPlannedAsEvent() {
        let item = event("e1", start: at(20, 10))
        let off = rules(overrides: list("e1", [.before(amount: 1, unit: .hours)]), deadlines: false)
        let plan = result(deadlines: [item], events: [item], rules: off).notifications
        #expect(plan.map(\.fireDate) == [at(20, 9)])
        #expect(plan.first?.body.hasPrefix("Termin ") == true)
    }

    @Test func eventReminder_listedTwice_isPlannedOnce() {
        let item = event("e1", start: at(20, 10))
        let plan = result(events: [item, item], rules: rules(overrides: list("e1", [.before(amount: 1, unit: .hours)]))).notifications
        #expect(plan.count == 1)
    }

    @Test func eventReminder_series_usesTheSeriesListAndTheOccurrenceList() {
        let first = event("s@1", start: at(20, 10))
        let second = event("s@2", start: at(27, 10))
        let key = ReminderOverride.key(eventSeries: "s")
        let overrides = [key: [
            ReminderOverride(itemKey: key, scope: .seriesFrom(PlanDay(year: 2026, month: 11, day: 20)), offsets: [.before(amount: 1, unit: .hours)]),
            ReminderOverride(itemKey: key, scope: .occurrence("s@2"), offsets: [.before(amount: 1, unit: .days)]),
        ]]
        let plan = result(events: [first, second], rules: rules(overrides: overrides, seriesKey: ["s@1": "s", "s@2": "s"])).notifications
        let dates = Dictionary(uniqueKeysWithValues: plan.map { ($0.target, $0.fireDate) })
        #expect(dates[.event(id: "s@1", day: PlanDay(year: 2026, month: 11, day: 20))] == at(20, 9))
        #expect(dates[.event(id: "s@2", day: PlanDay(year: 2026, month: 11, day: 27))] == at(26, 10))
        #expect(plan.count == 2)
    }

    @Test func eventReminder_allDay_countsFromTheStartOfTheDay() {
        let item = event("e1", start: at(21, 0), allDay: true)
        let plan = result(events: [item], rules: rules(overrides: list("e1", [.at(daysBefore: 1, hour: 18, minute: 0), .before(amount: 2, unit: .days)]))).notifications
        #expect(plan.map(\.fireDate) == [at(19, 0), at(20, 18)])
        #expect(plan.map(\.body) == ["Termin am Sa., 21.11., ganztägig", "Termin morgen, ganztägig"])
    }

    @Test func eventReminder_respectsQuietHours() {
        let item = event("e1", start: at(20, 6, 30))
        let quiet = QuietHours(startMinutes: 22 * 60, endMinutes: 7 * 60)
        let plan = result(events: [item], rules: rules(overrides: list("e1", [.before(amount: 0, unit: .minutes)]), quietHours: quiet)).notifications
        #expect(plan.map(\.fireDate) == [at(20, 7)])
        #expect(plan.first?.body == "Termin hat heute um 06:30 begonnen")
    }

    @Test func eventReminders_shareTheLimitWithTasksAndDeadlines() {
        // 40 tasks fire from 10:00 on day 25; ten event lists fire earlier (day 24) and one deadline sits in between.
        let tasks = (0..<40).map { (minute: Int) in
            makeItem("T\(minute)", due: DueDate(year: 2026, month: 11, day: 25, hour: 10, minute: minute), source: .local)
        }
        let events = (0..<10).map { event("e\($0)", start: at(24, 10, $0)) }
        var overrides: [String: [ReminderOverride]] = [:]
        for index in 0..<10 { overrides.merge(list("e\(index)", [.before(amount: 15, unit: .minutes)])) { $1 } }
        var limited = rules(overrides: overrides, limit: NotificationBudget.tasksAndDeadlines,
                            defaults: ReminderDefaults(timed: [.localTask: [.before(amount: 0, unit: .minutes)]], allDay: [:]))
        limited.taskSources = [.local]
        let plan = result(tasks: tasks, events: events, rules: limited)
        #expect(plan.notifications.count == 44)
        #expect(plan.omittedCount == 6)
        // The earliest win: all ten event reminders and the first 34 tasks.
        #expect(plan.notifications.filter { $0.id.hasPrefix(PlannedNotification.eventIdentifierPrefix) }.count == 10)
        #expect(plan.notifications.last?.title == "T33")
    }

    @Test func eventReminder_text_hasNoDeadlineWording_inBothLanguages() {
        let timed = event("a", start: at(20, 10, 15))
        let allDay = event("b", start: at(21, 0), allDay: true)
        var overrides = list("a", [.before(amount: 1, unit: .hours)])
        overrides.merge(list("b", [.before(amount: 1, unit: .days)])) { $1 }
        for locale in ["de_DE", "en_US"] {
            let plan = result(events: [timed, allDay], rules: rules(overrides: overrides), locale: locale).notifications
            #expect(plan.count == 2)
            #expect(plan.allSatisfy { !$0.body.localizedCaseInsensitiveContains("Deadline") }, "\(locale)")
        }
        let english = result(events: [timed, allDay], rules: rules(overrides: overrides), locale: "en_US").notifications
        let byTitle = Dictionary(uniqueKeysWithValues: english.map { ($0.title, $0.body) })
        #expect(byTitle["Termin a"]?.hasPrefix("Event today at ") == true)
        #expect(byTitle["Termin b"] == "Event tomorrow, all day")
    }

    @Test func existingCallers_withoutTheParameter_planAsBefore() {
        let item = event("d", start: at(20, 10))
        let base = rules()
        let without = notificationPlanResult(tasks: [], deadlineEvents: [item], rules: base, now: now, calendar: calendar)
        let with = notificationPlanResult(tasks: [], deadlineEvents: [item], eventReminders: [], rules: base, now: now, calendar: calendar)
        #expect(without == with)
        #expect(without.notifications.count == 1)
    }

    // MARK: Events Tagwerk cannot change follow the default list for calendar events

    private func lockedEvent(_ id: String, start: Date, allDay: Bool = false, invitation: Bool = false) -> CalendarEvent {
        var locked = event(id, start: start, allDay: allDay)
        locked.isEditable = invitation
        locked.isInvitation = invitation
        return locked
    }

    private func eventDefaults(timed: [ReminderOffset], allDay: [ReminderOffset] = []) -> ReminderDefaults {
        var defaults = ReminderDefaults()
        defaults.set(timed, for: .event, isAllDay: false)
        defaults.set(allDay, for: .event, isAllDay: true)
        return defaults
    }

    @Test func readOnlyEvent_withoutOwnList_followsTheDefault() {
        let item = lockedEvent("e1", start: at(20, 10))
        let plan = result(events: [item], rules: rules(defaults: eventDefaults(timed: [.before(amount: 1, unit: .hours)]))).notifications
        #expect(plan.count == 1)
        #expect(plan.first?.fireDate == at(20, 9))
        #expect(plan.first?.id == PlannedNotification.identifier(forEvent: "e1", index: 0))
    }

    @Test func invitation_withoutOwnList_followsTheDefault() {
        let item = lockedEvent("e1", start: at(20, 10), invitation: true)
        let plan = result(events: [item], rules: rules(defaults: eventDefaults(timed: [.before(amount: 15, unit: .minutes)]))).notifications
        #expect(plan.map(\.fireDate) == [at(20, 9, 45)])
    }

    @Test func readOnlyEvent_allDay_followsTheAllDayDefault() {
        let item = lockedEvent("e1", start: at(20, 0), allDay: true)
        let plan = result(events: [item], rules: rules(defaults: eventDefaults(timed: [.before(amount: 1, unit: .hours)],
                                                                               allDay: [.at(daysBefore: 1, hour: 18, minute: 0)]))).notifications
        #expect(plan.map(\.fireDate) == [at(19, 18)])
    }

    @Test func readOnlyEvent_ownListWins_andEmptyMeansNone() {
        let defaults = eventDefaults(timed: [.before(amount: 1, unit: .hours)])
        let own = result(events: [lockedEvent("e1", start: at(20, 10))],
                         rules: rules(overrides: list("e1", [.before(amount: 1, unit: .days)]), defaults: defaults)).notifications
        #expect(own.map(\.fireDate) == [at(19, 10)])
        let none = result(events: [lockedEvent("e1", start: at(20, 10))],
                          rules: rules(overrides: list("e1", []), defaults: defaults)).notifications
        #expect(none.isEmpty)
    }

    @Test func readOnlyEvent_withDefaultNone_plansNothing() {
        #expect(result(events: [lockedEvent("e1", start: at(20, 10))], rules: rules(defaults: eventDefaults(timed: []))).notifications.isEmpty)
    }

    @Test func readOnlyEvent_thatIsADeadline_keepsOnlyItsDeadlineReminders() {
        let item = lockedEvent("d1", start: at(20, 10))
        var defaults = eventDefaults(timed: [.before(amount: 1, unit: .hours)])
        defaults.set([.before(amount: 2, unit: .hours)], for: .deadline, isAllDay: false)
        let plan = result(deadlines: [item], events: [item], rules: rules(defaults: defaults)).notifications
        // One request per identifier: the event is planned once, as a deadline, and the default for calendar events stays out.
        #expect(plan.count == 1)
        #expect(plan.first?.fireDate == at(20, 8))
        #expect(plan.first?.body.hasPrefix("Deadline") == true)
    }
}
