import Foundation
import RemindersKit
import SwiftData
import TagwerkCore

/// One calendar event (or series) whose alarms Tagwerk handled once: the set of these records is the "handled" set of the default
/// alarms for calendar events. A record exists from the moment Tagwerk looked at the event, so the event is never handled twice, and
/// it keeps the alarms the event had before, so they can be put back. Lives on this device only: the keys are calendar identifiers.
/// Schema rule: later attributes must be optional or have a default value.
@Model
final class CalendarAlarmRecord {
    /// What became of the alarms since Tagwerk wrote them.
    enum State: String {
        /// The event still carries exactly the list Tagwerk wrote; a changed default is applied to it.
        case applied
        /// The user changed the alarms afterwards (or the event could not be read as written): Tagwerk leaves them alone for good.
        case userChanged
        /// The original alarms were put back; Tagwerk does not apply the default to the event again.
        case restored
    }

    /// `EventAlarmHandling.key(for:)`: stable for a series, across a changed event identifier and for every occurrence.
    @Attribute(.unique) var key: String
    /// The ID of an occurrence seen last; the first way to find the event again.
    var eventID: String = ""
    var calendarID: String = ""
    var isRecurring: Bool = false
    var isAllDay: Bool = false
    /// The start of the occurrence that was handled, for tidying up records of events long past.
    var lastStart: Date = Date.now
    /// JSON of `[StoredAlarm]`: the alarms the event had before Tagwerk replaced them (only those it replaces).
    var originalAlarmsData: Data = Data()
    /// JSON of `[ReminderOffset]`: the default list that was applied, compared with the current default without reading the calendar.
    var appliedOffsetsData: Data = Data()
    /// JSON of `[StoredAlarm]`: the alarms Tagwerk wrote, compared with what the event carries now to see whether the user changed them.
    var appliedAlarmsData: Data = Data()
    var stateRaw: String = State.applied.rawValue
    var updatedAt: Date = Date.now

    init(key: String, event: CalendarEvent, original: [StoredAlarm], appliedOffsets: [ReminderOffset], appliedAlarms: [StoredAlarm],
         updatedAt: Date = .now) {
        self.key = key
        self.eventID = event.id
        self.calendarID = event.calendarID
        self.isRecurring = event.isRecurring
        self.isAllDay = event.isAllDay
        self.lastStart = event.start
        self.originalAlarmsData = Self.encode(original)
        self.appliedOffsetsData = Self.encode(appliedOffsets)
        self.appliedAlarmsData = Self.encode(appliedAlarms)
        self.updatedAt = updatedAt
    }

    var state: State {
        get { State(rawValue: stateRaw) ?? .userChanged }
        set { stateRaw = newValue.rawValue }
    }

    var originalAlarms: [StoredAlarm] { Self.decode(originalAlarmsData) }
    var appliedOffsets: [ReminderOffset] { Self.decode(appliedOffsetsData) }
    var appliedAlarms: [StoredAlarm] { Self.decode(appliedAlarmsData) }

    func setApplied(offsets: [ReminderOffset], alarms: [StoredAlarm], at date: Date) {
        appliedOffsetsData = Self.encode(offsets)
        appliedAlarmsData = Self.encode(alarms)
        updatedAt = date
    }

    private static func encode<Value: Encodable>(_ value: Value) -> Data { (try? JSONEncoder().encode(value)) ?? Data() }

    private static func decode<Value: Decodable>(_ data: Data) -> [Value] { (try? JSONDecoder().decode([Value].self, from: data)) ?? [] }
}

/// Reads and writes the records of handled calendar events. Reading never inserts a record.
@MainActor
final class CalendarAlarmRecordStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func all() -> [CalendarAlarmRecord] {
        (try? context.fetch(FetchDescriptor<CalendarAlarmRecord>())) ?? []
    }

    /// The keys of every handled event, whatever became of its alarms.
    func handledKeys() -> Set<String> {
        Set(all().map(\.key))
    }

    func record(forKey key: String) -> CalendarAlarmRecord? {
        var descriptor = FetchDescriptor<CalendarAlarmRecord>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// Stores a record before the calendar is written, so a crash in between never loses the original alarms.
    func insert(_ record: CalendarAlarmRecord) throws {
        context.insert(record)
        try context.save()
    }

    func save() throws {
        try context.save()
    }

    func delete(_ record: CalendarAlarmRecord) throws {
        context.delete(record)
        try context.save()
    }

    /// Removes the records of single events that ended before `cutoff`: nothing will remind there any more, and putting their alarms
    /// back would change events of the past. A series stays as long as it exists. Returns the number removed.
    @discardableResult
    func prune(before cutoff: Date) -> Int {
        let stale = all().filter { !$0.isRecurring && $0.lastStart < cutoff }
        guard !stale.isEmpty else { return 0 }
        for record in stale { context.delete(record) }
        return (try? context.save()) != nil ? stale.count : 0
    }
}
