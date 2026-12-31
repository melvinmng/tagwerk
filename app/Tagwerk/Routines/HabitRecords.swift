import Foundation
import SwiftData
import TagwerkCore

/// A habit (phase 7 design §5.1). Every attribute has a default value so a later schema change stays additive.
@Model
final class HabitRecord {
    var id: UUID = UUID()
    var name: String = ""
    var symbol: String = "checkmark.circle"
    var order: Int = 0
    /// Raw value of `HabitSource`.
    var source: String = "manual"
    var daysPerWeek: Int = 7
    var daylightMinutes: Int = 20
    var startYear: Int = 1970
    var startMonth: Int = 1
    var startDay: Int = 1
    /// "YYYY-MM-DD" while the habit is paused.
    var pausedSinceKey: String? = nil
    /// JSON of `[HabitPause]`, the closed pauses.
    var pausesData: Data? = nil
    var createdAt: Date = Date.now

    init(_ habit: Habit, createdAt: Date) {
        self.id = habit.id
        self.createdAt = createdAt
        apply(habit)
    }

    func apply(_ habit: Habit) {
        name = habit.name
        symbol = habit.symbol
        order = habit.order
        source = habit.source.rawValue
        daysPerWeek = habit.daysPerWeek
        daylightMinutes = habit.daylightMinutes
        startYear = habit.start.year
        startMonth = habit.start.month
        startDay = habit.start.day
        pausedSinceKey = habit.pausedSince?.dayKey
        pausesData = habit.pauses.isEmpty ? nil : try? JSONEncoder().encode(habit.pauses)
    }

    var value: Habit {
        let pauses = pausesData.flatMap { try? JSONDecoder().decode([HabitPause].self, from: $0) } ?? []
        return Habit(id: id, name: name, symbol: symbol, order: order, source: HabitSource(rawValue: source) ?? .manual,
                     daysPerWeek: min(7, max(1, daysPerWeek)), daylightMinutes: daylightMinutes,
                     start: PlanDay(year: startYear, month: startMonth, day: startDay),
                     pausedSince: pausedSinceKey.flatMap { PlanDay(dayKey: $0) }, pauses: pauses)
    }
}

/// A manual check of a habit on one day. Automatic fulfilment is calculated and never stored.
@Model
final class HabitCheckRecord {
    var habitID: UUID = UUID()
    var year: Int = 1970
    var month: Int = 1
    var day: Int = 1
    var checkedAt: Date = Date.now

    init(habitID: UUID, day: PlanDay, checkedAt: Date) {
        self.habitID = habitID
        self.year = day.year
        self.month = day.month
        self.day = day.day
        self.checkedAt = checkedAt
    }

    var planDay: PlanDay { PlanDay(year: year, month: month, day: day) }
}

/// Reads and writes habits and their manual checks. Nothing here leaves the device.
@MainActor
final class HabitStore {
    private let context: ModelContext
    private let now: () -> Date

    init(context: ModelContext, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.now = now
    }

    /// All habits, paused ones included, by order.
    func habits() -> [Habit] {
        records().sorted { ($0.order, $0.createdAt) < ($1.order, $1.createdAt) }.map(\.value)
    }

    /// Inserts or updates by id; the name is trimmed and cut to `HabitRules.nameLimit` characters.
    /// With an original, update only the same unchanged record. Reordering is independent of form edits.
    @discardableResult
    func save(_ habit: Habit, replacing original: Habit? = nil) -> Bool {
        var habit = habit
        habit.name = String(habit.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(HabitRules.nameLimit))
        habit.daysPerWeek = min(7, max(1, habit.daysPerWeek))
        let record = record(habit.id)
        if var original {
            guard let current = record?.value else { return false }
            original.order = current.order
            guard original == current else { return false }
            habit.order = current.order
        }
        if let record {
            record.apply(habit)
        } else {
            context.insert(HabitRecord(habit, createdAt: now()))
        }
        try? context.save()
        return true
    }

    /// Removes the habit and its manual checks.
    func delete(_ id: UUID, undo: UndoCenter? = nil, onRestore: @escaping @MainActor () -> Void = {}) {
        guard let original = record(id) else { return }
        let habit = original.value
        let date = original.createdAt
        let checkDescriptor = FetchDescriptor<HabitCheckRecord>(predicate: #Predicate { $0.habitID == id })
        guard let checks = try? context.fetch(checkDescriptor) else { return }
        let history = checks.map { ($0.planDay, $0.checkedAt) }
        for check in checks { context.delete(check) }
        context.delete(original)
        do { try context.save() } catch { return }
        undo?.showDeletion(habit.name) { [self] in
            guard record(id) == nil else { return }
            context.insert(HabitRecord(habit, createdAt: date))
            for (day, checkedAt) in history {
                context.insert(HabitCheckRecord(habitID: id, day: day, checkedAt: checkedAt))
            }
            try? context.save()
            onRestore()
        }
    }

    func reorder(_ ids: [UUID]) {
        let byID = Dictionary(records().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, id) in ids.enumerated() { byID[id]?.order = index }
        try? context.save()
    }

    /// Pausing starts an open pause today; resuming closes it at yesterday (a pause of zero days is dropped).
    func setPaused(_ id: UUID, _ paused: Bool, today: PlanDay, calendar: Calendar = .tagwerk) {
        guard let record = record(id) else { return }
        var habit = record.value
        if paused {
            guard habit.pausedSince == nil else { return }
            habit.pausedSince = today
        } else if let since = habit.pausedSince {
            let yesterday = today.adding(days: -1, calendar: calendar)
            if since <= yesterday { habit.pauses.append(HabitPause(from: since, to: yesterday)) }
            habit.pausedSince = nil
        }
        record.apply(habit)
        try? context.save()
    }

    /// The days with a manual check inside `range`, per habit.
    func checks(in range: ClosedRange<PlanDay>) -> [UUID: Set<PlanDay>] {
        let lowerYear = range.lowerBound.year
        let upperYear = range.upperBound.year
        let descriptor = FetchDescriptor<HabitCheckRecord>(predicate: #Predicate { $0.year >= lowerYear && $0.year <= upperYear })
        var result: [UUID: Set<PlanDay>] = [:]
        for check in (try? context.fetch(descriptor)) ?? [] where range.contains(check.planDay) {
            result[check.habitID, default: []].insert(check.planDay)
        }
        return result
    }

    /// Sets or removes the manual check; `false` when nothing changed.
    @discardableResult
    func setCheck(_ id: UUID, on day: PlanDay, checked: Bool, at date: Date) -> Bool {
        let y = day.year, m = day.month, d = day.day
        let descriptor = FetchDescriptor<HabitCheckRecord>(predicate: #Predicate {
            $0.habitID == id && $0.year == y && $0.month == m && $0.day == d
        })
        let existing = (try? context.fetch(descriptor)) ?? []
        if checked {
            guard existing.isEmpty else { return false }
            context.insert(HabitCheckRecord(habitID: id, day: day, checkedAt: date))
        } else {
            guard !existing.isEmpty else { return false }
            existing.forEach { context.delete($0) }
        }
        try? context.save()
        return true
    }

    private func records() -> [HabitRecord] {
        (try? context.fetch(FetchDescriptor<HabitRecord>())) ?? []
    }

    private func record(_ id: UUID) -> HabitRecord? {
        var descriptor = FetchDescriptor<HabitRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }
}
