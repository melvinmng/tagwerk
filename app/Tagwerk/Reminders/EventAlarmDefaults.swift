import Foundation
import os
import RemindersKit
import TagwerkCore

/// Puts Tagwerk's default list for calendar events ("Kalendertermine") into the alarms of the events in the calendars Tagwerk shows.
///
/// - **Once, then respected.** An event is handled once: Tagwerk replaces its alarms by the default list and writes a record
///   (`CalendarAlarmRecord`) with the alarms it had before. The set of records is the set of handled events; an event with a record is
///   never written again, whatever the user does to its alarms in the calendar app.
/// - **One series, one write.** All occurrences of a series share a key (`EventAlarmHandling.key`) and are handled through the series.
/// - **Only what Tagwerk may write.** Read-only calendars and invitations are left alone (they get Tagwerk notifications instead, see
///   `EventReminderPolicy`), and so are time blocks and events linked to a task: those have their own default.
/// - **A changed default** reaches the handled events that still carry exactly what Tagwerk wrote; events the user changed since stay.
/// - **Restore:** `restoreOriginalAlarms()` puts the alarms from before back, for every event that still carries what Tagwerk wrote.
///
/// The work happens in small batches and gives the main actor back between two events, because the calendar store belongs to the main
/// actor; a pass writes at most `batchSize` events and continues after a pause, so a first run over a large calendar never blocks the
/// interface or hammers EventKit. A failed write is logged and tried again later, never shown as an error.
@MainActor
final class EventAlarmDefaults {
    /// What `restoreOriginalAlarms()` did.
    struct RestoreResult: Equatable {
        /// Events whose original alarms are back.
        var restored = 0
        /// Events Tagwerk left as they are because the user changed their alarms after Tagwerk wrote them.
        var changedByUser = 0
        /// Events that are gone from the calendar.
        var missing = 0
        /// Events that could not be written; a second attempt may work.
        var failed = 0
    }

    private let store: any CalendarStore
    private let records: CalendarAlarmRecordStore
    /// The default list for calendar events, `nil` while the feature is off (no calendar access, nothing set in the settings).
    private let loadDefaults: @MainActor () -> ReminderDefaults?
    /// The calendars Tagwerk shows; `nil` for all.
    private let calendarIDs: @MainActor () -> Set<String>?
    private let isLinkedToTask: (CalendarEvent) -> Bool
    private let now: () -> Date
    private let calendar: Calendar
    private let batchSize: Int
    private let retryDelay: TimeInterval
    private let continuationDelay: Duration
    private let log = Logger(subsystem: "local.tagwerk", category: "event-alarm-defaults")

    private var isRunning = false
    private var rerunRequested = false
    private var pendingRun: Task<Void, Never>?
    private var lastPassEnd: Date = .distantPast
    /// When a write that failed may be tried again, by key. Memory only: after a restart every event is tried again.
    private var retryAfter: [String: Date] = [:]
    /// Set by a pass that stopped at the batch limit while more events wait.
    private var hasMore = false

    /// Records of single events are kept this long after the event started.
    static let recordRetention: TimeInterval = 30 * 24 * 3600
    /// The least time between two passes started by `requestRun()`.
    static let minimumPassInterval: TimeInterval = 30

    init(store: any CalendarStore, records: CalendarAlarmRecordStore, defaults: @escaping @MainActor () -> ReminderDefaults?,
         calendarIDs: @escaping @MainActor () -> Set<String>? = { nil },
         isLinkedToTask: @escaping (CalendarEvent) -> Bool = { $0.url.flatMap(TaskLinkURL.parse) != nil },
         now: @escaping () -> Date = Date.init, calendar: Calendar = .tagwerk, batchSize: Int = 25,
         retryDelay: TimeInterval = 15 * 60, continuationDelay: Duration = .seconds(20)) {
        self.store = store
        self.records = records
        self.loadDefaults = defaults
        self.calendarIDs = calendarIDs
        self.isLinkedToTask = isLinkedToTask
        self.now = now
        self.calendar = calendar
        self.batchSize = batchSize
        self.retryDelay = retryDelay
        self.continuationDelay = continuationDelay
    }

    // MARK: Running

    /// Asks for a pass without waiting for it: after a load, a change of the calendar or a change of the default. Passes never start
    /// closer together than `minimumPassInterval`; requests that arrive meanwhile share one pass.
    func requestRun() {
        guard pendingRun == nil else { return }
        let wait = max(0, Self.minimumPassInterval - now().timeIntervalSince(lastPassEnd))
        pendingRun = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard let self, !Task.isCancelled else { return }
            self.pendingRun = nil
            await self.run()
        }
    }

    /// One pass: first the handled events whose default changed, then the events that are new. Runs one at a time; a call while a pass
    /// runs makes it go around once more.
    func run() async {
        guard !isRunning else {
            rerunRequested = true
            return
        }
        isRunning = true
        defer { isRunning = false }
        repeat {
            rerunRequested = false
            await pass()
        } while rerunRequested
        lastPassEnd = now()
        if hasMore { scheduleContinuation() }
    }

    private func scheduleContinuation() {
        guard pendingRun == nil else { return }
        let delay = continuationDelay
        pendingRun = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            self.pendingRun = nil
            await self.run()
        }
    }

    private func pass() async {
        hasMore = false
        guard let defaults = loadDefaults() else { return }
        var budget = batchSize
        let current = now()
        records.prune(before: current.addingTimeInterval(-Self.recordRetention))
        var locator = Locator(store: store, calendar: calendar, now: current)
        await followChangedDefault(defaults, budget: &budget, locator: &locator)
        await handleNewEvents(defaults, budget: &budget, now: current)
    }

    // MARK: New events

    private func handleNewEvents(_ defaults: ReminderDefaults, budget: inout Int, now current: Date) async {
        let events = store.events(in: EventAlarmHandling.window(now: current, calendar: calendar), calendarIDs: calendarIDs())
        let candidates = EventAlarmHandling.candidates(in: events, handled: records.handledKeys(), skipping: isLinkedToTask)
            .filter { (retryAfter[$0.key] ?? .distantPast) <= current }
        for candidate in candidates {
            guard budget > 0 else {
                hasMore = true
                return
            }
            budget -= 1
            handle(candidate.event, key: candidate.key, defaults: defaults, now: current)
            // The calendar store belongs to the main actor: give it back between two events.
            await Task.yield()
        }
    }

    private func handle(_ event: CalendarEvent, key: String, defaults: ReminderDefaults, now current: Date) {
        guard let original = store.replaceableAlarms(ofEvent: event.id) else {
            retryAfter[key] = current.addingTimeInterval(retryDelay)
            return
        }
        let offsets = defaults.offsets(for: .event, isAllDay: event.isAllDay)
        let desired = EventAlarmHandling.storedAlarms(for: offsets, event: event, calendar: calendar)
        let record = CalendarAlarmRecord(key: key, event: event, original: original, appliedOffsets: offsets, appliedAlarms: desired,
                                         updatedAt: current)
        // The record first: if the app stops between the two steps, the original alarms are not lost.
        do { try records.insert(record) } catch {
            log.error("Storing the record of an event failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        // Already as wanted (for example no alarms and the default "Keine"): handled without a write.
        guard !StoredAlarm.areEquivalent(original, desired) else { return }
        do {
            try store.replaceAlarms(ofEvent: event.id, with: desired, wholeSeries: event.isRecurring)
            // What the calendar holds now is the reference for "the user changed it", not what was asked for.
            if let written = store.replaceableAlarms(ofEvent: event.id), written != desired {
                record.setApplied(offsets: offsets, alarms: written, at: current)
                try? records.save()
            }
        } catch {
            log.error("Writing the default alarms failed: \(error.localizedDescription, privacy: .public)")
            try? records.delete(record)
            retryAfter[key] = current.addingTimeInterval(retryDelay)
        }
    }

    // MARK: Changed default

    /// The default list changed: events that still carry exactly what Tagwerk wrote get the new list. A record whose event was
    /// changed by the user since is marked and never looked at again.
    private func followChangedDefault(_ defaults: ReminderDefaults, budget: inout Int, locator: inout Locator) async {
        for record in records.all() where record.state == .applied {
            let wanted = defaults.offsets(for: .event, isAllDay: record.isAllDay)
            guard !Self.sameOffsets(record.appliedOffsets, wanted, isAllDay: record.isAllDay),
                  (retryAfter[record.key] ?? .distantPast) <= now() else { continue }
            guard budget > 0 else {
                hasMore = true
                return
            }
            budget -= 1
            reapply(record, defaults: defaults, locator: &locator)
            await Task.yield()
        }
    }

    private func reapply(_ record: CalendarAlarmRecord, defaults: ReminderDefaults, locator: inout Locator) {
        guard let event = locator.find(record) else {
            // The event is gone (deleted, or out of reach): nothing to keep up to date.
            try? records.delete(record)
            return
        }
        guard let current = store.replaceableAlarms(ofEvent: event.id) else {
            retryAfter[record.key] = now().addingTimeInterval(retryDelay)
            return
        }
        guard StoredAlarm.areEquivalent(current, record.appliedAlarms) else {
            record.state = .userChanged
            try? records.save()
            return
        }
        let offsets = defaults.offsets(for: .event, isAllDay: event.isAllDay)
        let desired = EventAlarmHandling.storedAlarms(for: offsets, event: event, calendar: calendar)
        do {
            if !StoredAlarm.areEquivalent(current, desired) {
                try store.replaceAlarms(ofEvent: event.id, with: desired, wholeSeries: record.isRecurring)
            }
            record.eventID = event.id
            record.isAllDay = event.isAllDay
            record.setApplied(offsets: offsets, alarms: store.replaceableAlarms(ofEvent: event.id) ?? desired, at: now())
            try? records.save()
        } catch {
            log.error("Applying the changed default failed: \(error.localizedDescription, privacy: .public)")
            retryAfter[record.key] = now().addingTimeInterval(retryDelay)
        }
    }

    /// Whether two default lists are the same reminders, whatever their spelling (24 hours and 1 day).
    private static func sameOffsets(_ lhs: [ReminderOffset], _ rhs: [ReminderOffset], isAllDay: Bool) -> Bool {
        let left = ReminderOffset.normalized(lhs, isAllDay: isAllDay)
        let right = ReminderOffset.normalized(rhs, isAllDay: isAllDay)
        return left.count == right.count && zip(left, right).allSatisfy { $0.isEquivalent(to: $1) }
    }

    // MARK: Restore

    /// Puts the original alarms back on every event Tagwerk changed and that still carries exactly what Tagwerk wrote. Events the user
    /// changed since keep their alarms. Restored events stay in the handled set: Tagwerk does not apply the default to them again.
    func restoreOriginalAlarms() async -> RestoreResult {
        // A pass in progress is let to end its current event; the two never write at once.
        while isRunning { await Task.yield() }
        isRunning = true
        defer {
            isRunning = false
            if rerunRequested { requestRun() }
        }
        var result = RestoreResult()
        var locator = Locator(store: store, calendar: calendar, now: now())
        for record in records.all() where record.state != .restored {
            guard record.state == .applied else {
                result.changedByUser += 1
                continue
            }
            guard let event = locator.find(record) else {
                try? records.delete(record)
                result.missing += 1
                continue
            }
            guard let current = store.replaceableAlarms(ofEvent: event.id) else {
                result.failed += 1
                continue
            }
            guard StoredAlarm.areEquivalent(current, record.appliedAlarms) else {
                record.state = .userChanged
                try? records.save()
                result.changedByUser += 1
                continue
            }
            do {
                if !StoredAlarm.areEquivalent(current, record.originalAlarms) {
                    try store.replaceAlarms(ofEvent: event.id, with: record.originalAlarms, wholeSeries: record.isRecurring)
                }
                record.state = .restored
                record.updatedAt = now()
                try? records.save()
                result.restored += 1
            } catch {
                log.error("Restoring the alarms failed: \(error.localizedDescription, privacy: .public)")
                result.failed += 1
            }
            await Task.yield()
        }
        return result
    }

    /// The number of events Tagwerk changed that can still be restored; the settings page shows the action only when it is not zero.
    func restorableCount() -> Int {
        records.all().filter { $0.state != .restored }.count
    }

    // MARK: Finding an event again

    /// Finds the event of a record: by the last known ID first, then, because the identifier can change after a sync, by its key in a
    /// window of events (read once per pass).
    @MainActor
    private struct Locator {
        let store: any CalendarStore
        let calendar: Calendar
        let now: Date
        private var index: [String: CalendarEvent]?

        init(store: any CalendarStore, calendar: Calendar, now: Date) {
            self.store = store
            self.calendar = calendar
            self.now = now
        }

        mutating func find(_ record: CalendarAlarmRecord) -> CalendarEvent? {
            if let event = store.event(id: record.eventID), EventAlarmHandling.key(for: event) == record.key { return event }
            if index == nil {
                let start = calendar.date(byAdding: .day, value: -30, to: now) ?? now
                let end = calendar.date(byAdding: .day, value: 2 * EventAlarmHandling.windowDays, to: now) ?? now
                var byKey: [String: CalendarEvent] = [:]
                for event in store.events(in: DateInterval(start: start, end: end), calendarIDs: nil).sorted(by: { $0.start < $1.start }) {
                    byKey[EventAlarmHandling.key(for: event)] = byKey[EventAlarmHandling.key(for: event)] ?? event
                }
                index = byKey
            }
            return index?[record.key]
        }
    }
}
