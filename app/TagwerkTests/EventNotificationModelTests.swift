import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The Tagwerk notifications of an ordinary calendar event, series included (plan KE4b). All data is invented.
@MainActor
struct EventNotificationModelTests {
    let container: ModelContainer
    let overrides: ReminderOverrideStore
    let calendar = testCalendar()

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        overrides = ReminderOverrideStore(context: container.mainContext)
    }

    /// Three weekly occurrences of one series: 20th, 27th and 4 Dec.
    private func series() -> [CalendarEvent] {
        [(11, 20), (11, 27), (12, 4)].map { month, day in
            let start = calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 10))!
            var event = CalendarEvent(id: "serie|\(Int(start.timeIntervalSince1970))", externalID: nil, calendarID: "abo",
                                      title: "Vorlesung", start: start, end: start.addingTimeInterval(3600), isAllDay: false,
                                      url: nil, isBusy: true, version: "1")
            event.isRecurring = true
            event.isEditable = false
            return event
        }
    }

    private func single() -> CalendarEvent {
        let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 10))!
        return CalendarEvent(id: "einzel", externalID: nil, calendarID: "abo", title: "Feiertag", start: start,
                             end: start.addingTimeInterval(3600), isAllDay: false, url: nil, isBusy: true, version: "1")
    }

    private func model(_ event: CalendarEvent) -> EventNotificationModel {
        EventNotificationModel(event: event, overrides: overrides, calendar: calendar)
    }

    private func offsets(_ event: CalendarEvent) -> [ReminderOffset] {
        EventNotificationModel.offsets(for: event, overrides: overrides, calendar: calendar)
    }

    private let oneHour: ReminderOffset = .before(amount: 1, unit: .hours)
    private let oneDay: ReminderOffset = .before(amount: 1, unit: .days)

    private func stored(_ event: CalendarEvent) -> [ReminderOverride] {
        overrides.overrides(for: ReminderOverride.key(eventSeries: seriesIdentifier(of: event.id)))
    }

    @Test func newEvent_hasNoList() {
        let event = single()
        let reminders = model(event)
        #expect(reminders.list.offsets.isEmpty)
        #expect(!reminders.hasChanges)
        #expect(!reminders.asksReach)
        #expect(offsets(event).isEmpty)
    }

    @Test func save_singleEvent_storesAnOccurrenceList() throws {
        let event = single()
        let reminders = model(event)
        reminders.list.toggle(oneHour)
        #expect(reminders.hasChanges)
        #expect(!reminders.asksReach)
        try reminders.save(reach: .onlyThis)
        let list = try #require(stored(event).first)
        #expect(stored(event).count == 1)
        #expect(list.itemKey == "event:einzel")
        #expect(list.scope == .occurrence("einzel"))
        #expect(list.storage == .tagwerk)
        #expect(list.offsets == [oneHour])
        #expect(offsets(event) == [oneHour])
        // A reopened page shows the stored list and no change.
        #expect(model(event).list.offsets == [oneHour])
        #expect(!model(event).hasChanges)
    }

    @Test func save_series_onlyThis_and_allFollowing() throws {
        let events = series()
        let second = model(events[1])
        second.list.toggle(oneDay)
        #expect(second.asksReach)
        try second.save(reach: .onlyThis)
        #expect(offsets(events[0]).isEmpty)
        #expect(offsets(events[1]) == [oneDay])
        #expect(offsets(events[2]).isEmpty)

        // "This and all following" from the first occurrence replaces what was set for later ones.
        let first = model(events[0])
        first.list.toggle(oneHour)
        try first.save(reach: .allFollowing)
        #expect(offsets(events[0]) == [oneHour])
        #expect(offsets(events[1]) == [oneHour])
        #expect(offsets(events[2]) == [oneHour])
        let scopes = stored(events[0]).map(\.scope)
        #expect(scopes == [.seriesFrom(PlanDay(year: 2026, month: 11, day: 20))])
    }

    @Test func save_emptyList_removesTheEntry() throws {
        let event = single()
        let creating = model(event)
        creating.list.toggle(oneHour)
        try creating.save(reach: .onlyThis)
        let reminders = model(event)
        reminders.list.toggle(oneHour)
        #expect(reminders.list.offsets.isEmpty)
        try reminders.save(reach: .onlyThis)
        #expect(stored(event).isEmpty)
        #expect(offsets(event).isEmpty)
    }

    @Test func save_emptyList_whileASeriesListApplies_storesTheEmptyList() throws {
        let events = series()
        let all = model(events[0])
        all.list.toggle(oneHour)
        try all.save(reach: .allFollowing)

        let third = model(events[2])
        #expect(third.list.offsets == [oneHour])
        third.list.toggle(oneHour)
        try third.save(reach: .onlyThis)
        #expect(offsets(events[2]).isEmpty)
        // The other occurrences keep the series list.
        #expect(offsets(events[0]) == [oneHour])
        #expect(offsets(events[1]) == [oneHour])
        let own = try #require(stored(events[2]).first { $0.scope == .occurrence(events[2].id) })
        #expect(own.offsets.isEmpty)
    }

    @Test func openingAndClosing_writesNothing() throws {
        let event = single()
        let revision = overrides.revision
        let reminders = model(event)
        #expect(!reminders.hasChanges)
        try reminders.save(reach: .onlyThis)
        #expect(overrides.revision == revision)
        #expect(stored(event).isEmpty)
    }

    @Test func calendarAlarmStorage_isNotAnEventNotificationList() throws {
        let event = single()
        try overrides.save(ReminderOverride(itemKey: ReminderOverride.key(eventSeries: "einzel"), scope: .always, storage: .eventKit,
                                            offsets: [oneHour]))
        #expect(offsets(event).isEmpty)
    }

    @Test func save_thenLeavingAgainWithoutAChange_writesNothing() throws {
        let event = single()
        let reminders = model(event)
        reminders.list.toggle(oneHour)
        try reminders.save(reach: .onlyThis)
        #expect(!reminders.hasChanges)
        #expect(!reminders.asksReach)
        let revision = overrides.revision
        try reminders.save(reach: .onlyThis)
        #expect(overrides.revision == revision)
    }

    @Test func discard_restoresTheLoadedList() throws {
        let event = single()
        let reminders = model(event)
        reminders.list.toggle(oneHour)
        reminders.discard()
        #expect(reminders.list.offsets.isEmpty)
        #expect(!reminders.hasChanges)

        // After a save, discard goes back to the saved list, not to the first one.
        reminders.list.toggle(oneHour)
        try reminders.save(reach: .onlyThis)
        reminders.list.toggle(oneDay)
        reminders.discard()
        #expect(reminders.list.offsets == [oneHour])
    }

    // MARK: The default list of an event Tagwerk cannot change

    private func readOnlySingle() -> CalendarEvent {
        var event = single()
        event.isEditable = false
        return event
    }

    private func eventDefaults(_ list: [ReminderOffset]) -> ReminderDefaults {
        var defaults = ReminderDefaults()
        defaults.set(list, for: .event, isAllDay: false)
        return defaults
    }

    @Test func readOnlyEvent_startsWithTheDefaultList_andWritesNothingWhenLeftAlone() throws {
        let event = readOnlySingle()
        let reminders = EventNotificationModel(event: event, overrides: overrides, calendar: calendar, defaults: eventDefaults([oneHour]))
        #expect(reminders.list.offsets == [oneHour])
        #expect(!reminders.hasChanges)
        try reminders.save(reach: .onlyThis)
        #expect(stored(event).isEmpty)
    }

    @Test func readOnlyEvent_theSheetAndThePlanAgree() throws {
        let event = readOnlySingle()
        let defaults = eventDefaults([oneHour, oneDay])
        let reminders = EventNotificationModel(event: event, overrides: overrides, calendar: calendar, defaults: defaults)
        #expect(reminders.list.offsets == EventNotificationModel.offsets(for: event, overrides: overrides, defaults: defaults, calendar: calendar))
    }

    @Test func readOnlyEvent_aChangedList_isStoredAsItsOwn() throws {
        let event = readOnlySingle()
        let defaults = eventDefaults([oneHour])
        let reminders = EventNotificationModel(event: event, overrides: overrides, calendar: calendar, defaults: defaults)
        reminders.list.toggle(oneDay)
        try reminders.save(reach: .onlyThis)
        #expect(Set(EventNotificationModel.offsets(for: event, overrides: overrides, defaults: defaults, calendar: calendar)) == [oneHour, oneDay])
        #expect(stored(event).count == 1)
    }

    /// "None" on an event that follows a default must be remembered as an empty list: no list at all would bring the default back.
    @Test func readOnlyEvent_emptyingTheList_isStoredAsNone() throws {
        let event = readOnlySingle()
        let defaults = eventDefaults([oneHour])
        let reminders = EventNotificationModel(event: event, overrides: overrides, calendar: calendar, defaults: defaults)
        reminders.list.toggle(oneHour)
        #expect(reminders.list.offsets.isEmpty)
        try reminders.save(reach: .onlyThis)
        #expect(EventNotificationModel.offsets(for: event, overrides: overrides, defaults: defaults, calendar: calendar).isEmpty)
        #expect(stored(event).first?.offsets == [])
        // Reading the event again shows the empty list, not the default.
        let again = EventNotificationModel(event: event, overrides: overrides, calendar: calendar, defaults: defaults)
        #expect(again.list.offsets.isEmpty)
    }

    @Test func changeableEvent_hasNoDefaultList() {
        let reminders = EventNotificationModel(event: single(), overrides: overrides, calendar: calendar, defaults: eventDefaults([oneHour]))
        #expect(reminders.list.offsets.isEmpty)
    }

    @Test func readOnlySeries_emptyingTheListForAllFollowing_isStoredFromThatDay() throws {
        let occurrences = series()
        let defaults = eventDefaults([oneHour])
        let second = EventNotificationModel(event: occurrences[1], overrides: overrides, calendar: calendar, defaults: defaults)
        second.list.toggle(oneHour)
        try second.save(reach: .allFollowing)
        #expect(EventNotificationModel.offsets(for: occurrences[0], overrides: overrides, defaults: defaults, calendar: calendar) == [oneHour])
        #expect(EventNotificationModel.offsets(for: occurrences[1], overrides: overrides, defaults: defaults, calendar: calendar).isEmpty)
        #expect(EventNotificationModel.offsets(for: occurrences[2], overrides: overrides, defaults: defaults, calendar: calendar).isEmpty)
    }
}
