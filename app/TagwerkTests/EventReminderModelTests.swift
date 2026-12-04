import Foundation
import RemindersKit
import Testing
import TagwerkCore
@testable import Tagwerk

/// The edit state of the calendar alarms of one event or time block (plan KE1b). All data is invented.
@MainActor
struct EventReminderModelTests {
    private let calendar = testCalendar()

    private func event(recurring: Bool = false, editable: Bool = true, invitation: Bool = false, allDay: Bool = false) -> CalendarEvent {
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 10))!
        var event = CalendarEvent(id: "event|1", externalID: nil, calendarID: "work", title: "Sprechstunde", start: start,
                                  end: start.addingTimeInterval(3600), isAllDay: allDay, url: nil, isBusy: true, version: "1")
        event.isRecurring = recurring
        event.isEditable = editable
        event.isInvitation = invitation
        return event
    }

    private let fifteen = ReminderOffset.before(amount: 15, unit: .minutes)
    private let hour = ReminderOffset.before(amount: 1, unit: .hours)

    /// Collects what the model hands to the writer.
    @MainActor
    private final class Writes {
        var calls: [(alarms: [ReminderOffset], span: EventSpan)] = []
        var failures = 0

        func write(_ alarms: [ReminderOffset], _ span: EventSpan) async throws {
            if failures > 0 {
                failures -= 1
                throw TestFailure.rejected
            }
            calls.append((alarms, span))
        }
    }

    private enum TestFailure: Error { case rejected }

    @Test func openingAndClosing_writesNothing() async throws {
        let model = EventReminderModel(event: event(), alarms: [fifteen])
        let writes = Writes()
        #expect(!model.hasChanges)
        try await model.commit(span: .thisEvent, write: writes.write)
        #expect(writes.calls.isEmpty)
    }

    @Test func toggle_marksAChange() {
        let model = EventReminderModel(event: event(), alarms: [])
        model.calendarAlarms.toggle(fifteen)
        #expect(model.hasChanges)
        model.calendarAlarms.toggle(fifteen)
        #expect(!model.hasChanges)
    }

    @Test func commit_writesTheListOnce_withTheSpan() async throws {
        let model = EventReminderModel(event: event(recurring: true), alarms: [fifteen])
        model.calendarAlarms.toggle(hour)
        let writes = Writes()
        try await model.commit(span: .futureEvents, write: writes.write)
        #expect(writes.calls.count == 1)
        #expect(writes.calls.first?.alarms == [hour, fifteen])
        #expect(writes.calls.first?.span == .futureEvents)
    }

    @Test func commit_twice_writesOnlyTheFirstTime() async throws {
        let model = EventReminderModel(event: event(), alarms: [])
        model.calendarAlarms.toggle(fifteen)
        let writes = Writes()
        try await model.commit(span: .thisEvent, write: writes.write)
        try await model.commit(span: .thisEvent, write: writes.write)
        #expect(writes.calls.count == 1)
        #expect(!model.hasChanges)
    }

    @Test func commit_failure_keepsTheChangeForARetry() async throws {
        let model = EventReminderModel(event: event(), alarms: [])
        model.calendarAlarms.toggle(fifteen)
        let writes = Writes()
        writes.failures = 1
        await #expect(throws: TestFailure.self) { try await model.commit(span: .thisEvent, write: writes.write) }
        #expect(model.hasChanges)
        #expect(model.calendarAlarms.offsets == [fifteen])
        try await model.commit(span: .thisEvent, write: writes.write)
        #expect(writes.calls.count == 1)
        #expect(!model.hasChanges)
    }

    @Test func discard_restoresTheLoadedList() {
        let model = EventReminderModel(event: event(), alarms: [fifteen])
        model.calendarAlarms.toggle(fifteen)
        model.calendarAlarms.toggle(hour)
        model.discard()
        #expect(model.calendarAlarms.offsets == [fifteen])
        #expect(!model.hasChanges)
    }

    @Test func discard_afterACommit_restoresTheWrittenList() async throws {
        let model = EventReminderModel(event: event(), alarms: [])
        model.calendarAlarms.toggle(fifteen)
        try await model.commit(span: .thisEvent, write: Writes().write)
        model.calendarAlarms.toggle(hour)
        model.discard()
        #expect(model.calendarAlarms.offsets == [fifteen])
    }

    @Test func asksReach_onlyForARepeatingEventWithChanges() {
        let repeating = EventReminderModel(event: event(recurring: true), alarms: [])
        #expect(!repeating.asksReach)
        repeating.calendarAlarms.toggle(fifteen)
        #expect(repeating.asksReach)

        let single = EventReminderModel(event: event(), alarms: [])
        single.calendarAlarms.toggle(fifteen)
        #expect(!single.asksReach)
    }

    @Test func readOnlyEvent_cannotEdit() {
        let model = EventReminderModel(event: event(editable: false), alarms: [fifteen])
        #expect(!model.canEditCalendarAlarms)
    }

    @Test func invitation_cannotEdit() {
        let model = EventReminderModel(event: event(invitation: true), alarms: [fifteen])
        #expect(!model.canEditCalendarAlarms)
    }

    @Test func editableEvent_canEdit() {
        #expect(EventReminderModel(event: event(), alarms: []).canEditCalendarAlarms)
    }

    @Test func readOnlyEvent_neverWritesEvenWhenTheListChanged() async throws {
        let model = EventReminderModel(event: event(editable: false), alarms: [])
        model.calendarAlarms.toggle(fifteen)
        let writes = Writes()
        #expect(!model.hasChanges)
        try await model.commit(span: .thisEvent, write: writes.write)
        #expect(writes.calls.isEmpty)
    }

    @Test func rowSummary_none_one_several() {
        let locale = Locale(identifier: "de")
        #expect(EventReminderModel(event: event(), alarms: []).rowSummary(calendar: calendar, locale: locale) == "Keine")
        #expect(EventReminderModel(event: event(), alarms: [.before(amount: 0, unit: .minutes)])
            .rowSummary(calendar: calendar, locale: locale) == "Zum Beginn")
        #expect(EventReminderModel(event: event(), alarms: [fifteen, .before(amount: 0, unit: .minutes)])
            .rowSummary(calendar: calendar, locale: locale) == "15 Minuten vorher + 1 weitere")
    }

    @Test func rowSummary_followsTheEditedList() {
        let model = EventReminderModel(event: event(), alarms: [])
        model.calendarAlarms.toggle(fifteen)
        #expect(model.rowSummary(calendar: calendar, locale: Locale(identifier: "de")) == "15 Minuten vorher")
    }
}
