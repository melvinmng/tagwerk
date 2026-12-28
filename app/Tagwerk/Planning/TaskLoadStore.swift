import Foundation
import SwiftData
import TagwerkCore

/// A stored rating of one task: the level, who set it and when.
struct StoredTaskLoad: Equatable, Sendable {
    var level: CognitiveLoad
    /// `.manual` or `.ai`; a derived value is never stored.
    var source: CognitiveLoadSource
    var updatedAt: Date
}

/// Reads and writes the local ratings of the cognitive load (`TaskLoadRecord`). All access to the records goes through here.
///
/// Rules (design §4.3, §10.2): a manual rating replaces an AI estimate; an AI estimate never replaces a manual rating; "no
/// rating" deletes the record.
@MainActor
final class TaskLoadStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    /// The stored rating of a task. A record with a level or source this version does not know (written by a newer version)
    /// counts as "not rated".
    func stored(for id: TaskID) -> StoredTaskLoad? {
        record(for: id).flatMap(Self.value)
    }

    /// Flexible tasks and fixed blocks share the ratings of the same request.
    func stored(for ids: Set<TaskID>) -> [TaskID: StoredTaskLoad] {
        guard let first = ids.first else { return [:] }
        if ids.count == 1 { return stored(for: first).map { [first: $0] } ?? [:] }
        let keys = ids.map(\.key)
        let descriptor = FetchDescriptor<TaskLoadRecord>(predicate: #Predicate { keys.contains($0.taskKey) })
        guard let records = try? context.fetch(descriptor) else { return all().filter { ids.contains($0.key) } }
        return ratings(in: records)
    }

    /// Every stored rating by task.
    func all() -> [TaskID: StoredTaskLoad] {
        ratings(in: allRecords())
    }

    private func ratings(in records: [TaskLoadRecord]) -> [TaskID: StoredTaskLoad] {
        var result: [TaskID: StoredTaskLoad] = [:]
        for record in records {
            if let id = TaskID(key: record.taskKey), let value = Self.value(of: record) { result[id] = value }
        }
        return result
    }

    /// Sets the rating the person chose; `nil` removes the rating ("Keine Angabe"). Replaces an AI estimate.
    func setManual(_ level: CognitiveLoad?, for id: TaskID, at date: Date = .now) {
        let existing = record(for: id)
        switch (level, existing) {
        case (nil, let record?):
            context.delete(record)
        case (let level?, let record?):
            record.levelRaw = level.rawValue
            record.sourceRaw = CognitiveLoadSource.manual.rawValue
            record.updatedAt = date
        case (let level?, nil):
            context.insert(TaskLoadRecord(taskKey: id.key, level: level, source: .manual, updatedAt: date))
        case (nil, nil):
            return
        }
        save()
    }

    /// Stores an AI estimate. Returns `false` and changes nothing when the person already rated the task.
    @discardableResult
    func setEstimate(_ level: CognitiveLoad, for id: TaskID, at date: Date = .now) -> Bool {
        if let existing = record(for: id) {
            guard existing.sourceRaw != CognitiveLoadSource.manual.rawValue else { return false }
            existing.levelRaw = level.rawValue
            existing.sourceRaw = CognitiveLoadSource.ai.rawValue
            existing.updatedAt = date
        } else {
            context.insert(TaskLoadRecord(taskKey: id.key, level: level, source: .ai, updatedAt: date))
        }
        save()
        return true
    }

    /// Removes the ratings of tasks that are no longer open (completed, deleted, closed) and returns what was removed, so a
    /// caller can put it back when the completion is undone.
    @discardableResult
    func prune(keeping openTaskIDs: Set<TaskID>) -> [TaskID: StoredTaskLoad] {
        var removed: [TaskID: StoredTaskLoad] = [:]
        var changed = false
        for record in allRecords() {
            let id = TaskID(key: record.taskKey)
            guard !(id.map(openTaskIDs.contains) ?? false) else { continue }
            if let id, let value = Self.value(of: record) { removed[id] = value }
            context.delete(record)
            changed = true
        }
        if changed { save() }
        return removed
    }

    /// Puts a pruned rating back as it was, unless the task got a rating in the meantime.
    func restore(_ value: StoredTaskLoad, for id: TaskID) {
        guard record(for: id) == nil else { return }
        context.insert(TaskLoadRecord(taskKey: id.key, level: value.level, source: value.source, updatedAt: value.updatedAt))
        save()
    }

    // MARK: Private

    private static func value(of record: TaskLoadRecord) -> StoredTaskLoad? {
        guard let level = CognitiveLoad(rawValue: record.levelRaw),
              let source = CognitiveLoadSource(rawValue: record.sourceRaw), source != .derived else { return nil }
        return StoredTaskLoad(level: level, source: source, updatedAt: record.updatedAt)
    }

    private func record(for id: TaskID) -> TaskLoadRecord? {
        let key = id.key
        var descriptor = FetchDescriptor<TaskLoadRecord>(predicate: #Predicate { $0.taskKey == key })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func allRecords() -> [TaskLoadRecord] {
        (try? context.fetch(FetchDescriptor<TaskLoadRecord>())) ?? []
    }

    private func save() {
        try? context.save()
    }
}
