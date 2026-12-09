import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The reminder bell of calendar events and time blocks as the planning model derives it (plan KE, strand D). All data is invented.
@MainActor
struct EventReminderMarkModelTests {
    let container: ModelContainer
    let settings: AppSettings
    let calendarStore = FakeCalendarStore()
    let overrides: ReminderOverrideStore
    let taskList: TaskListModel
    let blocks: BlockPlanner
    let planStore: PlanStore
    let calendar = testCalendar()
    let oneHour: ReminderOffset = .before(amount: 1, unit: .hours)
    let oneDay: ReminderOffset = .before(amount: 1, unit: .days)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        settings.planCalendarID = "plan"
        settings.deadlineCalendarNotifications = true
        overrides = ReminderOverrideStore(context: container.mainContext)
        taskList = TaskListModel(providers: [FakeTaskProvider(source: .local, tasks: [makeTask("Fahrrad", source: .local)])],
                                 now: testNow, calendar: calendar)
        planStore = PlanStore(context: container.mainContext)
        blocks = BlockPlanner(store: calendarStore, planStore: planStore, links: EventLinkStore(context: container.mainContext),
                              settings: settings, calendar: calendar)
    }

    private func model(withClosure: Bool = true) async -> PlanningModel {
        await taskList.reload()
        let model = PlanningModel(taskList: taskList, calendarStore: calendarStore, reminderStore: FakeAccessStore(),
                                  planStore: planStore, efforts: RecurringEffortStore(context: container.mainContext),
                                  blocks: blocks, settings: settings, marks: EventMarkStore(context: container.mainContext),
                                  now: testNow, calendar: calendar)
        if withClosure { model.eventReminderOverrides = { [overrides] in overrides.overrides() } }
        await model.reload()
        return model
    }

    private func at(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    private func event(id: String = "einzel", calendarID: String = "abo", day: Int = 20, alarms: [ReminderOffset] = [],
                       editable: Bool = true, recurring: Bool = false) -> CalendarEvent {
        let start = at(day, 10)
        var event = CalendarEvent(id: id, externalID: nil, calendarID: calendarID, title: "Vorlesung", start: start,
                                  end: start.addingTimeInterval(3600), isAllDay: false, url: nil, isBusy: true, version: "1")
        event.isEditable = editable
        event.isRecurring = recurring
        event.alarms = alarms
        return event
    }

    private func occurrence(day: Int) -> CalendarEvent { event(id: "serie|\(Int(at(day, 10).timeIntervalSince1970))", day: day, recurring: true) }

    private func setList(_ list: [ReminderOffset], for event: CalendarEvent, reach: EventNotificationModel.Reach = .onlyThis) throws {
        let notifications = EventNotificationModel(event: event, overrides: overrides, calendar: calendar)
        notifications.list.setList(list)
        try notifications.save(reach: reach)
    }

    // MARK: Events

    @Test func mark_ofALinkedEventThatIsNoBlock_followsTheEventRule() async {
        let model = await model()
        let linked = event(calendarID: "cal", alarms: [oneHour])
        let task = TaskID(source: .local, rawValue: "Fahrrad")
        #expect(model.reminderMark(for: linked, taskID: task) == .reminders(count: 1))
        // The default for time blocks never applies to an event that is no block: no crossed bell without alarms.
        settings.reminderDefaults.set([oneHour], for: .timeBlock, isAllDay: false)
        #expect(model.reminderMark(for: event(calendarID: "cal"), taskID: task) == nil)
    }

    @Test func mark_readOnlyEvent_withANotificationList_isABell() async throws {
        let readOnly = event(editable: false)
        try setList([oneHour, oneDay], for: readOnly)
        let model = await model()
        #expect(model.reminderMark(for: readOnly, taskID: nil) == .reminders(count: 2))
    }

    @Test func mark_seriesList_appliesToALaterOccurrence() async throws {
        let first = occurrence(day: 20)
        try setList([oneHour], for: first, reach: .allFollowing)
        let model = await model()
        #expect(model.reminderMark(for: occurrence(day: 27), taskID: nil) == .reminders(count: 1))
        #expect(model.reminderMark(for: occurrence(day: 13), taskID: nil) == nil)
    }

    @Test func mark_occurrenceList_appliesOnlyToThatOccurrence() async throws {
        let first = occurrence(day: 20)
        try setList([oneHour], for: first, reach: .onlyThis)
        let model = await model()
        #expect(model.reminderMark(for: first, taskID: nil) == .reminders(count: 1))
        #expect(model.reminderMark(for: occurrence(day: 27), taskID: nil) == nil)
    }

    @Test func mark_emptyNotificationList_isNoMark() async throws {
        let single = event()
        try overrides.save(ReminderOverride(itemKey: ReminderOverride.key(eventSeries: seriesIdentifier(of: single.id)),
                                            scope: .occurrence(single.id), storage: .tagwerk, offsets: []))
        let model = await model()
        #expect(model.reminderMark(for: single, taskID: nil) == nil)
    }

    @Test func mark_deadlineEvent_ignoresItsRestingEventList() async throws {
        let deadline = event(calendarID: "pruefungen")
        try setList([oneHour], for: deadline)
        settings.deadlineCalendarIDs = ["pruefungen"]
        let model = await model()
        #expect(model.reminderMark(for: deadline, taskID: nil) == nil)
    }

    @Test func mark_deadlineEvent_withACalendarAlarm_isABell() async throws {
        let deadline = event(calendarID: "pruefungen", alarms: [oneDay])
        try setList([oneHour], for: deadline)
        settings.deadlineCalendarIDs = ["pruefungen"]
        let model = await model()
        // Only the calendar alert counts: the list rests while the event is a deadline.
        #expect(model.reminderMark(for: deadline, taskID: nil) == .reminders(count: 1))
    }

    @Test func mark_markedEvent_whileDeadlineNotificationsAreOff_countsItsEventList() async throws {
        let stored = event(calendarID: "cal")
        calendarStore.storedEvents = [stored]
        try setList([oneHour], for: stored)
        let model = await model()
        await model.markDeadline(stored, series: false)
        #expect(model.reminderMark(for: stored, taskID: nil) == nil)   // marked, notifications on: the list rests
        settings.deadlineCalendarNotifications = false
        #expect(model.reminderMark(for: stored, taskID: nil) == .reminders(count: 1))
    }

    @Test func mark_afterTheListWasRemoved_isGone() async throws {
        let single = event()
        try setList([oneHour], for: single)
        let model = await model()
        #expect(model.reminderMark(for: single, taskID: nil) == .reminders(count: 1))
        try overrides.remove(itemKey: ReminderOverride.key(eventSeries: seriesIdentifier(of: single.id)), scope: .occurrence(single.id))
        model.refreshEventReminderLists()
        #expect(model.reminderMark(for: single, taskID: nil) == nil)
    }

    @Test func mark_withoutTheClosure_usesOnlyTheCalendarAlarms() async throws {
        let single = event(alarms: [oneHour])
        try setList([oneDay], for: single)
        let model = await model(withClosure: false)
        #expect(model.reminderMark(for: single, taskID: nil) == .reminders(count: 1))
    }

    // MARK: Bell on events without reminders (read-only calendars, the default list)

    @Test func mark_readOnlyEvent_calendarAlarmsAreNoReminderOfTheUser() async {
        // The alarms of a read-only calendar are the server's; the sheet lists none, so the grid draws no bell.
        let model = await model()
        #expect(model.reminderMark(for: event(alarms: [oneHour], editable: false), taskID: nil) == nil)
    }

    @Test func mark_invitation_calendarAlarmsAreNoReminderOfTheUser() async {
        var invitation = event(alarms: [oneHour])
        invitation.isInvitation = true
        let model = await model()
        #expect(model.reminderMark(for: invitation, taskID: nil) == nil)
    }

    @Test func mark_readOnlyEvent_followsTheDefaultListForCalendarEvents() async {
        settings.reminderDefaults.set([oneHour, oneDay], for: .event, isAllDay: false)
        let model = await model()
        #expect(model.reminderMark(for: event(alarms: [oneDay], editable: false), taskID: nil) == .reminders(count: 2))
    }

    @Test func mark_changeableEvent_doesNotCountTheDefaultList() async {
        // The default is applied to the alarms of the event; an event without alarms has no reminder, whatever the setting says.
        settings.reminderDefaults.set([oneHour], for: .event, isAllDay: false)
        let model = await model()
        #expect(model.reminderMark(for: event(), taskID: nil) == nil)
        #expect(model.reminderMark(for: event(alarms: [oneDay]), taskID: nil) == .reminders(count: 1))
    }

    @Test func mark_readOnlyEvent_withTheDefaultNone_hasNoBell() async {
        settings.reminderDefaults.set([], for: .event, isAllDay: false)
        let model = await model()
        #expect(model.reminderMark(for: event(editable: false), taskID: nil) == nil)
    }

    @Test func mark_readOnlyEvent_ownEmptyList_winsOverTheDefault() async throws {
        let readOnly = event(editable: false)
        settings.reminderDefaults.set([oneHour], for: .event, isAllDay: false)
        try overrides.save(ReminderOverride(itemKey: ReminderOverride.key(eventSeries: seriesIdentifier(of: readOnly.id)),
                                            scope: .occurrence(readOnly.id), storage: .tagwerk, offsets: []))
        let model = await model()
        #expect(model.reminderMark(for: readOnly, taskID: nil) == nil)
    }

    @Test func mark_readOnlyEvent_listOfAnotherEvent_doesNotApplyButTheDefaultDoes() async throws {
        let readOnly = event(editable: false)
        let other = event(id: "anderer", editable: false)
        try setList([oneDay, oneHour], for: other)
        settings.reminderDefaults.set([oneHour], for: .event, isAllDay: false)
        let model = await model()
        #expect(model.reminderMark(for: other, taskID: nil) == .reminders(count: 2))
        #expect(model.reminderMark(for: readOnly, taskID: nil) == .reminders(count: 1))
    }

    @Test func mark_readOnlyDeadlineEvent_ignoresTheDefaultList() async {
        // A deadline plans its own reminders; the default for calendar events must not draw a second bell.
        settings.reminderDefaults.set([oneHour], for: .event, isAllDay: false)
        settings.deadlineCalendarIDs = ["pruefungen"]
        let model = await model()
        #expect(model.reminderMark(for: event(calendarID: "pruefungen", editable: false), taskID: nil) == nil)
    }

    @Test func mark_readOnlySeries_followsTheDefaultOnEveryOccurrence() async {
        settings.reminderDefaults.set([oneHour], for: .event, isAllDay: false)
        let model = await model()
        for day in [13, 20, 27] {
            var entry = occurrence(day: day)
            entry.isEditable = false
            #expect(model.reminderMark(for: entry, taskID: nil) == .reminders(count: 1), "occurrence on the \(day)th")
        }
    }

    @Test func mark_readOnlySeries_listFromADayOn_replacesTheDefaultFromThatDay() async throws {
        var first = occurrence(day: 20)
        first.isEditable = false
        try overrides.save(ReminderOverride(itemKey: ReminderOverride.key(eventSeries: seriesIdentifier(of: first.id)),
                                            scope: .seriesFrom(PlanDay(date: first.start, calendar: calendar)), storage: .tagwerk,
                                            offsets: []))
        settings.reminderDefaults.set([oneHour], for: .event, isAllDay: false)
        let model = await model()
        var earlier = occurrence(day: 13)
        earlier.isEditable = false
        var later = occurrence(day: 27)
        later.isEditable = false
        #expect(model.reminderMark(for: earlier, taskID: nil) == .reminders(count: 1))
        #expect(model.reminderMark(for: first, taskID: nil) == nil)
        #expect(model.reminderMark(for: later, taskID: nil) == nil)
    }

    @Test func mark_readOnlyAllDayEvent_followsTheAllDayList() async {
        let start = calendar.startOfDay(for: at(20, 0))
        var holiday = CalendarEvent(id: "feiertag", externalID: nil, calendarID: "abo", title: "Feiertag", start: start,
                                    end: start.addingTimeInterval(86_400), isAllDay: true, url: nil, isBusy: false, version: "1")
        holiday.isEditable = false
        settings.reminderDefaults.set([oneHour], for: .event, isAllDay: false)
        let model = await model()
        // Only a list for timed events is set: an all-day event has none.
        #expect(model.reminderMark(for: holiday, taskID: nil) == nil)
        settings.reminderDefaults.set([.at(daysBefore: 1, hour: 18, minute: 0)], for: .event, isAllDay: true)
        #expect(model.reminderMark(for: holiday, taskID: nil) == .reminders(count: 1))
    }

    // MARK: Time blocks

    private func block(alarms: [ReminderOffset]? = nil) async throws -> (PlanningModel, CalendarEvent, TaskID) {
        let model = await model()
        let task = try #require(taskList.items.first)
        let created = try blocks.createBlock(for: task, start: at(20, 10), minutes: 60, alarms: alarms)
        await model.reload()
        return (model, created, task.id)
    }

    @Test func mark_ofATimeBlock_followsTheBlockRule() async throws {
        let (model, created, task) = try await block(alarms: [])
        #expect(model.reminderMark(for: created, taskID: task) == nil)
        var withAlarm = created
        withAlarm.alarms = [oneHour]
        #expect(model.reminderMark(for: withAlarm, taskID: task) == .reminders(count: 1))
    }

    @Test func mark_changesWhenTheTimeBlockDefaultChanges() async throws {
        let (model, created, task) = try await block(alarms: [])
        #expect(model.reminderMark(for: created, taskID: task) == nil)
        settings.reminderDefaults.set([oneHour], for: .timeBlock, isAllDay: false)
        #expect(model.reminderMark(for: created, taskID: task) == EventReminderMark.none)
        var withDefault = created
        withDefault.alarms = [oneHour]
        #expect(model.reminderMark(for: withDefault, taskID: task) == nil)
    }

    // MARK: One rule with the notification plan

    /// The bell and the notification plan resolve the list of an event separately (the bell without a store). They must not drift.
    @Test func mark_agreesWithTheNotificationPlan() async throws {
        let plain = event(id: "plain", day: 20)
        let listed = event(id: "listed", day: 21)
        let listedReadOnly = event(id: "ro", day: 22, editable: false)
        let deadline = event(id: "deadline", calendarID: "pruefungen", day: 23)
        let emptyList = event(id: "empty", day: 24)
        let alarmOnly = event(id: "alarm", day: 25, alarms: [oneDay])
        let events = [plain, listed, listedReadOnly, deadline, emptyList, alarmOnly]
        try setList([oneHour], for: listed)
        try setList([oneHour, oneDay], for: listedReadOnly)
        try setList([oneHour], for: deadline)
        try overrides.save(ReminderOverride(itemKey: ReminderOverride.key(eventSeries: seriesIdentifier(of: emptyList.id)),
                                            scope: .occurrence(emptyList.id), storage: .tagwerk, offsets: []))
        settings.deadlineCalendarIDs = ["pruefungen"]
        let model = await model()

        for deadlineNotifications in [true, false] {
            settings.deadlineCalendarNotifications = deadlineNotifications
            let rules = NotificationRules(leadTimeMinutes: 60, includesDeadlineCalendars: deadlineNotifications, limit: 100,
                                          minimumDelay: 0, defaults: settings.reminderDefaults, overrides: overrides.overrides(),
                                          seriesKey: Dictionary(uniqueKeysWithValues: events.map { ($0.id, seriesIdentifier(of: $0.id)) }))
            let planned = notificationPlanResult(
                tasks: [], deadlineEvents: deadlineNotifications ? [deadline] : [], eventReminders: events, rules: rules,
                now: testNow(), calendar: calendar, locale: Locale(identifier: "de_DE")).notifications
            for entry in events {
                // A planned notification of the event's own list (the deadline reminders are planned under the same event ID).
                let isListPlanned = planned.contains { $0.id.hasPrefix(PlannedNotification.identifier(forEvent: entry.id, index: 0).dropLast(1)) }
                let isDeadline = deadlineNotifications && entry.id == deadline.id
                let mark = model.reminderMark(for: entry, taskID: nil)
                let hasListMark = mark != nil && entry.alarms.isEmpty
                // Without calendar alarms the bell stands exactly where the plan holds a notification of the event list.
                if entry.alarms.isEmpty && !isDeadline { #expect(hasListMark == isListPlanned, "event \(entry.id), deadline notifications \(deadlineNotifications)") }
                // A deadline event is planned by the deadline rules and carries no bell for them.
                if isDeadline { #expect(mark == nil, "deadline event \(entry.id)") }
                if !entry.alarms.isEmpty { #expect(mark == .reminders(count: entry.alarms.count)) }
            }
        }
    }
}
