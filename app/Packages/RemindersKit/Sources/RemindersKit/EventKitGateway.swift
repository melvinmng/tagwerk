import CoreGraphics
import EventKit
import Foundation
import TagwerkCore

/// The only owner of `EKEventStore`. Main-actor isolated so the non-Sendable store never
/// crosses threads; reminders are converted to `ReminderRecord` snapshots at the boundary.
@MainActor
public final class EventKitGateway: ReminderStore {
    public nonisolated static var defaultCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    private let store = EKEventStore()
    private let calendar: Calendar

    /// Emits whenever EventKit reports a change in reminders or events.
    public let changes: AsyncStream<Void>
    private let changesContinuation: AsyncStream<Void>.Continuation
    private var observer: (any NSObjectProtocol)?

    public init(calendar: Calendar = EventKitGateway.defaultCalendar) {
        self.calendar = calendar
        (changes, changesContinuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let continuation = changesContinuation
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { _ in
            continuation.yield()
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        changesContinuation.finish()
    }

    // MARK: Access

    public var accessState: AccessState { Self.accessState(EKEventStore.authorizationStatus(for: .reminder)) }

    public var calendarAccessState: AccessState { Self.accessState(EKEventStore.authorizationStatus(for: .event)) }

    public func requestAccess() async throws -> AccessState {
        guard accessState == .notDetermined else { return accessState }
        _ = try await store.requestFullAccessToReminders()
        return accessState
    }

    public func requestCalendarAccess() async throws -> AccessState {
        guard calendarAccessState == .notDetermined else { return calendarAccessState }
        _ = try await store.requestFullAccessToEvents()
        return calendarAccessState
    }

    // MARK: Lists and calendars

    // A fetch before authorization can leave EventKit empty until reset. Guard every
    // entry point here, including callers outside setup. Reset would invalidate a live editor.
    public func lists() -> [ListInfo] {
        guard accessState == .fullAccess else { return [] }
        return store.calendars(for: .reminder).map(Self.listInfo)
    }

    /// Drops cached calendars and items, e.g. after another `EKEventStore` created calendars.
    public func discardCachedData() {
        store.reset()
    }

    public func calendars() -> [ListInfo] {
        guard calendarAccessState == .fullAccess else { return [] }
        return store.calendars(for: .event).map(Self.listInfo)
    }

    // MARK: Reminders

    public func openReminders(in listIDs: Set<String>?) async -> [ReminderRecord] {
        (try? await openTaskReminders(in: listIDs)) ?? []
    }

    public func openTaskReminders(in listIDs: Set<String>?) async throws -> [ReminderRecord] {
        guard accessState == .fullAccess else { throw TaskWriteError.accessDenied }
        var calendars: [EKCalendar]?
        if let listIDs {
            let selected = store.calendars(for: .reminder).filter { listIDs.contains($0.calendarIdentifier) }
            if selected.isEmpty { return [] }
            calendars = selected
        }
        let calendar = self.calendar
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
        let result: [ReminderRecord]? = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                guard let reminders else { continuation.resume(returning: nil); return }
                continuation.resume(returning: Self.records(reminders, calendar: calendar))
            }
        }
        guard accessState == .fullAccess else { throw TaskWriteError.accessDenied }
        guard let result else {
            throw TaskWriteError.failed(String(localized: "Erinnerungen konnten nicht geladen werden.", bundle: .module))
        }
        return result
    }

    public func completionDates(in interval: DateInterval, listIDs: Set<String>?) async -> [Date] {
        guard accessState == .fullAccess else { return [] }
        var calendars: [EKCalendar]?
        if let listIDs {
            let selected = store.calendars(for: .reminder).filter { listIDs.contains($0.calendarIdentifier) }
            if selected.isEmpty { return [] }
            calendars = selected
        }
        let predicate = store.predicateForCompletedReminders(withCompletionDateStarting: interval.start, ending: interval.end,
                                                             calendars: calendars)
        let result = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                // Only dates leave the callback; titles are not needed for counting.
                continuation.resume(returning: (reminders ?? []).compactMap(\.completionDate))
            }
        }
        return accessState == .fullAccess ? result : []
    }

    public func completedReminders(in interval: DateInterval, listIDs: Set<String>) async -> [ReminderRecord] {
        guard accessState == .fullAccess else { return [] }
        let calendars = store.calendars(for: .reminder).filter { listIDs.contains($0.calendarIdentifier) }
        if calendars.isEmpty { return [] }
        let calendar = self.calendar
        let predicate = store.predicateForCompletedReminders(withCompletionDateStarting: interval.start, ending: interval.end,
                                                             calendars: calendars)
        let result = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: Self.records(reminders, calendar: calendar))
            }
        }
        return accessState == .fullAccess ? result : []
    }

    public func defaultListID() -> String? {
        guard accessState == .fullAccess else { return nil }
        return store.defaultCalendarForNewReminders()?.calendarIdentifier
    }

    public func reminder(id: String) -> ReminderRecord? {
        guard let reminder = ekReminder(id: id) else { return nil }
        return Self.record(reminder, calendar: calendar)
    }

    /// Writes only the fields of `record` that differ from the freshly loaded reminder, and the repetition
    /// only when `recurrence` is `.set`.
    public func save(_ record: ReminderRecord, recurrence: FieldChange<Recurrence?>) throws -> ReminderRecord {
        guard let reminder = ekReminder(id: record.id) else { throw TaskWriteError.notFound }
        let current = Self.record(reminder, calendar: calendar)
        if record.title != current.title { reminder.title = record.title }
        if record.notes != current.notes { reminder.notes = record.notes }
        if record.due != current.due {
            moveAlarms(of: reminder, from: current.due, to: record.due)
            reminder.dueDateComponents = Self.components(record.due)
        }
        if record.ekPriority != current.ekPriority { reminder.priority = record.ekPriority }
        if record.isCompleted != current.isCompleted { reminder.isCompleted = record.isCompleted }
        if record.listID != current.listID {
            guard let list = store.calendar(withIdentifier: record.listID) else { throw TaskWriteError.notFound }
            reminder.calendar = list
        }
        // After the due date, so a new rule is checked against the due date that will be saved.
        if case .set(let newRecurrence) = recurrence { try replaceRecurrence(of: reminder, with: newRecurrence) }
        try store.save(reminder, commit: true)
        return Self.record(reminder, calendar: calendar)
    }

    public func delete(id: String) throws {
        guard let reminder = ekReminder(id: id) else { throw TaskWriteError.notFound }
        try store.remove(reminder, commit: true)
    }

    public func create(title: String, notes: String?, due: DueDate?, ekPriority: Int, listID: String?,
                       recurrence: Recurrence?) throws -> ReminderRecord {
        guard accessState == .fullAccess else { throw TaskWriteError.accessDenied }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.notes = notes
        reminder.dueDateComponents = Self.components(due)
        if let alarmDate = ReminderMapping.alarmDate(for: due, calendar: calendar) {
            reminder.addAlarm(EKAlarm(absoluteDate: alarmDate))
        }
        reminder.priority = ekPriority
        let target = if let listID { store.calendar(withIdentifier: listID) } else { store.defaultCalendarForNewReminders() }
        guard let list = target, list.allowedEntityTypes.contains(.reminder) else {
            throw TaskWriteError.failed(String(localized: "Keine Erinnerungsliste gefunden", bundle: .module))
        }
        reminder.calendar = list
        if recurrence != nil { try replaceRecurrence(of: reminder, with: recurrence) }
        try store.save(reminder, commit: true)
        return Self.record(reminder, calendar: calendar)
    }

    /// Undo must never fall back to the default list or add the automatic due-time alarm of a new reminder.
    public func restoreDeleted(_ record: ReminderRecord) throws {
        guard accessState == .fullAccess else { throw TaskWriteError.accessDenied }
        guard let list = store.calendar(withIdentifier: record.listID) else { throw TaskWriteError.notFound }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        Self.applyRestoredFields(record, to: reminder, calendar: calendar)
        if let recurrence = record.recurrence { try replaceRecurrence(of: reminder, with: recurrence) }
        try store.save(reminder, commit: true)
    }

    static func applyRestoredFields(_ record: ReminderRecord, to reminder: EKReminder, calendar: Calendar) {
        reminder.title = record.title
        reminder.notes = record.notes
        reminder.dueDateComponents = components(record.due)
        reminder.priority = record.ekPriority
        if let (anchor, allDay) = alarmAnchor(of: reminder, calendar: calendar) {
            applyAlarmChanges(to: reminder, anchor: anchor, isAllDay: allDay, removing: [], adding: record.alarms, calendar: calendar)
        } else {
            for case .absolute(let date) in record.alarms { reminder.addAlarm(EKAlarm(absoluteDate: date)) }
        }
        // Setting the completion date also marks the reminder complete. A second write of isCompleted would reset it to now.
        if record.isCompleted {
            if let date = record.completedAt { reminder.completionDate = date }
            else { reminder.isCompleted = true }
        }
    }

    // MARK: Alarms

    public func setAlarms(_ offsets: [ReminderOffset], forReminder id: String) throws {
        try replaceAlarms(removing: [], adding: offsets, forReminder: id)
    }

    public func removeAlarms(_ offsets: [ReminderOffset], forReminder id: String) throws {
        try replaceAlarms(removing: offsets, adding: [], forReminder: id)
    }

    public func replaceAlarms(removing: [ReminderOffset], adding: [ReminderOffset], forReminder id: String) throws {
        guard let reminder = ekReminder(id: id) else { throw TaskWriteError.notFound }
        guard let (anchor, isAllDay) = Self.alarmAnchor(of: reminder, calendar: calendar) else {
            guard adding.isEmpty else {
                throw TaskWriteError.failed(String(localized: "Erinnerungen brauchen ein Fälligkeitsdatum.", bundle: .module))
            }
            return
        }
        Self.applyAlarmChanges(to: reminder, anchor: anchor, isAllDay: isAllDay, removing: removing, adding: adding, calendar: calendar)
        try store.save(reminder, commit: true)
    }

    public func removeDueTimeAlarm(forReminder id: String) throws {
        guard let reminder = ekReminder(id: id) else { throw TaskWriteError.notFound }
        guard let (anchor, isAllDay) = Self.alarmAnchor(of: reminder, calendar: calendar), !isAllDay else { return }
        guard Self.removeDueTimeAlarms(from: reminder, anchor: anchor) else { return }
        try store.save(reminder, commit: true)
    }

    public func reanchorAlarms(_ offsets: [ReminderOffset], from oldDue: DueDate?, forReminder id: String) throws {
        guard let oldDue, let reminder = ekReminder(id: id), let (anchor, isAllDay) = Self.alarmAnchor(of: reminder, calendar: calendar) else {
            return
        }
        let changed = Self.reanchorAlarms(of: reminder, offsets: offsets, oldAnchor: oldDue.startDate(in: calendar),
                                          oldIsAllDay: !oldDue.hasTime, newAnchor: anchor, newIsAllDay: isAllDay, calendar: calendar)
        if changed { try store.save(reminder, commit: true) }
    }

    /// Moves the alarms of the time-of-day `offsets` from the distance they had to `oldAnchor` to the distance that gives
    /// the same time of day from `newAnchor`. Returns whether an alarm changed.
    @discardableResult
    nonisolated static func reanchorAlarms(of reminder: EKReminder, offsets: [ReminderOffset], oldAnchor: Date, oldIsAllDay: Bool,
                                           newAnchor: Date, newIsAllDay: Bool, calendar: Calendar) -> Bool {
        var changed = false
        for offset in offsets {
            guard case .at = offset,
                  let wanted = AlarmMapping.relativeOffset(for: offset, anchor: newAnchor, isAllDay: newIsAllDay, calendar: calendar) else { continue }
            let stale = (reminder.alarms ?? []).first {
                $0.absoluteDate == nil
                    && alarm($0, matches: offset, anchor: oldAnchor, isAllDay: oldIsAllDay, calendar: calendar, includingAbsolute: false)
            }
            guard let stale, abs(stale.relativeOffset - wanted) >= 1 else { continue }
            stale.relativeOffset = wanted
            changed = true
        }
        return changed
    }

    /// Removes the fixed alarms at `anchor` itself; returns whether there was one.
    @discardableResult
    nonisolated static func removeDueTimeAlarms(from reminder: EKReminder, anchor: Date) -> Bool {
        let atDue = (reminder.alarms ?? []).filter { $0.structuredLocation == nil && $0.absoluteDate == anchor }
        for alarm in atDue { reminder.removeAlarm(alarm) }
        return !atDue.isEmpty
    }

    nonisolated static func applyAlarmChanges(to reminder: EKReminder, anchor: Date, isAllDay: Bool,
                                            removing: [ReminderOffset], adding: [ReminderOffset], calendar: Calendar) {
        if !removing.isEmpty {
            for alarm in reminder.alarms ?? [] where removing.contains(where: {
                alarmMatches(alarm, offset: $0, anchor: anchor, isAllDay: isAllDay, calendar: calendar, includingAbsolute: false)
            }) {
                reminder.removeAlarm(alarm)
            }
        }
        for offset in adding {
            let exists = (reminder.alarms ?? []).contains {
                alarmMatches($0, offset: offset, anchor: anchor, isAllDay: isAllDay, calendar: calendar, includingAbsolute: true)
            }
            if !exists, let alarm = Self.alarm(for: offset, anchor: anchor, isAllDay: isAllDay, calendar: calendar) {
                reminder.addAlarm(alarm)
            }
        }
    }

    private nonisolated static func alarmMatches(_ alarm: EKAlarm, offset: ReminderOffset, anchor: Date, isAllDay: Bool,
                                                 calendar: Calendar, includingAbsolute: Bool) -> Bool {
        Self.alarm(alarm, matches: offset, anchor: anchor, isAllDay: isAllDay, calendar: calendar, includingAbsolute: includingAbsolute)
    }

    /// The moment relative alarms of a reminder count from, and whether its due date has no time.
    nonisolated static func alarmAnchor(of reminder: EKReminder, calendar: Calendar = defaultCalendar) -> (Date, Bool)? {
        guard let due = dueDate(reminder.dueDateComponents) else { return nil }
        return (due.startDate(in: calendar), !due.hasTime)
    }

    /// The reminders Tagwerk can show for `alarms`: relative alarms and fixed moments; location alarms and alarms after
    /// the start are left out. A fixed alarm at the anchor itself (what the Reminders app adds for a due time) reads as
    /// "at time of event". Without an anchor only fixed moments are readable.
    nonisolated static func offsets(of alarms: [EKAlarm]?, anchor: Date?, isAllDay: Bool) -> [ReminderOffset] {
        let list: [ReminderOffset] = (alarms ?? []).compactMap { alarm in
            guard alarm.structuredLocation == nil else { return nil }
            if let date = alarm.absoluteDate {
                if let anchor, !isAllDay, date == anchor { return .before(amount: 0, unit: .minutes) }
                return .absolute(date)
            }
            guard anchor != nil else { return nil }
            return AlarmMapping.offset(relativeOffset: alarm.relativeOffset, isAllDay: isAllDay)
        }
        return ReminderOffset.normalized(list, isAllDay: isAllDay)
    }

    nonisolated static func alarm(for offset: ReminderOffset, anchor: Date, isAllDay: Bool, calendar: Calendar) -> EKAlarm? {
        if case .absolute(let date) = offset { return EKAlarm(absoluteDate: date) }
        guard let relative = AlarmMapping.relativeOffset(for: offset, anchor: anchor, isAllDay: isAllDay, calendar: calendar) else {
            return nil
        }
        return EKAlarm(relativeOffset: relative)
    }

    /// Whether `alarm` is the alarm that `offset` would write; `includingAbsolute` also accepts a fixed alarm at the
    /// moment the offset resolves to (to avoid adding a duplicate of the alarm the Reminders app made).
    nonisolated static func alarm(_ alarm: EKAlarm, matches offset: ReminderOffset, anchor: Date, isAllDay: Bool,
                                  calendar: Calendar, includingAbsolute: Bool) -> Bool {
        guard alarm.structuredLocation == nil else { return false }
        if case .absolute(let date) = offset { return alarm.absoluteDate == date }
        if let absolute = alarm.absoluteDate {
            return includingAbsolute && offset.fireDate(anchor: anchor, isAllDay: isAllDay, calendar: calendar) == absolute
        }
        guard let relative = AlarmMapping.relativeOffset(for: offset, anchor: anchor, isAllDay: isAllDay, calendar: calendar) else {
            return false
        }
        return abs(alarm.relativeOffset - relative) < 1
    }

    // MARK: Helpers

    /// Replaces all rules of the reminder by the one for `recurrence`; `nil` removes them all.
    /// Unverified assumption (plan §3, item 7): a reminder may carry several rules, so every one is removed.
    private func replaceRecurrence(of reminder: EKReminder, with recurrence: Recurrence?) throws {
        var newRule: EKRecurrenceRule?
        if let recurrence {
            guard reminder.dueDateComponents != nil else { throw ReminderMapping.recurrenceNeedsDue }
            guard let rule = RecurrenceMapping.ekRule(for: recurrence, calendar: calendar) else {
                throw ReminderMapping.invalidRecurrence
            }
            newRule = rule
        }
        for existing in reminder.recurrenceRules ?? [] { reminder.removeRecurrenceRule(existing) }
        if let newRule { reminder.addRecurrenceRule(newRule) }
    }

    /// Moves absolute alarms that equal the old due time (see `ReminderMapping.movedAlarmDates`).
    private func moveAlarms(of reminder: EKReminder, from oldDue: DueDate?, to newDue: DueDate?) {
        let oldMoment = ReminderMapping.alarmDate(for: oldDue, calendar: calendar)
        let newMoment = ReminderMapping.alarmDate(for: newDue, calendar: calendar)
        guard let oldMoment, let newMoment, let alarms = reminder.alarms else { return }
        for alarm in alarms {
            guard let date = alarm.absoluteDate,
                  let moved = ReminderMapping.movedAlarmDates([date], from: oldMoment, to: newMoment).first,
                  moved != date else { continue }
            alarm.absoluteDate = moved
        }
    }

    private func ekReminder(id: String) -> EKReminder? {
        guard accessState == .fullAccess else { return nil }
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return nil }
        reminder.refresh()
        return reminder
    }

    /// The snapshots of a fetch result. A named nonisolated function, because a closure literal written inside this main-actor class
    /// is checked against the main actor when EventKit calls it on its own queue, which traps.
    nonisolated static func records(_ reminders: [EKReminder]?, calendar: Calendar) -> [ReminderRecord] {
        (reminders ?? []).map { record($0, calendar: calendar) }
    }

    nonisolated static func record(_ reminder: EKReminder, calendar: Calendar = defaultCalendar) -> ReminderRecord {
        let anchor = alarmAnchor(of: reminder, calendar: calendar)
        return ReminderRecord(
            id: reminder.calendarItemIdentifier,
            title: reminder.title ?? "",
            notes: reminder.notes,
            due: dueDate(reminder.dueDateComponents),
            ekPriority: reminder.priority,
            isCompleted: reminder.isCompleted,
            listID: reminder.calendar?.calendarIdentifier ?? "",
            lastModified: reminder.lastModifiedDate,
            recurrence: recurrence(reminder, calendar: calendar),
            createdAt: reminder.creationDate,
            completedAt: reminder.completionDate,
            alarms: offsets(of: reminder.alarms, anchor: anchor?.0, isAllDay: anchor?.1 ?? false)
        )
    }

    /// Maps the first EventKit rule (see `RecurrenceMapping`); Tagwerk reads only one rule per reminder.
    nonisolated static func recurrence(_ reminder: EKReminder, calendar: Calendar = defaultCalendar) -> Recurrence? {
        guard let rule = reminder.recurrenceRules?.first, let due = dueDate(reminder.dueDateComponents) else { return nil }
        return RecurrenceMapping.recurrence(from: rule, due: due, calendar: calendar)
    }

    nonisolated static func dueDate(_ components: DateComponents?) -> DueDate? {
        guard let components, let year = components.year, let month = components.month, let day = components.day else {
            return nil
        }
        return DueDate(year: year, month: month, day: day, hour: components.hour, minute: components.minute)
    }

    nonisolated static func components(_ due: DueDate?) -> DateComponents? {
        guard let due else { return nil }
        var parts = due.dayComponents()
        if due.hasTime {
            parts.hour = due.hour
            parts.minute = due.minute
        }
        return parts
    }

    nonisolated static func listInfo(_ calendar: EKCalendar) -> ListInfo {
        let source: EKSource? = calendar.source
        return ListInfo(id: calendar.calendarIdentifier, title: calendar.title,
                        colorHex: hex(calendar.cgColor), kind: kind(calendar.type),
                        isWritable: calendar.allowsContentModifications, sourceID: source?.sourceIdentifier)
    }

    nonisolated static func kind(_ type: EKCalendarType) -> CalendarKind {
        switch type {
        case .local: .local
        case .calDAV: .calDAV
        case .exchange: .exchange
        case .subscription: .subscription
        case .birthday: .birthday
        @unknown default: .other
        }
    }

    nonisolated static func accessState(_ status: EKAuthorizationStatus) -> AccessState {
        switch status {
        case .fullAccess: .fullAccess
        case .writeOnly: .writeOnly
        case .denied: .denied
        case .restricted: .restricted
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }

    nonisolated static func hex(_ color: CGColor?) -> String? {
        guard let color, let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color.converted(to: srgb, intent: .defaultIntent, options: nil),
              let parts = converted.components, parts.count >= 3 else { return nil }
        let channels = parts.prefix(3).map { Int((max(0, min(1, $0)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channels[0], channels[1], channels[2])
    }
}

// MARK: - Calendar events and the plan calendar

extension EventKitGateway: CalendarStore {
    public func events(in interval: DateInterval, calendarIDs: Set<String>?) -> [CalendarEvent] {
        CalendarBlockRules.uniqueIDs(rawEvents(in: interval, calendarIDs: calendarIDs))
    }

    public func eventWindow(in interval: DateInterval, calendarIDs: Set<String>?) -> CalendarEventWindow {
        CalendarEventWindow(interval: interval, calendarIDs: calendarIDs, events: rawEvents(in: interval, calendarIDs: calendarIDs))
    }

    private func rawEvents(in interval: DateInterval, calendarIDs: Set<String>?) -> [CalendarEvent] {
        guard calendarAccessState == .fullAccess else { return [] }
        var calendars: [EKCalendar]?
        if let calendarIDs {
            let selected = store.calendars(for: .event).filter { calendarIDs.contains($0.calendarIdentifier) }
            if selected.isEmpty { return [] }
            calendars = selected
        }
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: calendars)
        return store.events(matching: predicate).map(Self.calendarEvent)
    }

    public func event(id: String) -> CalendarEvent? {
        ekEvent(id: id).map(Self.calendarEvent)
    }

    public func planCalendar(id: String?) -> ListInfo? {
        guard calendarAccessState == .fullAccess, let id, let calendar = store.calendar(withIdentifier: id),
              calendar.allowedEntityTypes.contains(.event), calendar.allowsContentModifications else { return nil }
        return Self.listInfo(calendar)
    }

    /// New calendar in iCloud when available (visible on Mac and Watch), otherwise on the device.
    public func createPlanCalendar(named name: String) throws -> ListInfo {
        guard calendarAccessState == .fullAccess else { throw TaskWriteError.accessDenied }
        let sources = store.sources
        guard let source = sources.first(where: { $0.sourceType == .calDAV && $0.title == "iCloud" })
            ?? sources.first(where: { $0.sourceType == .local }) else {
            throw TaskWriteError.failed(String(localized: "Keine Kalenderquelle verfügbar", bundle: .module))
        }
        return try saveCalendar(named: name, source: source, isPlan: true)
    }

    public struct CalendarAccount: Identifiable, Sendable {
        public let id: String
        public let title: String
    }

    private var calendarSources: [EKSource] {
        guard calendarAccessState == .fullAccess else { return [] }
        return store.sources.filter { source in
            !source.isDelegate && [.local, .calDAV, .exchange].contains(source.sourceType)
        }
    }

    public func calendarAccounts() -> [CalendarAccount] {
        guard calendarAccessState == .fullAccess else { return [] }
        let preferred = store.defaultCalendarForNewEvents?.source.sourceIdentifier
        return calendarSources.map { CalendarAccount(id: $0.sourceIdentifier, title: $0.title) }
            .sorted { $0.id == preferred && $1.id != preferred }
    }

    public func createCalendar(named name: String, accountID: String) throws -> ListInfo {
        guard calendarAccessState == .fullAccess else { throw TaskWriteError.accessDenied }
        guard let source = calendarSources.first(where: { $0.sourceIdentifier == accountID }) else {
            throw TaskWriteError.failed(String(localized: "Keine Kalenderquelle verfügbar", bundle: .module))
        }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            throw TaskWriteError.failed(String(localized: "Gib einen Kalendernamen ein.", bundle: .module))
        }
        return try saveCalendar(named: title, source: source, isPlan: false)
    }

    private func saveCalendar(named name: String, source: EKSource, isPlan: Bool) throws -> ListInfo {
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = name
        if isPlan {
            calendar.cgColor = CGColor(srgbRed: 0.18, green: 0.72, blue: 0.63, alpha: 1)
        }
        calendar.source = source
        try store.saveCalendar(calendar, commit: true)
        return Self.listInfo(calendar)
    }

    public func createBlock(_ draft: BlockDraft, in calendarID: String) throws -> CalendarEvent {
        guard calendarAccessState == .fullAccess else { throw TaskWriteError.accessDenied }
        guard let calendar = store.calendar(withIdentifier: calendarID), calendar.allowsContentModifications else {
            throw TaskWriteError.failed(String(localized: "Kein Plan-Kalender", bundle: .module))
        }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.end
        event.url = TaskLinkURL.make(draft.taskID)
        event.notes = CalendarBlockRules.blockNotes
        // The alarms count from the start of the block; normalized as in `replaceAlarms`. An empty list adds none.
        let calendarForAlarms = Calendar.current
        for offset in ReminderOffset.normalized(draft.alarms, isAllDay: false) {
            if let alarm = Self.alarm(for: offset, anchor: draft.start, isAllDay: false, calendar: calendarForAlarms) {
                event.addAlarm(alarm)
            }
        }
        try store.save(event, span: .thisEvent, commit: true)
        let stored = enforcingTagwerkAlarms(draft.alarms, on: event, calendar: calendarForAlarms)
        return Self.calendarEvent(stored)
    }

    public func eventCalendars() -> [ListInfo] {
        calendars()
    }

    /// The store and event for Apple's event editor ("Weitere Optionen …"); a new event when `id` is nil.
    public func eventForSystemEditor(id: String?, draft: EventDraft) -> (store: EKEventStore, event: EKEvent)? {
        guard calendarAccessState == .fullAccess else { return nil }
        if let id {
            guard let existing = ekEvent(id: id) else { return nil }
            return (store, existing)
        }
        // An empty ID means the user has no plan calendar. Never substitute a different
        // calendar for an explicit ID that disappeared while the form was open.
        let target = draft.calendarID.isEmpty ? store.defaultCalendarForNewEvents : store.calendar(withIdentifier: draft.calendarID)
        guard let target, target.allowedEntityTypes.contains(.event), target.allowsContentModifications else { return nil }
        let event = EKEvent(eventStore: store)
        event.calendar = target
        Self.apply(draft, to: event, calendar: calendar)
        return (store, event)
    }

    public func writableCalendars() -> [ListInfo] {
        guard calendarAccessState == .fullAccess else { return [] }
        return store.calendars(for: .event).filter(\.allowsContentModifications).map(Self.listInfo)
    }

    public func createEvent(_ draft: EventDraft) throws -> CalendarEvent {
        guard calendarAccessState == .fullAccess else { throw TaskWriteError.accessDenied }
        guard let ekCalendar = store.calendar(withIdentifier: draft.calendarID), ekCalendar.allowsContentModifications else {
            throw TaskWriteError.failed(String(localized: "Dieser Kalender kann nicht geändert werden.", bundle: .module))
        }
        let event = EKEvent(eventStore: store)
        event.calendar = ekCalendar
        Self.apply(draft, to: event, calendar: calendar)
        try store.save(event, span: .thisEvent, commit: true)
        // `nil` means Tagwerk has no list for this event, so the alarms the system adds stay.
        let stored = draft.alarms.map { enforcingTagwerkAlarms($0, on: event, calendar: calendar) } ?? event
        return Self.calendarEvent(stored)
    }

    public func updateEvent(id: String, with draft: EventDraft, span: EventSpan, expectedVersion: String?) throws -> CalendarEvent {
        guard let event = ekEvent(id: id) else { throw TaskWriteError.notFound }
        let current = Self.calendarEvent(event)
        try CalendarBlockRules.checkEditable(current)
        try CalendarBlockRules.checkVersion(of: current, expected: expectedVersion)
        if draft.calendarID != current.calendarID {
            guard let target = store.calendar(withIdentifier: draft.calendarID), target.allowsContentModifications else {
                throw TaskWriteError.failed(String(localized: "Dieser Kalender kann nicht geändert werden.", bundle: .module))
            }
            event.calendar = target
        }
        Self.apply(draft, to: event, calendar: calendar)
        try store.save(event, span: Self.ekSpan(span), commit: true)
        return Self.calendarEvent(event)
    }

    public func alarms(ofEvent id: String) -> [ReminderOffset] {
        guard let event = ekEvent(id: id) else { return [] }
        return Self.offsets(of: event.alarms, anchor: event.startDate, isAllDay: event.isAllDay)
    }

    public func replaceableAlarms(ofEvent id: String) -> [StoredAlarm]? {
        guard let event = ekEventForAlarms(id: id, wholeSeries: true) else { return nil }
        return Self.replaceableAlarms(of: event)
    }

    public func replaceAlarms(ofEvent id: String, with alarms: [StoredAlarm], wholeSeries: Bool) throws {
        guard let event = ekEventForAlarms(id: id, wholeSeries: wholeSeries) else { throw TaskWriteError.notFound }
        try CalendarBlockRules.checkEditable(Self.calendarEvent(event))
        Self.removeReplaceableAlarms(of: event, isAllDay: event.isAllDay)
        for stored in alarms {
            if let date = stored.absoluteDate {
                event.addAlarm(EKAlarm(absoluteDate: date))
            } else if let relative = stored.relativeOffset {
                event.addAlarm(EKAlarm(relativeOffset: relative))
            }
        }
        // `.futureEvents` on the first occurrence of a series changes the whole series without splitting it; `ekEventForAlarms`
        // hands back that first occurrence when the whole series is wanted.
        try store.save(event, span: wholeSeries && event.hasRecurrenceRules ? .futureEvents : .thisEvent, commit: true)
    }

    /// The event whose alarms are read or written: the occurrence for `id`, or for a series the first occurrence, which stands for
    /// the series in EventKit (the identifier of an occurrence is the identifier of its series).
    private func ekEventForAlarms(id: String, wholeSeries: Bool) -> EKEvent? {
        guard let occurrence = ekEvent(id: id) else { return nil }
        guard wholeSeries, occurrence.hasRecurrenceRules, let identifier = occurrence.eventIdentifier,
              let first = store.event(withIdentifier: identifier) else { return occurrence }
        first.refresh()
        return first
    }

    /// The alarms of `event` that `removeReplaceableAlarms` removes, as the calendar stores them.
    nonisolated static func replaceableAlarms(of event: EKEvent) -> [StoredAlarm] {
        (event.alarms ?? []).filter { isReplaceable($0, isAllDay: event.isAllDay) }.map { alarm in
            alarm.absoluteDate.map { StoredAlarm(absoluteDate: $0) } ?? StoredAlarm(relativeOffset: alarm.relativeOffset)
        }
    }

    /// Alarms Tagwerk can read back and write again: not location based, and either a fixed moment or a distance before the start.
    private nonisolated static func isReplaceable(_ alarm: EKAlarm, isAllDay: Bool) -> Bool {
        alarm.structuredLocation == nil
            && (alarm.absoluteDate != nil || AlarmMapping.offset(relativeOffset: alarm.relativeOffset, isAllDay: isAllDay) != nil)
    }

    public func deleteEvent(id: String, span: EventSpan, expectedVersion: String?) throws {
        guard let event = ekEvent(id: id) else { throw TaskWriteError.notFound }
        let current = Self.calendarEvent(event)
        try CalendarBlockRules.checkEditable(current)
        try CalendarBlockRules.checkVersion(of: current, expected: expectedVersion)
        try store.remove(event, span: Self.ekSpan(span), commit: true)
    }

    /// Removes replaceable alarms before `event.isAllDay` changes because EventKit mutates existing relative alarms inside the `isAllDay` setter.
    nonisolated static func apply(_ draft: EventDraft, to event: EKEvent, calendar: Calendar = defaultCalendar) {
        if draft.alarms != nil {
            removeReplaceableAlarms(of: event, isAllDay: event.isAllDay)
        }
        event.title = draft.title
        event.isAllDay = draft.isAllDay
        event.startDate = draft.start
        event.endDate = draft.end
        event.notes = draft.notes
        event.location = draft.location
        event.url = draft.url
        if let alarms = draft.alarms {
            addNormalizedAlarms(alarms, to: event, calendar: calendar)
        }
    }

    /// Makes the alarms of an event just created by Tagwerk equal `desired` (normalized). Alarms that are not in the list are
    /// removed, including the default alert from Settings > Calendar > Default Alert Times that the system adds while saving
    /// (issue #358); missing ones are added and duplicates dropped. Location alarms and alarms after the start are removed as
    /// well, since Tagwerk never creates them on a new event. Returns whether the event was changed. Only for new events:
    /// edits of existing events leave alarms Tagwerk cannot show alone (see `apply`).
    @discardableResult
    nonisolated static func enforceAlarms(_ desired: [ReminderOffset], on event: EKEvent, calendar: Calendar) -> Bool {
        let wanted = ReminderOffset.normalized(desired, isAllDay: event.isAllDay)
        var unclaimed = wanted
        var changed = false
        for existing in event.alarms ?? [] {
            let match = unclaimed.firstIndex {
                alarm(existing, matches: $0, anchor: event.startDate, isAllDay: event.isAllDay, calendar: calendar,
                      includingAbsolute: false)
            }
            if let match {
                unclaimed.remove(at: match)
            } else {
                event.removeAlarm(existing)
                changed = true
            }
        }
        for offset in unclaimed {
            if let alarm = alarm(for: offset, anchor: event.startDate, isAllDay: event.isAllDay, calendar: calendar) {
                event.addAlarm(alarm)
                changed = true
            }
        }
        return changed
    }

    /// Reads the saved event back and writes it a second time only if the system added alarms of its own. A re-fetch by
    /// identifier followed by `refresh()` is used because the system adds the default alert in the calendar daemon, so the
    /// in-memory object that was just saved may not show it; the refresh pulls the stored state. The event has been created
    /// at this point, so a failing second save does not throw (the caller would show an error and the user might create
    /// the event again); the returned event then shows what is stored.
    private func enforcingTagwerkAlarms(_ desired: [ReminderOffset]?, on saved: EKEvent, calendar: Calendar) -> EKEvent {
        let stored = saved.eventIdentifier.flatMap { store.event(withIdentifier: $0) } ?? saved
        stored.refresh()
        guard Self.enforceAlarms(desired ?? [], on: stored, calendar: calendar) else { return stored }
        do {
            try store.save(stored, span: .thisEvent, commit: true)
        } catch {
            stored.refresh()
        }
        return stored
    }

    private nonisolated static func removeReplaceableAlarms(of event: EKEvent, isAllDay: Bool) {
        for alarm in event.alarms ?? [] where isReplaceable(alarm, isAllDay: isAllDay) {
            event.removeAlarm(alarm)
        }
    }

    private nonisolated static func addNormalizedAlarms(_ offsets: [ReminderOffset], to event: EKEvent, calendar: Calendar) {
        for offset in ReminderOffset.normalized(offsets, isAllDay: event.isAllDay) {
            if let alarm = Self.alarm(for: offset, anchor: event.startDate, isAllDay: event.isAllDay, calendar: calendar) {
                event.addAlarm(alarm)
            }
        }
    }

    nonisolated static func ekSpan(_ span: EventSpan) -> EKSpan {
        switch span {
        case .thisEvent: .thisEvent
        case .futureEvents: .futureEvents
        }
    }

    private func ekEvent(id: String) -> EKEvent? {
        guard calendarAccessState == .fullAccess else { return nil }
        let (scopedIdentifier, occurrence) = CalendarBlockRules.parseOccurrenceID(id)
        let (identifier, calendarID) = CalendarBlockRules.parseCalendarScope(scopedIdentifier)
        guard let occurrence else {
            let event = store.event(withIdentifier: identifier)
            event?.refresh()
            return event
        }
        let calendars: [EKCalendar]?
        if let calendarID {
            guard let calendar = store.calendar(withIdentifier: calendarID) else { return nil }
            calendars = [calendar]
        } else {
            calendars = nil
        }
        func find(windowDays: Double) -> EKEvent? {
            let predicate = store.predicateForEvents(withStart: occurrence.addingTimeInterval(-windowDays * 86_400),
                                                     end: occurrence.addingTimeInterval(windowDays * 86_400), calendars: calendars)
            return store.events(matching: predicate).first {
                $0.eventIdentifier == identifier && abs(($0.occurrenceDate ?? $0.startDate).timeIntervalSince(occurrence)) < 1
            }
        }
        // One occurrence of a series: `occurrenceDate` keeps the original time even after the occurrence was
        // moved on its own, so search a wide window around it.
        return find(windowDays: 60) ?? find(windowDays: 730)
    }

    public nonisolated static func calendarEvent(_ event: EKEvent) -> CalendarEvent {
        let attendees = event.attendees ?? []
        let declined = attendees.first(where: \.isCurrentUser)?.participantStatus == .declined
        let identifier = event.eventIdentifier ?? event.calendarItemIdentifier
        var result = CalendarEvent(
            // Subscribed calendars and detached occurrences can share one identifier across many events, so
            // they always get the occurrence in their ID (see `CalendarBlockRules.uniqueIDs` for the rest).
            id: CalendarBlockRules.occurrenceID(eventIdentifier: identifier, occurrence: event.occurrenceDate ?? event.startDate,
                                                isRecurring: event.hasRecurrenceRules || event.isDetached
                                                    || event.calendar?.type == .subscription),
            externalID: event.calendarItemExternalIdentifier,
            calendarID: event.calendar?.calendarIdentifier ?? "",
            title: event.title ?? "",
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay,
            url: event.url,
            isBusy: event.availability != .free && !declined,
            version: event.lastModifiedDate.map { String($0.timeIntervalSince1970) } ?? "0"
        )
        result.isCancelled = event.status == .canceled
        result.attendeeNames = attendees.compactMap { attendee in
            guard !attendee.isCurrentUser,
                  let name = attendee.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
            return name
        }
        result.isRecurring = event.hasRecurrenceRules
        result.isDetached = event.isDetached
        result.isInvitation = event.hasAttendees && event.organizer?.isCurrentUser == false
        result.isEditable = event.calendar?.allowsContentModifications ?? false
        result.notes = event.notes
        result.location = event.location
        if let coordinate = event.structuredLocation?.geoLocation?.coordinate {
            result.latitude = coordinate.latitude
            result.longitude = coordinate.longitude
        }
        // Same translation as `alarms(ofEvent:)`; the list is only read when the event has alarms at all.
        if event.hasAlarms {
            result.alarms = Self.offsets(of: event.alarms, anchor: event.startDate, isAllDay: event.isAllDay)
        }
        return result
    }
}

