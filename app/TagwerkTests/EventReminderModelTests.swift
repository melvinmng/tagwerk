import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The edit state of the calendar alarms of one event or time block (plan KE1b). All data is invented.
@MainActor
struct EventReminderModelTests {
    private let calendar = testCalendar()
    /// The container must outlive the store: a context without its container crashes the test host.
    private let container: ModelContainer
    private let overrides: ReminderOverrideStore

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        overrides = ReminderOverrideStore(context: container.mainContext)
    }

    private func event(id: String = "event|1", recurring: Bool = false, editable: Bool = true, invitation: Bool = false, allDay: Bool = false) -> CalendarEvent {
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 10))!
        var event = CalendarEvent(id: id, externalID: nil, calendarID: "work", title: "Sprechstunde", start: start,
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

    @Test func refreshDetectsAlarmTimeAllDayVersionAndDeadlineChanges() {
        let original = event()
        let model = EventReminderModel(event: original, alarms: [])
        #expect(!model.needsReload(from: .init(event: original, isDeadline: false)))

        var alarmEdit = original
        alarmEdit.alarms = [fifteen]
        var timeEdit = original
        timeEdit.start = original.start.addingTimeInterval(3600)
        var allDayEdit = original
        allDayEdit.isAllDay = true
        var versionEdit = original
        versionEdit.version = "2"
        for edited in [alarmEdit, timeEdit, allDayEdit, versionEdit] {
            #expect(model.needsReload(from: .init(event: edited, isDeadline: false)))
        }
        #expect(model.needsReload(from: .init(event: original, isDeadline: true)))
    }

    @Test func cleanRefreshUsesSavedAlarmsForTheSummaryAndPage() async throws {
        let original = event()
        let model = EventReminderModel(event: original, alarms: [])
        var edited = original
        edited.start = original.start.addingTimeInterval(3600)
        edited.alarms = [fifteen]

        let source = EventReminderModel.Source(event: edited, isDeadline: false)
        #expect(model.needsReload(from: source))
        let refreshed = EventReminderModel(event: source.event, alarms: edited.alarms)
        #expect(!refreshed.needsReload(from: source))
        #expect(refreshed.event.start == edited.start)
        #expect(refreshed.calendarAlarms.offsets == [fifteen])
        #expect(refreshed.rowSummary(calendar: calendar, locale: Locale(identifier: "de")) == "15 Minuten vorher")
        #expect(refreshed.rowSummary(calendar: calendar, locale: Locale(identifier: "en")) == "15 minutes before")

        let writes = Writes()
        try await refreshed.commit(span: .thisEvent, write: writes.write)
        #expect(writes.calls.isEmpty)
    }

    @Test func refreshWaitsForUnsavedAlarmAndNotificationEdits() {
        let original = event()
        let model = makeModel(original, overrides: overrides)
        var edited = original
        edited.version = "2"
        let source = EventReminderModel.Source(event: edited, isDeadline: false)

        model.calendarAlarms.toggle(fifteen)
        #expect(!model.needsReload(from: source))
        #expect(model.calendarAlarms.offsets == [fifteen])
        model.discard()
        #expect(model.needsReload(from: source))

        model.notifications?.list.toggle(hour)
        #expect(!model.needsReload(from: source))
        #expect(model.notifications?.list.offsets == [hour])
        model.discard()
        #expect(model.needsReload(from: source))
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

    // MARK: Read-only events and invitations (KE4b)

    private func notificationModel(for event: CalendarEvent, overrides: ReminderOverrideStore) -> EventNotificationModel {
        EventNotificationModel(event: event, overrides: overrides, calendar: calendar)
    }


    private func makeModel(_ event: CalendarEvent, alarms: [ReminderOffset] = [], overrides: ReminderOverrideStore) -> EventReminderModel {
        EventReminderModel(event: event, alarms: alarms, notifications: notificationModel(for: event, overrides: overrides))
    }

    private func storedLists(of event: CalendarEvent, in overrides: ReminderOverrideStore) -> [ReminderOverride] {
        overrides.overrides(for: ReminderOverride.key(eventSeries: seriesIdentifier(of: event.id)))
    }

    @Test func readOnlyEvent_rowSummary_usesTheNotificationList() throws {
        let readOnly = event(editable: false)
        let locale = Locale(identifier: "de")
        let model = makeModel(readOnly, alarms: [fifteen], overrides: overrides)
        // The alarms of the calendar are shown read-only below; the row speaks for what Tagwerk itself will send.
        #expect(model.rowSummary(calendar: calendar, locale: locale) == "Keine")
        model.notifications?.list.toggle(hour)
        #expect(model.rowSummary(calendar: calendar, locale: locale) == "1 Stunde vorher")
        model.notifications?.list.toggle(fifteen)
        #expect(model.rowSummary(calendar: calendar, locale: locale) == "1 Stunde vorher + 1 weitere")
    }

    @Test func invitation_rowSummary_usesTheNotificationList() throws {
        let invitation = event(invitation: true)
        let model = makeModel(invitation, overrides: overrides)
        model.notifications?.list.toggle(hour)
        #expect(model.rowSummary(calendar: calendar, locale: Locale(identifier: "de")) == "1 Stunde vorher")
    }

    @Test func writableEventWithANotificationList_showsBothSections() throws {
        let writable = event()
        // Without a list of its own a writable event keeps the page as it was: calendar alarms only.
        #expect(!makeModel(writable, overrides: overrides).showsNotifications)
        let creating = notificationModel(for: writable, overrides: overrides)
        creating.list.toggle(hour)
        try creating.save(reach: .onlyThis)

        let reopened = makeModel(writable, alarms: [fifteen], overrides: overrides)
        #expect(reopened.showsNotifications)
        #expect(reopened.canEditCalendarAlarms)
        // The row names both: the alarm of the calendar and the notification of Tagwerk.
        #expect(reopened.rowSummary(calendar: calendar, locale: Locale(identifier: "de")) == "1 Stunde vorher + 1 weitere")

        // Taking the last tick away on the page does not remove the section while the page is open.
        reopened.notifications?.list.toggle(hour)
        #expect(reopened.showsNotifications)
    }

    @Test func readOnlyEventAndInvitation_alwaysShowTheNotificationSection() throws {
        #expect(makeModel(event(editable: false), overrides: overrides).showsNotifications)
        #expect(makeModel(event(invitation: true), overrides: overrides).showsNotifications)
    }

    @Test func calendarAlarmsReadOnlyReason_namesTheCause() throws {
        #expect(makeModel(event(editable: false), overrides: overrides).calendarAlarmsReadOnlyReason == "Dieser Kalender ist schreibgeschützt.")
        #expect(makeModel(event(invitation: true), overrides: overrides).calendarAlarmsReadOnlyReason == "Einladungen lassen sich hier nicht ändern.")
        #expect(makeModel(event(), overrides: overrides).calendarAlarmsReadOnlyReason == nil)
    }

    @Test func readOnlyEvent_commit_storesTheNotificationListAndWritesNoAlarms() async throws {
        let readOnly = event(editable: false)
        let model = makeModel(readOnly, alarms: [fifteen], overrides: overrides)
        #expect(!model.hasChanges)
        model.notifications?.list.toggle(hour)
        #expect(model.hasChanges)
        let writes = Writes()
        try await model.commit(span: .thisEvent, write: writes.write)
        #expect(writes.calls.isEmpty)
        let list = try #require(storedLists(of: readOnly, in: overrides).first)
        #expect(list.storage == .tagwerk)
        #expect(list.offsets == [hour])
        #expect(!model.hasChanges)
    }

    @Test func commit_leavingAgainWithoutAChange_writesNothing() async throws {
        let readOnly = event(recurring: true, editable: false)
        let model = makeModel(readOnly, overrides: overrides)
        model.notifications?.list.toggle(hour)
        try await model.commit(span: .thisEvent, write: Writes().write)
        let revision = overrides.revision
        #expect(!model.hasChanges)
        #expect(!model.asksReach, "A second visit without a tap must not ask for the reach again")
        try await model.commit(span: .thisEvent, write: Writes().write)
        #expect(overrides.revision == revision)
    }

    @Test func readOnlyRepeatingEvent_asksReach_andMapsTheSpanToTheNotificationReach() async throws {
        let readOnly = event(recurring: true, editable: false)
        let model = makeModel(readOnly, overrides: overrides)
        #expect(!model.asksReach)
        model.notifications?.list.toggle(hour)
        #expect(model.asksReach)
        try await model.commit(span: .futureEvents, write: Writes().write)
        let list = try #require(storedLists(of: readOnly, in: overrides).first)
        #expect(list.scope == .seriesFrom(PlanDay(date: readOnly.start, calendar: calendar)))

        let other = event(id: "other|1", recurring: true, editable: false)
        let onlyThis = makeModel(other, overrides: overrides)
        onlyThis.notifications?.list.toggle(hour)
        try await onlyThis.commit(span: .thisEvent, write: Writes().write)
        #expect(try #require(storedLists(of: other, in: overrides).first).scope == .occurrence(other.id))
    }

    @Test func writableEvent_commit_writesTheAlarmsAndTheNotificationList() async throws {
        let writable = event()
        let creating = notificationModel(for: writable, overrides: overrides)
        creating.list.toggle(hour)
        try creating.save(reach: .onlyThis)

        let model = makeModel(writable, overrides: overrides)
        model.calendarAlarms.toggle(fifteen)
        model.notifications?.list.toggle(hour)
        #expect(model.notificationsChanged)
        let writes = Writes()
        try await model.commit(span: .thisEvent, write: writes.write)
        #expect(writes.calls.map(\.alarms) == [[fifteen]])
        #expect(storedLists(of: writable, in: overrides).isEmpty, "An emptied list is removed")
        #expect(!model.hasChanges)
    }

    @Test func alarmFailure_keepsTheNotificationChangeForARetry() async throws {
        let writable = event()
        let model = makeModel(writable, overrides: overrides)
        model.calendarAlarms.toggle(fifteen)
        model.notifications?.list.toggle(hour)
        let writes = Writes()
        writes.failures = 1
        await #expect(throws: TestFailure.self) { try await model.commit(span: .thisEvent, write: writes.write) }
        #expect(storedLists(of: writable, in: overrides).isEmpty, "The calendar refused: Tagwerk stores nothing yet")
        #expect(model.hasChanges)
        try await model.commit(span: .thisEvent, write: writes.write)
        #expect(storedLists(of: writable, in: overrides).first?.offsets == [hour])
        #expect(writes.calls.count == 1)
    }

    @Test func discard_alsoRestoresTheNotificationList() throws {
        let model = makeModel(event(editable: false), overrides: overrides)
        model.notifications?.list.toggle(hour)
        model.discard()
        #expect(model.notifications?.list.offsets.isEmpty == true)
        #expect(!model.hasChanges)
    }

    @Test func wantsNotificationPermission_onlyForANewNonEmptyList() throws {
        let model = makeModel(event(editable: false), overrides: overrides)
        #expect(!model.addsNotifications)
        model.notifications?.list.toggle(hour)
        #expect(model.addsNotifications)
        model.notifications?.list.toggle(hour)
        #expect(!model.addsNotifications)
    }

    // MARK: Deadline events (plan task A4)

    private let defaults = ReminderDefaults.legacy(leadTimeMinutes: 120)

    private func deadlineModel(_ event: CalendarEvent, alarms: [ReminderOffset] = []) -> EventReminderModel {
        EventReminderModel(event: event, alarms: alarms) { [overrides, defaults, calendar] alarms in
            DeadlineReminderModel(event: event, overrides: overrides, defaults: defaults, calendar: calendar, calendarAlarms: alarms)
        }
    }

    private func deadlineOffsets(_ event: CalendarEvent) -> [ReminderOffset] {
        DeadlineReminderModel.offsets(for: event, overrides: overrides, defaults: defaults, calendar: calendar)
    }

    @Test func deadline_rowShowsTheNotificationsOfTheDeadline() {
        let model = deadlineModel(event(), alarms: [fifteen])
        #expect(model.deadline != nil)
        #expect(!model.showsNotifications, "The notification list of an ordinary event does not belong on the page of a deadline")
        #expect(model.rowSummary(calendar: calendar, locale: Locale(identifier: "de_DE")) == "2 Stunden vorher")
        #expect(model.calendarAlarms.offsets == [fifteen])
    }

    @Test func deadline_openingAndLeaving_writesNothing() async throws {
        let model = deadlineModel(event())
        let writes = Writes()
        #expect(!model.hasChanges)
        try await model.commit(span: .thisEvent, write: writes.write)
        #expect(writes.calls.isEmpty)
        #expect(overrides.overrides().isEmpty)
    }

    @Test func deadline_commit_writesTheAlarmsAndTheListOnce_thenStartsFresh() async throws {
        let deadline = event()
        let model = deadlineModel(deadline)
        model.calendarAlarms.toggle(fifteen)
        model.deadline?.list.customize()
        model.deadline?.list.add(.before(amount: 1, unit: .weeks))
        #expect(model.hasChanges)
        #expect(model.notificationsChanged)
        let writes = Writes()
        try await model.commit(span: .thisEvent, write: writes.write)
        #expect(writes.calls.count == 1)
        #expect(writes.calls.first?.alarms == [fifteen])
        #expect(deadlineOffsets(deadline) == [.before(amount: 1, unit: .weeks), .before(amount: 2, unit: .hours)])
        #expect(!model.hasChanges, "A write is the new starting point: the sheet must not stay locked")
        #expect(model.calendarAlarms.offsets == [fifteen])
        try await model.commit(span: .thisEvent, write: writes.write)
        #expect(writes.calls.count == 1)
        #expect(model.rowSummary(calendar: calendar, locale: Locale(identifier: "de_DE")) == "1 Woche vorher + 1 weitere")
    }

    @Test func deadline_series_mapsTheSpanToTheReach() async throws {
        for (span, expected) in [(EventSpan.thisEvent, EventSpan.thisEvent), (.futureEvents, .futureEvents)] {
            let model = deadlineModel(event(id: "serie|\(span == .thisEvent ? 1 : 2)", recurring: true))
            model.calendarAlarms.toggle(fifteen)
            #expect(model.asksReach)
            let writes = Writes()
            try await model.commit(span: span, write: writes.write)
            #expect(writes.calls.first?.span == expected)
        }
    }

    @Test func deadline_failure_keepsTheChangeForARetry() async throws {
        let model = deadlineModel(event())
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

    @Test func deadline_discard_restoresBothLists() async throws {
        let deadline = event()
        let model = deadlineModel(deadline, alarms: [fifteen])
        model.calendarAlarms.toggle(hour)
        model.deadline?.list.customize()
        model.deadline?.list.add(.before(amount: 1, unit: .weeks))
        model.discard()
        #expect(model.calendarAlarms.offsets == [fifteen])
        #expect(model.deadline?.list.isUsingDefault == true)
        #expect(!model.hasChanges)
        #expect(overrides.overrides().isEmpty)
    }

    @Test func deadline_discard_afterACommit_restoresTheWrittenAlarms() async throws {
        let model = deadlineModel(event())
        model.calendarAlarms.toggle(fifteen)
        try await model.commit(span: .thisEvent, write: Writes().write)
        model.calendarAlarms.toggle(hour)
        model.discard()
        #expect(model.calendarAlarms.offsets == [fifteen])
    }

    @Test func deadline_readOnlyEvent_changesOnlyTheNotifications() async throws {
        let model = deadlineModel(event(editable: false), alarms: [fifteen])
        #expect(!model.canEditCalendarAlarms)
        model.deadline?.list.customize()
        model.deadline?.list.add(.before(amount: 1, unit: .weeks))
        let writes = Writes()
        try await model.commit(span: .thisEvent, write: writes.write)
        #expect(writes.calls.isEmpty, "The calendar of a read-only event is not written")
        #expect(!model.hasChanges)
    }

    @Test func deadline_neverAsksForNotificationPermissionAfterTheWrite() {
        let model = deadlineModel(event())
        model.deadline?.list.customize()
        model.deadline?.list.add(.before(amount: 1, unit: .weeks))
        #expect(model.notificationsChanged)
        #expect(!model.addsNotifications, "The sheet of a deadline never asked for the permission; that stays as it was")
    }
}
