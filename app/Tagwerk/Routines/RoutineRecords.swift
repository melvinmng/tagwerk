import Foundation
import Observation
import SwiftData
import TagwerkCore

/// What a day holds for the routines (phase 7 design §5.2). Local only; `dayKey` is unique like `DayOverrideRecord`.
@Model
final class RoutineDayRecord {
    @Attribute(.unique) var dayKey: String = ""
    var year: Int = 1970
    var month: Int = 1
    var day: Int = 1
    /// JSON of `[String]`, at most three.
    var gratitudeData: Data? = nil
    var startCompletedAt: Date? = nil
    /// "✕" on the morning card.
    var startDismissed: Bool = false
    var closeCompletedAt: Date? = nil
    /// JSON of `[UUID]`, the checked checklist points.
    var checkedItemIDsData: Data? = nil

    init(day: PlanDay) {
        self.dayKey = day.dayKey
        self.year = day.year
        self.month = day.month
        self.day = day.day
    }

    var value: RoutineDayValue {
        let gratitude = gratitudeData.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        let checked = checkedItemIDsData.flatMap { try? JSONDecoder().decode([UUID].self, from: $0) } ?? []
        return RoutineDayValue(gratitude: gratitude, startCompletedAt: startCompletedAt, startDismissed: startDismissed,
                               closeCompletedAt: closeCompletedAt, checkedItemIDs: Set(checked))
    }

    func apply(_ value: RoutineDayValue) {
        gratitudeData = value.gratitude.isEmpty ? nil : try? JSONEncoder().encode(value.gratitude)
        startCompletedAt = value.startCompletedAt
        startDismissed = value.startDismissed
        closeCompletedAt = value.closeCompletedAt
        checkedItemIDsData = value.checkedItemIDs.isEmpty ? nil : try? JSONEncoder().encode(value.checkedItemIDs.sorted { $0.uuidString < $1.uuidString })
    }
}

/// A point of the evening checklist (design §5.2).
@Model
final class EveningChecklistItemRecord {
    var id: UUID = UUID()
    var title: String = ""
    var order: Int = 0
    /// Minutes before the target bedtime; `nil` means no reminder.
    var offsetMinutes: Int? = nil
    var createdAt: Date = Date.now

    init(_ item: ChecklistItem, createdAt: Date) {
        self.id = item.id
        self.createdAt = createdAt
        apply(item)
    }

    func apply(_ item: ChecklistItem) {
        title = item.title
        order = item.order
        offsetMinutes = item.offsetMinutes
    }

    var value: ChecklistItem { ChecklistItem(id: id, title: title, order: order, offsetMinutes: offsetMinutes) }
}

/// A task marked as focus of a day (design §5.2, deviation A2: `title` is remembered, so a task that left the list can
/// still be shown crossed out). No unique field: the same task may be focus on several days.
@Model
final class FocusMarkRecord {
    /// `TaskID.key`.
    var taskKey: String = ""
    var year: Int = 1970
    var month: Int = 1
    var day: Int = 1
    var order: Int = 0
    /// Set as soon as the app sees the task as completed.
    var doneAt: Date? = nil
    var createdAt: Date = Date.now
    var title: String = ""

    init(taskKey: String, title: String, day: PlanDay, order: Int, createdAt: Date) {
        self.taskKey = taskKey
        self.title = title
        self.year = day.year
        self.month = day.month
        self.day = day.day
        self.order = order
        self.createdAt = createdAt
    }

    var planDay: PlanDay { PlanDay(year: year, month: month, day: day) }
    var value: FocusMark { FocusMark(taskKey: taskKey, title: title, order: order, doneAt: doneAt) }
}

/// The reflection of one week (design §5.3), keyed by the Monday as "YYYY-MM-DD". Never sent anywhere.
@Model
final class WeekReflectionRecord {
    @Attribute(.unique) var weekKey: String = ""
    var wentWell: String = ""
    var burdens: String = ""
    var plannedAppointments: Bool = false
    var plannedHabits: Bool = false
    var plannedTasks: Bool = false
    var updatedAt: Date = Date.now
    /// "Wie laufen meine Ziele, Projekte und Tasks?"; new with the original weekly template.
    var goalsProgress: String = ""
    var gratitudeTaken: Bool = false

    init(weekStart: PlanDay, updatedAt: Date) {
        self.weekKey = weekStart.dayKey
        self.updatedAt = updatedAt
    }

    /// The appointments and the habits of earlier versions are one point now: it counts as done only when both were.
    /// An older week with just one of the two shows the new point open (decision D4).
    var value: WeekReflection {
        WeekReflection(wentWell: wentWell, burdens: burdens, goalsProgress: goalsProgress,
                       calendarPlanned: plannedAppointments && plannedHabits, tasksPlanned: plannedTasks,
                       gratitudeTaken: gratitudeTaken)
    }

    func apply(_ value: WeekReflection) {
        wentWell = value.wentWell
        burdens = value.burdens
        goalsProgress = value.goalsProgress
        plannedAppointments = value.calendarPlanned
        plannedHabits = value.calendarPlanned
        plannedTasks = value.tasksPlanned
        gratitudeTaken = value.gratitudeTaken
    }
}

/// What the weekly review keeps per week: the texts of the reflection and the checks of the planning of the next week.
struct WeekReflection: Equatable {
    var wentWell = ""
    var burdens = ""
    var goalsProgress = ""
    /// Appointments and habits entered into the calendar.
    var calendarPlanned = false
    var tasksPlanned = false
    var gratitudeTaken = false
}

struct FocusMark: Equatable, Identifiable {
    var id: String { taskKey }
    var taskKey: String
    var title: String
    var order: Int
    var doneAt: Date?

    var taskID: TaskID? { TaskID(key: taskKey) }
}

/// Reads and writes the routine days and the evening checklist. Reading never inserts. Nothing here leaves the device.
@MainActor
@Observable
final class RoutineStore {
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let now: () -> Date
    /// Bumped by every write; views read it to follow changes.
    private(set) var revision = 0

    @ObservationIgnored private let fetchReflection: @MainActor (ModelContext, FetchDescriptor<WeekReflectionRecord>) throws -> WeekReflectionRecord?
    @ObservationIgnored private let commitReflection: @MainActor (ModelContext) throws -> Void

    init(context: ModelContext, now: @escaping () -> Date = Date.init,
         fetchReflection: @escaping @MainActor (ModelContext, FetchDescriptor<WeekReflectionRecord>) throws -> WeekReflectionRecord? = {
             try $0.fetch($1).first
         },
         commitReflection: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() }) {
        self.fetchReflection = fetchReflection
        self.commitReflection = commitReflection
        self.context = context
        self.now = now
    }

    // MARK: Days

    /// `.empty` without a record.
    func day(_ day: PlanDay) -> RoutineDayValue {
        _ = revision
        return dayRecord(day)?.value ?? .empty
    }

    /// Applies the change; the record is inserted on the first write.
    func update(_ day: PlanDay, _ change: (inout RoutineDayValue) -> Void) {
        let record = dayRecord(day) ?? { let new = RoutineDayRecord(day: day); context.insert(new); return new }()
        var value = record.value
        change(&value)
        value.gratitude = RoutineDayValue.normalizedGratitude(value.gratitude)
        record.apply(value)
        save()
    }

    /// The days inside `range` whose evening wrap-up was completed.
    func closedDays(in range: ClosedRange<PlanDay>) -> Set<PlanDay> {
        _ = revision
        let records = (try? context.fetch(FetchDescriptor<RoutineDayRecord>(predicate: #Predicate { $0.closeCompletedAt != nil }))) ?? []
        return Set(records.map { PlanDay(year: $0.year, month: $0.month, day: $0.day) }.filter { range.contains($0) })
    }

    /// Every day with at least one gratitude entry, with its entries (blank ones are left out). Days without any are not listed.
    func gratitudeDays() -> [PlanDay: [String]] {
        _ = revision
        let records = (try? context.fetch(FetchDescriptor<RoutineDayRecord>(predicate: #Predicate { $0.gratitudeData != nil }))) ?? []
        var result: [PlanDay: [String]] = [:]
        for record in records {
            let entries = record.value.gratitude.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !entries.isEmpty { result[PlanDay(year: record.year, month: record.month, day: record.day)] = entries }
        }
        return result
    }

    private func dayRecord(_ day: PlanDay) -> RoutineDayRecord? {
        let key = day.dayKey
        return try? context.fetch(FetchDescriptor<RoutineDayRecord>(predicate: #Predicate { $0.dayKey == key })).first
    }

    // MARK: Checklist

    /// By order.
    func checklist() -> [ChecklistItem] {
        _ = revision
        return itemRecords().sorted { ($0.order, $0.createdAt) < ($1.order, $1.createdAt) }.map(\.value)
    }

    /// Inserts or updates by id. `false` for a fifth reminder; the title is cut to 60 characters and
    /// the offset is rounded to steps of five minutes within 0 to 240.
    @discardableResult
    func saveItem(_ item: ChecklistItem) -> Bool {
        var item = item
        item.title = String(item.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(RoutineSchedule.titleLimit))
        item.offsetMinutes = item.offsetMinutes.map(Self.normalizedOffset)
        let records = itemRecords()
        if item.offsetMinutes != nil {
            let otherReminders = records.filter { $0.id != item.id && $0.offsetMinutes != nil }.count
            guard otherReminders < RoutineSchedule.maximumReminders else { return false }
        }
        let existing = records.first { $0.id == item.id }
        if let existing { existing.apply(item) } else { context.insert(EveningChecklistItemRecord(item, createdAt: now())) }
        save()
        return true
    }

    /// Reclaim available reminder slots in checklist order. Return only items that lost their reminder.
    func restoreItems(_ items: [ChecklistItem]) -> [ChecklistItem] {
        var withoutReminder: [ChecklistItem] = []
        for var item in items {
            if saveItem(item) { continue }
            item.offsetMinutes = nil
            saveItem(item)
            withoutReminder.append(item)
        }
        return withoutReminder
    }

    func deleteItem(_ id: UUID) {
        if let record = itemRecord(id) { context.delete(record) }
        save()
    }

    func reorderItems(_ ids: [UUID]) {
        let recordsByID = Dictionary(itemRecords().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, id) in ids.enumerated() { recordsByID[id]?.order = index }
        save()
    }

    /// Replaces an untouched list of the former three-point suggestion with the current suggestion. Checked points of
    /// earlier days point to the deleted ids and no longer count (`checkedCount` ignores them). `false` for any other
    /// list, which stays as it is.
    @discardableResult
    func replaceLegacySuggestion() -> Bool {
        let items = checklist()
        guard RoutineSchedule.isLegacySuggestion(items) else { return false }
        for item in items { deleteItem(item.id) }
        adoptSuggestion()
        return true
    }

    /// Gives "Helle Lichter ausmachen" the offset 60 in an untouched list of the former five-point suggestion (RO6b). The
    /// caller runs it once per installation. `false` for any other list, which stays as it is.
    @discardableResult
    func upgradeLightsOffset() -> Bool {
        guard let upgraded = RoutineSchedule.upgradedLightsOffset(checklist()), let lights = upgraded.first else { return false }
        return saveItem(lights)
    }

    /// Creates the suggested points (design §11), only into an empty list.
    func adoptSuggestion() {
        guard checklist().isEmpty else { return }
        for (index, suggestion) in RoutineSchedule.suggestedItems.enumerated() {
            saveItem(ChecklistItem(title: suggestion.title, order: index, offsetMinutes: suggestion.offsetMinutes))
        }
    }

    static func normalizedOffset(_ minutes: Int) -> Int {
        let clamped = min(RoutineSchedule.offsetRange.upperBound, max(RoutineSchedule.offsetRange.lowerBound, minutes))
        return Int((Double(clamped) / Double(RoutineSchedule.offsetStep)).rounded()) * RoutineSchedule.offsetStep
    }

    // MARK: Week reflection

    /// Empty without a record; reading never inserts.
    func reflection(weekStart: PlanDay) -> WeekReflection {
        (try? loadReflection(weekStart: weekStart)) ?? WeekReflection()
    }

    func loadReflection(weekStart: PlanDay) throws -> WeekReflection {
        _ = revision
        return try reflectionRecord(weekStart)?.value ?? WeekReflection()
    }

    /// A failed lookup must never be treated as permission to insert.
    @discardableResult
    func saveReflection(_ value: WeekReflection, weekStart: PlanDay, at date: Date) -> Bool {
        let existing: WeekReflectionRecord?
        do {
            existing = try reflectionRecord(weekStart)
        } catch {
            return false
        }
        guard (existing?.value ?? WeekReflection()) != value else { return true }
        let record = existing ?? WeekReflectionRecord(weekStart: weekStart, updatedAt: date)
        let previous = record.value
        let previousDate = record.updatedAt
        let appointments = record.plannedAppointments
        let habits = record.plannedHabits
        if existing == nil { context.insert(record) }
        record.apply(value)
        record.updatedAt = date
        do {
            try commitReflection(context)
            revision += 1
            return true
        } catch {
            // The context is shared. Restore only this write, including the two independent legacy flags.
            if existing == nil {
                context.delete(record)
            } else {
                record.apply(previous)
                record.plannedAppointments = appointments
                record.plannedHabits = habits
                record.updatedAt = previousDate
            }
            return false
        }
    }

    private func reflectionRecord(_ weekStart: PlanDay) throws -> WeekReflectionRecord? {
        let key = weekStart.dayKey
        return try fetchReflection(context, FetchDescriptor<WeekReflectionRecord>(predicate: #Predicate { $0.weekKey == key }))
    }

    // MARK: Focus

    /// The marks of a day, by order.
    func focusMarks(on day: PlanDay) -> [FocusMark] {
        _ = revision
        return focusRecords(on: day).sorted { ($0.order, $0.createdAt) < ($1.order, $1.createdAt) }.map(\.value)
    }

    /// `false` at three marks or when the task is already marked that day.
    @discardableResult
    func addFocus(_ task: TaskItem, on day: PlanDay) -> Bool {
        let existing = focusRecords(on: day)
        guard existing.count < FocusRules.maximumMarks, !existing.contains(where: { $0.taskKey == task.id.key }) else { return false }
        let order = (existing.map(\.order).max() ?? -1) + 1
        context.insert(FocusMarkRecord(taskKey: task.id.key, title: task.title, day: day, order: order, createdAt: now()))
        save()
        return true
    }

    func removeFocus(taskKey: String, on day: PlanDay) {
        focusRecords(on: day).filter { $0.taskKey == taskKey }.forEach { context.delete($0) }
        save()
    }

    func setFocusDone(taskKey: String, on day: PlanDay, at date: Date?) {
        let matches = focusRecords(on: day).filter { $0.taskKey == taskKey && $0.doneAt != date }
        guard !matches.isEmpty else { return }
        matches.forEach { $0.doneAt = date }
        save()
    }

    func updateFocusTitle(taskKey: String, on day: PlanDay, title: String) {
        let matches = focusRecords(on: day).filter { $0.taskKey == taskKey && $0.title != title }
        guard !matches.isEmpty else { return }
        matches.forEach { $0.title = title }
        save()
    }

    private func focusRecords(on day: PlanDay) -> [FocusMarkRecord] {
        let (year, month, dayNumber) = (day.year, day.month, day.day)
        let descriptor = FetchDescriptor<FocusMarkRecord>(predicate: #Predicate { $0.year == year && $0.month == month && $0.day == dayNumber })
        return (try? context.fetch(descriptor)) ?? []
    }

    private func itemRecords() -> [EveningChecklistItemRecord] {
        (try? context.fetch(FetchDescriptor<EveningChecklistItemRecord>())) ?? []
    }

    private func itemRecord(_ id: UUID) -> EveningChecklistItemRecord? {
        itemRecords().first { $0.id == id }
    }

    /// The records were replaced behind the store (a restore): views and observers that follow `revision` read them again.
    func noteExternalChange() {
        revision += 1
    }

    private func save() {
        try? context.save()
        revision += 1
    }
}
