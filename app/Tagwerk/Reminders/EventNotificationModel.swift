import Foundation
import Observation
import RemindersKit
import TagwerkCore

/// The Tagwerk notifications of an ordinary calendar event (plan KE4b), stored as an override in the key space "event:". An event
/// Tagwerk cannot change (read-only calendar, invitation) follows the default list for calendar events until the user sets a list
/// of its own; every other event has no default behind its notifications. A repeating event asks whether the list is for this
/// occurrence only or for it and all following ones. The alarms of the calendar event are not part of this model.
@MainActor
@Observable
final class EventNotificationModel {
    enum Reach: Equatable { case onlyThis, allFollowing }

    let list: ReminderListModel
    @ObservationIgnored private let event: CalendarEvent
    @ObservationIgnored private let overrides: ReminderOverrideStore
    @ObservationIgnored private let calendar: Calendar
    /// The defaults of the settings; only the list for calendar events plays a role, and only for an event Tagwerk cannot change.
    @ObservationIgnored private let defaults: ReminderDefaults
    /// What the list held when it was loaded or last saved.
    @ObservationIgnored private var initial: ReminderListResult

    init(event: CalendarEvent, overrides: ReminderOverrideStore, calendar: Calendar, defaults: ReminderDefaults = ReminderDefaults()) {
        self.event = event
        self.overrides = overrides
        self.calendar = calendar
        self.defaults = defaults
        list = ReminderListModel(list: Self.offsets(for: event, overrides: overrides, defaults: defaults, calendar: calendar),
                                 isAllDay: event.isAllDay)
        initial = list.result
    }

    var hasChanges: Bool { list.result != initial }

    /// Puts the list back to what was loaded or last saved.
    func discard() {
        if case .custom(let offsets) = initial { list.setList(offsets) }
    }

    /// Saving asks "Nur dieser Termin" / "Dieser und alle folgenden" for a repeating event.
    var asksReach: Bool { event.isRecurring && hasChanges }

    /// The list the notification plan uses for `event`: its own list, else the default of an event Tagwerk cannot change.
    static func offsets(for event: CalendarEvent, overrides: ReminderOverrideStore, defaults: ReminderDefaults = ReminderDefaults(),
                        calendar: Calendar) -> [ReminderOffset] {
        offsets(for: event, lists: overrides.overrides(), defaults: defaults, calendar: calendar)
    }

    /// The same resolution on lists that were read before, without any store access: the reminder mark of an entry draws from it.
    static func offsets(for event: CalendarEvent, lists: [String: [ReminderOverride]], defaults: ReminderDefaults = ReminderDefaults(),
                        calendar: Calendar) -> [ReminderOffset] {
        EventReminderPolicy.notificationOffsets(for: event, seriesKey: seriesIdentifier(of: event.id), lists: lists, defaults: defaults,
                                                calendar: calendar)
    }

    private static func resolve(_ event: CalendarEvent, overrides: [String: [ReminderOverride]], defaults: ReminderDefaults,
                                calendar: Calendar) -> ResolvedReminders {
        ReminderOverrideResolution.resolve(itemKey: itemKey(for: event), occurrenceID: event.id,
                                           day: PlanDay(date: event.start, calendar: calendar), isAllDay: event.isAllDay,
                                           overrides: overrides, defaults: EventReminderPolicy.defaultNotifications(for: event, defaults: defaults))
    }

    private static func itemKey(for event: CalendarEvent) -> String {
        ReminderOverride.key(eventSeries: seriesIdentifier(of: event.id))
    }

    /// Writes the list and takes it as the new starting point, so leaving the page again without a change writes nothing. An event
    /// that does not repeat gets a list for its own occurrence ID: calendars can share an identifier, and the series part of the key
    /// would then reach several events. Opening the page without a change writes nothing.
    func save(reach: Reach) throws {
        guard hasChanges else { return }
        try write(reach: reach)
        initial = list.result
    }

    private func write(reach: Reach) throws {
        let key = Self.itemKey(for: event)
        let day = PlanDay(date: event.start, calendar: calendar)
        let scope: ReminderOverride.Scope = !event.isRecurring || reach == .onlyThis ? .occurrence(event.id) : .seriesFrom(day)
        let following = event.isRecurring && reach == .allFollowing
        switch list.result {
        case .custom(let offsets) where !offsets.isEmpty:
            if following { try removeLaterLists(of: key, from: day) }
            try overrides.save(ReminderOverride(itemKey: key, scope: scope, storage: .tagwerk, offsets: offsets))
        case .custom, .useDefault:
            try overrides.remove(itemKey: key, scope: scope)
            if following { try removeLaterLists(of: key, from: day) }
            // A broader list (a series list from an earlier day) or the default of an event Tagwerk cannot change would still apply:
            // the empty list is written down explicitly.
            let remaining = Self.resolve(event, overrides: overrides.overrides(), defaults: defaults, calendar: calendar)
            if !remaining.offsets.isEmpty {
                try overrides.save(ReminderOverride(itemKey: key, scope: scope, storage: .tagwerk, offsets: []))
            }
        }
    }

    /// "This and all following" replaces what was set for later occurrences before.
    private func removeLaterLists(of key: String, from day: PlanDay) throws {
        for existing in overrides.overrides(for: key) {
            switch existing.scope {
            case .seriesFrom(let start) where start > day:
                try overrides.remove(itemKey: key, scope: existing.scope)
            case .occurrence(let id):
                if let date = CalendarBlockRules.parseOccurrenceID(id).1, date > event.start {
                    try overrides.remove(itemKey: key, scope: existing.scope)
                }
            default:
                break
            }
        }
    }
}
