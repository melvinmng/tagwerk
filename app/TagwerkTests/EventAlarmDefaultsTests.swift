import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The default alarms of calendar events (plan "default reminders for calendar events"): replaced once per event, the handled set,
/// a series, read-only calendars, restore, a changed default, "Keine" and failing writes. The calendar is an in-memory fake; all data
/// is invented and no real calendar is touched.
@MainActor
struct EventAlarmDefaultsTests {
    /// A calendar that keeps the alarms of each series as the calendar would: exactly as stored, shared by all occurrences.
    @MainActor
    final class AlarmStore: CalendarStore {
        let calendarAccessState: AccessState = .fullAccess
        struct Write: Equatable {
            var eventID: String
            var alarms: [StoredAlarm]
            var wholeSeries: Bool
        }

        var events: [CalendarEvent] = []
        /// The replaceable alarms by series identifier.
        var alarmsBySeries: [String: [StoredAlarm]] = [:]
        private(set) var writes: [Write] = []
        /// Series identifiers whose write fails; a test empties it to let the next attempt through.
        var failingSeries: Set<String> = []

        private func series(of id: String) -> String { CalendarBlockRules.parseOccurrenceID(id).0 }

        func events(in interval: DateInterval, calendarIDs: Set<String>?) -> [CalendarEvent] {
            events.filter { $0.end > interval.start && $0.start < interval.end && (calendarIDs?.contains($0.calendarID) ?? true) }
        }

        func event(id: String) -> CalendarEvent? { events.first { $0.id == id } }
        func planCalendar(id: String?) -> ListInfo? { nil }
        func createPlanCalendar(named: String) throws -> ListInfo { throw TaskWriteError.notFound }
        func writableCalendars() -> [ListInfo] { [] }
        func eventCalendars() -> [ListInfo] { [] }
        func createBlock(_ draft: BlockDraft, in calendarID: String) throws -> CalendarEvent { throw TaskWriteError.notFound }
        func createEvent(_ draft: EventDraft) throws -> CalendarEvent { throw TaskWriteError.notFound }
        func updateEvent(id: String, with draft: EventDraft, span: EventSpan, expectedVersion: String?) throws -> CalendarEvent {
            throw TaskWriteError.notFound
        }
        func deleteEvent(id: String, span: EventSpan, expectedVersion: String?) throws { throw TaskWriteError.notFound }

        func replaceableAlarms(ofEvent id: String) -> [StoredAlarm]? {
            event(id: id) == nil ? nil : alarmsBySeries[series(of: id)] ?? []
        }

        func replaceAlarms(ofEvent id: String, with alarms: [StoredAlarm], wholeSeries: Bool) throws {
            guard let current = event(id: id) else { throw TaskWriteError.notFound }
            try CalendarBlockRules.checkEditable(current)
            if failingSeries.contains(series(of: id)) { throw TaskWriteError.failed("Write refused") }
            writes.append(Write(eventID: id, alarms: alarms, wholeSeries: wholeSeries))
            alarmsBySeries[series(of: id)] = alarms
        }
    }

    final class TestClock {
        var now = testNow()
    }

    final class DefaultsBox {
        var value: ReminderDefaults?
    }

    let container: ModelContainer
    let records: CalendarAlarmRecordStore
    let store = AlarmStore()
    let clock = TestClock()
    let box = DefaultsBox()
    let calendar = testCalendar()
    let fifteen: ReminderOffset = .before(amount: 15, unit: .minutes)
    let oneDay: ReminderOffset = .before(amount: 1, unit: .days)
    let oneHour: ReminderOffset = .before(amount: 1, unit: .hours)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        records = CalendarAlarmRecordStore(context: container.mainContext)
        box.value = defaults(timed: [fifteen], allDay: [.at(daysBefore: 1, hour: 18, minute: 0)])
    }

    private func defaults(timed: [ReminderOffset], allDay: [ReminderOffset] = []) -> ReminderDefaults {
        var result = ReminderDefaults()
        result.set(timed, for: .event, isAllDay: false)
        result.set(allDay, for: .event, isAllDay: true)
        return result
    }

    private func makeApplier(batchSize: Int = 25) -> EventAlarmDefaults {
        EventAlarmDefaults(store: store, records: records, defaults: { [box] in box.value }, calendarIDs: { nil },
                           now: { [clock] in clock.now }, calendar: calendar, batchSize: batchSize, retryDelay: 900,
                           continuationDelay: .seconds(3600))
    }

    private func start(daysFromNow days: Int, hour: Int = 10) -> Date {
        let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: testNow()))!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
    }

    @discardableResult
    private func add(_ id: String, uid: String? = nil, days: Int = 3, hour: Int = 10, allDay: Bool = false, editable: Bool = true,
                     invitation: Bool = false, url: URL? = nil, calendarID: String = "work", alarms: [StoredAlarm]? = nil) -> CalendarEvent {
        let begin = allDay ? calendar.startOfDay(for: start(daysFromNow: days)) : start(daysFromNow: days, hour: hour)
        var event = CalendarEvent(id: id, externalID: uid ?? "uid-\(id)", calendarID: calendarID, title: "Termin \(id)", start: begin,
                                  end: begin.addingTimeInterval(allDay ? 86_400 : 3600), isAllDay: allDay, url: url, isBusy: true,
                                  version: "1")
        event.isEditable = editable
        event.isInvitation = invitation
        store.events.append(event)
        if let alarms { store.alarmsBySeries[id] = alarms }
        return event
    }

    @discardableResult
    private func addSeries(_ series: String, uid: String? = nil, dayOffsets: [Int], alarms: [StoredAlarm]? = nil) -> [CalendarEvent] {
        let result = dayOffsets.map { days -> CalendarEvent in
            let begin = start(daysFromNow: days)
            var event = CalendarEvent(
                id: CalendarBlockRules.occurrenceID(eventIdentifier: series, occurrence: begin, isRecurring: true),
                externalID: uid ?? "uid-\(series)", calendarID: "work", title: "Serie \(series)", start: begin,
                end: begin.addingTimeInterval(3600), isAllDay: false, url: nil, isBusy: true, version: "1")
            event.isRecurring = true
            return event
        }
        store.events.append(contentsOf: result)
        if let alarms { store.alarmsBySeries[series] = alarms }
        return result
    }

    private func alarm(_ seconds: Double) -> StoredAlarm { StoredAlarm(relativeOffset: seconds) }

    private func key(of event: CalendarEvent) -> String { EventAlarmHandling.key(for: event) }

    // MARK: Replace

    @Test func newEvent_getsExactlyTheDefaultList_andTheOriginalsAreKept() async {
        add("a", alarms: [alarm(-3600), alarm(-86_400)])
        await makeApplier().run()
        #expect(store.alarmsBySeries["a"] == [alarm(-900)])
        let record = records.record(forKey: "work|uid-a")
        #expect(record?.originalAlarms == [alarm(-3600), alarm(-86_400)])
        #expect(record?.appliedAlarms == [alarm(-900)])
        #expect(record?.state == .applied)
    }

    @Test func eventWithoutAlarms_getsTheDefaultList() async {
        add("a")
        await makeApplier().run()
        #expect(store.alarmsBySeries["a"] == [alarm(-900)])
        #expect(records.record(forKey: "work|uid-a")?.originalAlarms == [])
    }

    @Test func allDayEvent_getsTheAllDayList() async {
        add("a", allDay: true)
        await makeApplier().run()
        // The evening before at 18:00 is six hours before the start of the day.
        #expect(store.alarmsBySeries["a"] == [alarm(-6 * 3600)])
    }

    @Test func eventAlreadyAsWanted_isHandledWithoutAWrite() async {
        add("a", alarms: [alarm(-900)])
        await makeApplier().run()
        #expect(store.writes.isEmpty)
        #expect(records.record(forKey: "work|uid-a") != nil)
    }

    // MARK: The handled set

    @Test func handledEvent_isNotWrittenAgain() async {
        add("a")
        let applier = makeApplier()
        await applier.run()
        await applier.run()
        #expect(store.writes.count == 1)
    }

    /// The user deleted or changed the alarms in the calendar app: Tagwerk does not put its list back.
    @Test func alarmsChangedByTheUser_areRespected() async {
        add("a")
        let applier = makeApplier()
        await applier.run()
        store.alarmsBySeries["a"] = []
        await applier.run()
        #expect(store.alarmsBySeries["a"] == [])
        store.alarmsBySeries["a"] = [alarm(-7200)]
        await applier.run()
        #expect(store.alarmsBySeries["a"] == [alarm(-7200)])
        #expect(store.writes.count == 1)
    }

    @Test func eventsThatAppearLater_getTheDefault() async {
        add("a")
        let applier = makeApplier()
        await applier.run()
        add("b")
        await applier.run()
        #expect(store.alarmsBySeries["b"] == [alarm(-900)])
        #expect(store.writes.map(\.eventID) == ["a", "b"])
    }

    /// The identifier of an event changes after a sync; the external identifier does not, so the event stays handled.
    @Test func eventWithAChangedIdentifier_isNotHandledAgain() async {
        add("a", uid: "uid-shared")
        let applier = makeApplier()
        await applier.run()
        store.events[0].id = "a-after-sync"
        store.alarmsBySeries["a-after-sync"] = [alarm(-7200)]
        await applier.run()
        #expect(store.writes.count == 1)
        #expect(store.alarmsBySeries["a-after-sync"] == [alarm(-7200)])
    }

    /// A deleted and recreated event is a new event for the calendar and gets the default again.
    @Test func eventThatWasRecreated_isHandledAsNew() async {
        add("a", uid: "uid-old")
        let applier = makeApplier()
        await applier.run()
        store.events.removeAll()
        add("a2", uid: "uid-new")
        await applier.run()
        #expect(store.alarmsBySeries["a2"] == [alarm(-900)])
    }

    // MARK: Series

    @Test func series_isHandledOnce_forTheWholeSeries() async {
        addSeries("s1", dayOffsets: [2, 9, 16, 23], alarms: [alarm(-3600)])
        await makeApplier().run()
        #expect(store.writes.count == 1)
        #expect(store.writes.first?.wholeSeries == true)
        #expect(records.all().count == 1)
        #expect(store.alarmsBySeries["s1"] == [alarm(-900)])
    }

    @Test func series_laterOccurrences_areNotHandledAgain() async {
        addSeries("s1", dayOffsets: [2, 9])
        let applier = makeApplier()
        await applier.run()
        addSeries("s1", dayOffsets: [16])
        await applier.run()
        #expect(store.writes.count == 1)
    }

    // MARK: Who is left alone

    @Test func readOnlyEventsAndInvitations_areNotWritten() async {
        add("ro", editable: false)
        add("inv", invitation: true)
        await makeApplier().run()
        #expect(store.writes.isEmpty)
        #expect(records.all().isEmpty)
    }

    @Test func timeBlocksAndLinkedEvents_keepTheirOwnDefault() async {
        add("block", url: TaskLinkURL.make(TaskID(source: .local, rawValue: "Aufgabe")))
        await makeApplier().run()
        #expect(store.writes.isEmpty)
        #expect(records.all().isEmpty)
    }

    @Test func calendarsThatAreNotShown_areNotRead() async {
        add("a", calendarID: "hidden")
        add("b", calendarID: "shown")
        let applier = EventAlarmDefaults(store: store, records: records, defaults: { [box] in box.value }, calendarIDs: { ["shown"] },
                                         now: { [clock] in clock.now }, calendar: calendar)
        await applier.run()
        #expect(store.writes.map(\.eventID) == ["b"])
    }

    @Test func theFeatureIsOff_whileThereAreNoDefaults() async {
        box.value = nil
        add("a")
        await makeApplier().run()
        #expect(store.writes.isEmpty)
        #expect(records.all().isEmpty)
    }

    // MARK: Window

    @Test func window_startsToday_andEndsAYearAhead() async {
        add("past", days: -2)
        add("today", days: 0, hour: 18)
        add("inAYear", days: 364)
        add("tooFar", days: 400)
        await makeApplier().run()
        #expect(Set(store.writes.map(\.eventID)) == ["today", "inAYear"])
    }

    // MARK: "Keine"

    @Test func defaultNone_removesTheAlarms() async {
        box.value = defaults(timed: [])
        add("a", alarms: [alarm(-900), alarm(-3600)])
        await makeApplier().run()
        #expect(store.alarmsBySeries["a"] == [])
        #expect(records.record(forKey: "work|uid-a")?.originalAlarms.count == 2)
    }

    @Test func defaultNone_leavesAnEventWithoutAlarmsAlone_butCountsItAsHandled() async {
        box.value = defaults(timed: [])
        add("a")
        await makeApplier().run()
        #expect(store.writes.isEmpty)
        #expect(records.record(forKey: "work|uid-a") != nil)
    }

    // MARK: Restore

    @Test func restore_putsTheOriginalAlarmsBack_andDoesNotApplyAgain() async {
        add("a", alarms: [alarm(-3600)])
        addSeries("s1", dayOffsets: [2, 9], alarms: [alarm(-86_400)])
        let applier = makeApplier()
        await applier.run()
        #expect(applier.restorableCount() == 2)
        let result = await applier.restoreOriginalAlarms()
        #expect(result == .init(restored: 2))
        #expect(store.alarmsBySeries["a"] == [alarm(-3600)])
        #expect(store.alarmsBySeries["s1"] == [alarm(-86_400)])
        #expect(applier.restorableCount() == 0)
        // Restored events stay handled: the next pass does not write them again.
        let writes = store.writes.count
        await applier.run()
        #expect(store.writes.count == writes)
        #expect(store.alarmsBySeries["a"] == [alarm(-3600)])
    }

    @Test func restore_leavesEventsAlone_whoseAlarmsTheUserChanged() async {
        add("a")
        add("b")
        let applier = makeApplier()
        await applier.run()
        store.alarmsBySeries["a"] = [alarm(-7200)]
        let result = await applier.restoreOriginalAlarms()
        #expect(result == .init(restored: 1, changedByUser: 1))
        #expect(store.alarmsBySeries["a"] == [alarm(-7200)])
        #expect(store.alarmsBySeries["b"] == [])
    }

    @Test func restore_countsEventsThatAreGone_andDropsTheirRecords() async {
        add("a")
        let applier = makeApplier()
        await applier.run()
        store.events.removeAll()
        let result = await applier.restoreOriginalAlarms()
        #expect(result == .init(missing: 1))
        #expect(records.all().isEmpty)
    }

    @Test func restore_findsAnEventAgainAfterItsIdentifierChanged() async {
        add("a", uid: "uid-shared", alarms: [alarm(-3600)])
        let applier = makeApplier()
        await applier.run()
        store.events[0].id = "a-after-sync"
        store.alarmsBySeries["a-after-sync"] = store.alarmsBySeries["a"]
        let result = await applier.restoreOriginalAlarms()
        #expect(result.restored == 1)
        #expect(store.alarmsBySeries["a-after-sync"] == [alarm(-3600)])
    }

    @Test func restore_aFailedWrite_staysRestorableForASecondAttempt() async {
        add("a", alarms: [alarm(-3600)])
        let applier = makeApplier()
        await applier.run()
        store.failingSeries = ["a"]
        #expect(await applier.restoreOriginalAlarms() == .init(failed: 1))
        #expect(applier.restorableCount() == 1)
        store.failingSeries = []
        #expect(await applier.restoreOriginalAlarms() == .init(restored: 1))
    }

    // MARK: A changed default

    @Test func changedDefault_reachesTheEventsThatStillCarryTheOldList() async {
        add("a")
        let applier = makeApplier()
        await applier.run()
        box.value = defaults(timed: [oneHour, oneDay])
        await applier.run()
        #expect(Set(store.alarmsBySeries["a"] ?? []) == [alarm(-3600), alarm(-86_400)])
        #expect(records.record(forKey: "work|uid-a")?.appliedOffsets == ReminderOffset.normalized([oneHour, oneDay], isAllDay: false))
        // The original alarms are those from before Tagwerk's first write.
        #expect(records.record(forKey: "work|uid-a")?.originalAlarms == [])
    }

    @Test func changedDefault_leavesEventsAlone_theUserChanged() async {
        add("a")
        add("b")
        let applier = makeApplier()
        await applier.run()
        store.alarmsBySeries["a"] = [alarm(-7200)]
        box.value = defaults(timed: [oneHour])
        await applier.run()
        #expect(store.alarmsBySeries["a"] == [alarm(-7200)])
        #expect(store.alarmsBySeries["b"] == [alarm(-3600)])
        #expect(records.record(forKey: "work|uid-a")?.state == .userChanged)
        // Once flagged, the event is not looked at again, even when the alarms happen to equal a later default.
        box.value = defaults(timed: [fifteen])
        store.alarmsBySeries["a"] = [alarm(-900)]
        await applier.run()
        #expect(store.alarmsBySeries["a"] == [alarm(-900)])
        #expect(store.alarmsBySeries["b"] == [alarm(-900)])
    }

    @Test func changedDefault_toNone_removesTheAlarmsOfHandledEvents() async {
        add("a")
        let applier = makeApplier()
        await applier.run()
        box.value = defaults(timed: [])
        await applier.run()
        #expect(store.alarmsBySeries["a"] == [])
    }

    @Test func changedDefault_followsAnEventWhoseIdentifierChanged() async {
        add("a", uid: "uid-shared")
        let applier = makeApplier()
        await applier.run()
        store.events[0].id = "a-after-sync"
        store.alarmsBySeries["a-after-sync"] = store.alarmsBySeries["a"]
        box.value = defaults(timed: [oneHour])
        await applier.run()
        #expect(store.alarmsBySeries["a-after-sync"] == [alarm(-3600)])
    }

    @Test func changedDefault_forAnEventThatIsGone_dropsItsRecord() async {
        add("a")
        let applier = makeApplier()
        await applier.run()
        store.events.removeAll()
        box.value = defaults(timed: [oneHour])
        await applier.run()
        #expect(records.all().isEmpty)
    }

    // MARK: Failures and batches

    @Test func failedWrite_isNotRecorded_andTriedAgainAfterThePause() async {
        add("a")
        store.failingSeries = ["a"]
        let applier = makeApplier()
        await applier.run()
        #expect(store.writes.isEmpty)
        #expect(records.all().isEmpty)
        // Still within the pause: not tried again.
        store.failingSeries = []
        await applier.run()
        #expect(store.writes.isEmpty)
        clock.now = clock.now.addingTimeInterval(901)
        await applier.run()
        #expect(store.alarmsBySeries["a"] == [alarm(-900)])
        #expect(records.all().count == 1)
    }

    @Test func eventThatCannotBeRead_isTriedAgainLater() async {
        // The calendar knows the event but cannot read its alarms: a store without alarm support answers `nil`.
        @MainActor
        final class NoAlarmStore: CalendarStore {
            let calendarAccessState: AccessState = .fullAccess
            var events: [CalendarEvent] = []
            func events(in interval: DateInterval, calendarIDs: Set<String>?) -> [CalendarEvent] { events }
            func event(id: String) -> CalendarEvent? { events.first { $0.id == id } }
            func planCalendar(id: String?) -> ListInfo? { nil }
            func createPlanCalendar(named: String) throws -> ListInfo { throw TaskWriteError.notFound }
            func writableCalendars() -> [ListInfo] { [] }
            func eventCalendars() -> [ListInfo] { [] }
            func createBlock(_ draft: BlockDraft, in calendarID: String) throws -> CalendarEvent { throw TaskWriteError.notFound }
            func createEvent(_ draft: EventDraft) throws -> CalendarEvent { throw TaskWriteError.notFound }
            func updateEvent(id: String, with draft: EventDraft, span: EventSpan, expectedVersion: String?) throws -> CalendarEvent {
                throw TaskWriteError.notFound
            }
            func deleteEvent(id: String, span: EventSpan, expectedVersion: String?) throws {}
        }
        let blind = NoAlarmStore()
        blind.events = [add("a")]
        let applier = EventAlarmDefaults(store: blind, records: records, defaults: { [box] in box.value }, now: { [clock] in clock.now },
                                         calendar: calendar)
        await applier.run()
        #expect(records.all().isEmpty)
    }

    @Test func manyEvents_areHandledInBatches() async {
        for index in 0..<5 { add("e\(index)", days: index + 1) }
        let applier = makeApplier(batchSize: 2)
        await applier.run()
        #expect(store.writes.count == 2)
        await applier.run()
        #expect(store.writes.count == 4)
        await applier.run()
        #expect(store.writes.count == 5)
        await applier.run()
        #expect(store.writes.count == 5)
    }

    // MARK: Tidying up

    @Test func recordsOfEventsLongPast_areRemoved_butSeriesStay() async {
        add("a", days: 1)
        addSeries("s1", dayOffsets: [2])
        let applier = makeApplier()
        await applier.run()
        #expect(records.all().count == 2)
        clock.now = clock.now.addingTimeInterval(40 * 24 * 3600)
        store.events.removeAll()
        await applier.run()
        #expect(records.all().map(\.key) == ["work|uid-s1"])
    }
}
