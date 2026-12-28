import Foundation
import SwiftData
import TagwerkCore

// Generated from the SwiftData models by the backup stage (#158); kept in the repository and maintained by hand from here on.
// One `Codable` value per model, with the same attribute names. Records are named by their natural keys, never by a
// `PersistentIdentifier`. A new attribute needs a line here, or the round-trip test fails; a new model needs a value type, or
// the completeness test fails.

/// A model that is part of the backup file.
protocol BackupEntity: Codable, Equatable {
    associatedtype Record: PersistentModel
    /// The name of the model class, for the completeness check against the schema.
    static var modelName: String { get }
    init(_ record: Record)
    /// A new record with every attribute set from the value; not yet inserted.
    func makeRecord() -> Record
}

struct LocalTaskBackup: BackupEntity {
    static let modelName = "LocalTask"
    var id: UUID
    var title: String
    var notes: String?
    var dueYear: Int?
    var dueMonth: Int?
    var dueDay: Int?
    var dueHour: Int?
    var dueMinute: Int?
    var priorityRaw: Int?
    var estimateMinutes: Int?
    var isCompleted: Bool
    var revision: Int
    var createdAt: Date
    var completedAt: Date?
    var recurrenceData: Data?

    init(_ record: LocalTask) {
        id = record.id
        title = record.title
        notes = record.notes
        dueYear = record.dueYear
        dueMonth = record.dueMonth
        dueDay = record.dueDay
        dueHour = record.dueHour
        dueMinute = record.dueMinute
        priorityRaw = record.priorityRaw
        estimateMinutes = record.estimateMinutes
        isCompleted = record.isCompleted
        revision = record.revision
        createdAt = record.createdAt
        completedAt = record.completedAt
        recurrenceData = record.recurrenceData
    }

    func makeRecord() -> LocalTask {
        let record = LocalTask(id: id, title: title, createdAt: createdAt)
        record.id = id
        record.title = title
        record.notes = notes
        record.dueYear = dueYear
        record.dueMonth = dueMonth
        record.dueDay = dueDay
        record.dueHour = dueHour
        record.dueMinute = dueMinute
        record.priorityRaw = priorityRaw
        record.estimateMinutes = estimateMinutes
        record.isCompleted = isCompleted
        record.revision = revision
        record.createdAt = createdAt
        record.completedAt = completedAt
        record.recurrenceData = recurrenceData
        return record
    }
}

struct LocalOccurrenceCompletionBackup: BackupEntity {
    static let modelName = "LocalOccurrenceCompletion"
    var taskID: UUID
    var completedAt: Date
    var previousDueYear: Int
    var previousDueMonth: Int
    var previousDueDay: Int
    var previousDueHour: Int?
    var previousDueMinute: Int?
    var previousCount: Int?
    var revision: Int

    init(_ record: LocalOccurrenceCompletion) {
        taskID = record.taskID
        completedAt = record.completedAt
        previousDueYear = record.previousDueYear
        previousDueMonth = record.previousDueMonth
        previousDueDay = record.previousDueDay
        previousDueHour = record.previousDueHour
        previousDueMinute = record.previousDueMinute
        previousCount = record.previousCount
        revision = record.revision
    }

    func makeRecord() -> LocalOccurrenceCompletion {
        let record = LocalOccurrenceCompletion(taskID: taskID, completedAt: completedAt, previousDue: DueDate(year: previousDueYear, month: previousDueMonth, day: previousDueDay), previousCount: previousCount, revision: revision)
        record.taskID = taskID
        record.completedAt = completedAt
        record.previousDueYear = previousDueYear
        record.previousDueMonth = previousDueMonth
        record.previousDueDay = previousDueDay
        record.previousDueHour = previousDueHour
        record.previousDueMinute = previousDueMinute
        record.previousCount = previousCount
        record.revision = revision
        return record
    }
}

struct DayAssignmentBackup: BackupEntity {
    static let modelName = "DayAssignment"
    var taskKey: String
    var year: Int
    var month: Int
    var day: Int
    var order: Int
    var createdAt: Date

    init(_ record: DayAssignment) {
        taskKey = record.taskKey
        year = record.year
        month = record.month
        day = record.day
        order = record.order
        createdAt = record.createdAt
    }

    func makeRecord() -> DayAssignment {
        let record = DayAssignment(taskKey: taskKey, day: PlanDay(year: year, month: month, day: day), order: order, createdAt: createdAt)
        record.taskKey = taskKey
        record.year = year
        record.month = month
        record.day = day
        record.order = order
        record.createdAt = createdAt
        return record
    }
}

struct DayOverrideBackup: BackupEntity {
    static let modelName = "DayOverrideRecord"
    var dayKey: String
    var year: Int
    var month: Int
    var day: Int
    var isOff: Bool
    var startMinutes: Int?
    var endMinutes: Int?

    init(_ record: DayOverrideRecord) {
        dayKey = record.dayKey
        year = record.year
        month = record.month
        day = record.day
        isOff = record.isOff
        startMinutes = record.startMinutes
        endMinutes = record.endMinutes
    }

    func makeRecord() -> DayOverrideRecord {
        let record = DayOverrideRecord(day: PlanDay(year: year, month: month, day: day), override: .off)
        record.dayKey = dayKey
        record.year = year
        record.month = month
        record.day = day
        record.isOff = isOff
        record.startMinutes = startMinutes
        record.endMinutes = endMinutes
        return record
    }
}

struct ReminderEstimateBackup: BackupEntity {
    static let modelName = "ReminderEstimateRecord"
    var reminderID: String
    var minutes: Int

    init(_ record: ReminderEstimateRecord) {
        reminderID = record.reminderID
        minutes = record.minutes
    }

    func makeRecord() -> ReminderEstimateRecord {
        let record = ReminderEstimateRecord(reminderID: reminderID, minutes: minutes)
        record.reminderID = reminderID
        record.minutes = minutes
        return record
    }
}

struct EventTaskLinkBackup: BackupEntity {
    static let modelName = "EventTaskLink"
    var eventKey: String
    var taskKey: String
    var createdAt: Date

    init(_ record: EventTaskLink) {
        eventKey = record.eventKey
        taskKey = record.taskKey
        createdAt = record.createdAt
    }

    func makeRecord() -> EventTaskLink {
        let record = EventTaskLink(eventKey: eventKey, taskKey: taskKey, createdAt: createdAt)
        record.eventKey = eventKey
        record.taskKey = taskKey
        record.createdAt = createdAt
        return record
    }
}

struct RecurringEffortValueBackup: BackupEntity {
    static let modelName = "RecurringEffortValue"
    var reminderID: String
    var fromYear: Int
    var fromMonth: Int
    var fromDay: Int
    var minutes: Int

    init(_ record: RecurringEffortValue) {
        reminderID = record.reminderID
        fromYear = record.fromYear
        fromMonth = record.fromMonth
        fromDay = record.fromDay
        minutes = record.minutes
    }

    func makeRecord() -> RecurringEffortValue {
        let record = RecurringEffortValue(reminderID: reminderID, from: PlanDay(year: fromYear, month: fromMonth, day: fromDay), minutes: minutes)
        record.reminderID = reminderID
        record.fromYear = fromYear
        record.fromMonth = fromMonth
        record.fromDay = fromDay
        record.minutes = minutes
        return record
    }
}

struct RecurringEffortOverrideBackup: BackupEntity {
    static let modelName = "RecurringEffortOverride"
    var key: String
    var reminderID: String
    var year: Int
    var month: Int
    var day: Int
    var minutes: Int

    init(_ record: RecurringEffortOverride) {
        key = record.key
        reminderID = record.reminderID
        year = record.year
        month = record.month
        day = record.day
        minutes = record.minutes
    }

    func makeRecord() -> RecurringEffortOverride {
        let record = RecurringEffortOverride(reminderID: reminderID, day: PlanDay(year: year, month: month, day: day), minutes: minutes)
        record.key = key
        record.reminderID = reminderID
        record.year = year
        record.month = month
        record.day = day
        record.minutes = minutes
        return record
    }
}

struct RecurringOccurrenceDoneBackup: BackupEntity {
    static let modelName = "RecurringOccurrenceDone"
    var key: String
    var reminderID: String

    init(_ record: RecurringOccurrenceDone) {
        key = record.key
        reminderID = record.reminderID
    }

    func makeRecord() -> RecurringOccurrenceDone {
        let record = RecurringOccurrenceDone(reminderID: reminderID, day: PlanDay(year: 1970, month: 1, day: 1))
        record.key = key
        record.reminderID = reminderID
        return record
    }
}

struct DayLunchBackup: BackupEntity {
    static let modelName = "DayLunchRecord"
    var dayKey: String
    var startMinutes: Int
    var minutes: Int

    init(_ record: DayLunchRecord) {
        dayKey = record.dayKey
        startMinutes = record.startMinutes
        minutes = record.minutes
    }

    func makeRecord() -> DayLunchRecord {
        let record = DayLunchRecord(day: PlanDay(year: 1970, month: 1, day: 1), startMinutes: startMinutes, minutes: minutes)
        record.dayKey = dayKey
        record.startMinutes = startMinutes
        record.minutes = minutes
        return record
    }
}

struct EventAvailabilityMarkBackup: BackupEntity {
    static let modelName = "EventAvailabilityMark"
    var key: String
    var eventKey: String
    var seriesFrom: Date?
    var isFree: Bool

    init(_ record: EventAvailabilityMark) {
        key = record.key
        eventKey = record.eventKey
        seriesFrom = record.seriesFrom
        isFree = record.isFree
    }

    func makeRecord() -> EventAvailabilityMark {
        let record = EventAvailabilityMark(eventKey: eventKey, seriesFrom: seriesFrom, isFree: isFree)
        record.key = key
        record.eventKey = eventKey
        record.seriesFrom = seriesFrom
        record.isFree = isFree
        return record
    }
}

struct EventTravelOverrideBackup: BackupEntity {
    static let modelName = "EventTravelOverride"
    var key: String
    var eventKey: String
    var seriesFrom: Date?
    var modeName: String
    var minutes: Int
    /// Transport and start per event (V1); absent in files written before, which read as "not chosen".
    var transportRaw: String?
    var startRaw: String?

    init(_ record: EventTravelOverride) {
        key = record.key
        eventKey = record.eventKey
        seriesFrom = record.seriesFrom
        modeName = record.modeName
        minutes = record.minutes
        transportRaw = record.transportRaw
        startRaw = record.startRaw
    }

    func makeRecord() -> EventTravelOverride {
        let record = EventTravelOverride(TravelOverride(eventKey: eventKey, seriesFrom: seriesFrom,
                                                        mode: TravelOverrideMode(storedName: modeName, minutes: minutes)))
        record.key = key
        record.modeName = modeName
        record.minutes = minutes
        record.transportRaw = transportRaw
        record.startRaw = startRaw
        return record
    }
}

struct EventMergeDecisionBackup: BackupEntity {
    static let modelName = "EventMergeDecision"
    var key: String
    var placeholderEventID: String?
    var ruleTitle: String?
    var ruleCalendarID: String?
    var isMerged: Bool

    init(_ record: EventMergeDecision) {
        key = record.key
        placeholderEventID = record.placeholderEventID
        ruleTitle = record.ruleTitle
        ruleCalendarID = record.ruleCalendarID
        isMerged = record.isMerged
    }

    func makeRecord() -> EventMergeDecision {
        let record = EventMergeDecision(key: key, placeholderEventID: placeholderEventID, ruleTitle: ruleTitle, ruleCalendarID: ruleCalendarID, isMerged: isMerged)
        record.key = key
        record.placeholderEventID = placeholderEventID
        record.ruleTitle = ruleTitle
        record.ruleCalendarID = ruleCalendarID
        record.isMerged = isMerged
        return record
    }
}

struct EventDeadlineMarkBackup: BackupEntity {
    static let modelName = "EventDeadlineMark"
    var eventKey: String
    var externalID: String?
    var calendarID: String
    var title: String
    var start: Date
    var isAllDay: Bool
    var isSeries: Bool
    var lastSeen: Date?
    var createdAt: Date

    init(_ record: EventDeadlineMark) {
        eventKey = record.eventKey
        externalID = record.externalID
        calendarID = record.calendarID
        title = record.title
        start = record.start
        isAllDay = record.isAllDay
        isSeries = record.isSeries
        lastSeen = record.lastSeen
        createdAt = record.createdAt
    }

    func makeRecord() -> EventDeadlineMark {
        let record = EventDeadlineMark(eventKey: eventKey, externalID: externalID, calendarID: calendarID, title: title, start: start, isAllDay: isAllDay, isSeries: isSeries, createdAt: createdAt)
        record.eventKey = eventKey
        record.externalID = externalID
        record.calendarID = calendarID
        record.title = title
        record.start = start
        record.isAllDay = isAllDay
        record.isSeries = isSeries
        record.lastSeen = lastSeen
        record.createdAt = createdAt
        return record
    }
}

struct DeadlineEventLinkBackup: BackupEntity {
    static let modelName = "DeadlineEventLink"
    var key: String
    var deadlineKey: String
    var eventKey: String
    var isSeries: Bool
    var externalID: String?
    var calendarID: String
    var title: String
    var start: Date
    var deadlineTitle: String
    var until: Date
    var createdAt: Date

    init(_ record: DeadlineEventLink) {
        key = record.key
        deadlineKey = record.deadlineKey
        eventKey = record.eventKey
        isSeries = record.isSeries
        externalID = record.externalID
        calendarID = record.calendarID
        title = record.title
        start = record.start
        deadlineTitle = record.deadlineTitle
        until = record.until
        createdAt = record.createdAt
    }

    func makeRecord() -> DeadlineEventLink {
        let record = DeadlineEventLink(deadlineKey: deadlineKey, eventKey: eventKey, isSeries: isSeries, externalID: externalID, calendarID: calendarID, title: title, start: start, deadlineTitle: deadlineTitle, until: until, createdAt: createdAt)
        record.key = key
        record.deadlineKey = deadlineKey
        record.eventKey = eventKey
        record.isSeries = isSeries
        record.externalID = externalID
        record.calendarID = calendarID
        record.title = title
        record.start = start
        record.deadlineTitle = deadlineTitle
        record.until = until
        record.createdAt = createdAt
        return record
    }
}

struct DeadlineSuggestionDismissalBackup: BackupEntity {
    static let modelName = "DeadlineSuggestionDismissal"
    var eventKey: String
    var start: Date

    init(_ record: DeadlineSuggestionDismissal) {
        eventKey = record.eventKey
        start = record.start
    }

    func makeRecord() -> DeadlineSuggestionDismissal {
        let record = DeadlineSuggestionDismissal(eventKey: eventKey, start: start)
        record.eventKey = eventKey
        record.start = start
        return record
    }
}

