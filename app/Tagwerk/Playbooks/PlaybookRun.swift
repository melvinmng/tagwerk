import Foundation
import TagwerkCore

/// Only the navigation link belongs to the playbook. All task data stays in the encrypted journal.
struct PlaybookRun: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let templateID: UUID
    let target: PlanDay
    let confirmedAt: Date
}

struct PlaybookDestination: Equatable {
    let target: ConfirmedTaskBatch.Target
    let name: String
    let sourceAccountID: String?
}

extension PlaybookPreviewStep {
    func resolvedTask(destination: PlaybookDestination?, calendar: Calendar) throws -> ConfirmedTaskBatch.Step {
        guard destination != nil || step.source == .local else { throw TaskBatchError.unavailable(id) }
        let value = task(target: destination?.target ?? .local, sourceAccountID: destination?.sourceAccountID)
        guard value.isValid(calendar: calendar) else { throw TaskBatchError.invalidStep(id) }
        return value
    }

    func task(target: ConfirmedTaskBatch.Target, sourceAccountID: String? = nil) -> ConfirmedTaskBatch.Step {
        ConfirmedTaskBatch.Step(id: id, target: target, title: step.title, notes: step.note,
                                checklist: step.checklist, due: DueDate(year: due.year, month: due.month, day: due.day),
                                estimateMinutes: step.estimateMinutes, priority: step.priority, load: step.load,
                                sourceAccountID: sourceAccountID)
    }
}

/// Freeze the displayed destinations and payload before asking for approval.
struct PlaybookReview: Identifiable {
    var id: UUID { batch.id }
    let templateID: UUID
    let target: PlanDay
    let batch: ConfirmedTaskBatch
    let names: [UUID: String]
    let previous: Set<UUID>

    init(template: PlaybookTemplate, target: PlanDay, calendar: Calendar, excluded: Set<UUID>,
         destinations: [UUID: PlaybookDestination], previous: Set<UUID>) throws {
        self.templateID = template.id
        self.target = target
        self.previous = previous
        let rows = try template.preview(target: target, calendar: calendar).filter { !excluded.contains($0.id) }
        guard !rows.isEmpty else { throw TaskBatchError.invalidSelection }
        let steps = try rows.map { try $0.resolvedTask(destination: destinations[$0.id], calendar: calendar) }
        batch = ConfirmedTaskBatch(id: UUID(), steps: steps)
        names = destinations.filter { !excluded.contains($0.key) }.mapValues(\.name)
    }

    var external: Set<UUID> { Set(batch.steps.filter { $0.target != .local }.map(\.id)) }
}

@MainActor
struct PlaybookHistory {
    let directory: URL

    func runs() throws -> [PlaybookRun] {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile { return [] }
        return try files.filter { $0.pathExtension == "run" }.map { file in
            let run = try JSONDecoder().decode(PlaybookRun.self, from: Data(contentsOf: file))
            guard file.deletingPathExtension().lastPathComponent == run.id.uuidString else {
                throw TaskBatchError.mismatchedRecord
            }
            return run
        }.sorted { $0.confirmedAt > $1.confirmedAt }
    }

    func previous(templateID: UUID, target: PlanDay) throws -> [PlaybookRun] {
        try runs().filter { $0.templateID == templateID && $0.target == target }
    }

    /// Check other windows synchronously. A missing receipt is never evidence that a write failed.
    /// Save a pending approval first, then its link, before allowing the service to start any task.
    func confirm(_ review: PlaybookReview, released: Set<UUID>, at date: Date,
                 journal: any TaskBatchJournal) throws -> TaskBatchRecord {
        guard released == review.external else { throw TaskBatchError.invalidSelection }
        let existing = try previous(templateID: review.templateID, target: review.target)
        guard Set(existing.map(\.id)) == review.previous else { throw TaskBatchError.mismatchedRecord }
        for run in existing {
            guard let saved = try journal.load(run.id), saved.batch.id == run.id, saved.isConsistent,
                  saved.undoInProgress.isEmpty, !saved.outcomes.values.contains(.unconfirmed)
            else { throw TaskBatchError.unsafeRetry }
        }

        let link = PlaybookRun(id: review.id, templateID: review.templateID, target: review.target, confirmedAt: date)
        var folder = directory
        #if canImport(Darwin)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        #else
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #endif
        let record = TaskBatchRecord(batch: review.batch,
                                     outcomes: Dictionary(uniqueKeysWithValues: review.batch.steps.map { ($0.id, .pending) }))
        try journal.replace(record, expecting: nil)
        let file = folder.appendingPathComponent(link.id.uuidString + ".run")
        try JSONEncoder().encode(link).write(to: file, options: [.atomic, .completeFileProtection])
        return record
    }
}

extension TaskBatchRecord {
    var playbookCreatedCount: Int {
        outcomes.values.filter { result in
            switch result {
            case .created, .jiraCreated: true
            default: false
            }
        }.count
    }

    /// Local inserts must stay together. Pending external tasks are separately selectable only
    /// after a successful local commit, or alongside the entire local group.
    var playbookLocalGroup: Set<UUID> {
        let eligible = pendingIDs.union(retryableIDs)
        return Set(batch.steps.filter { $0.target == .local && eligible.contains($0.id) }.map(\.id))
    }

    var playbookSendableIDs: Set<UUID> {
        let eligible = pendingIDs.union(retryableIDs)
        return Set(batch.steps.filter { $0.hasAccountBinding && eligible.contains($0.id) }.map(\.id))
    }

    func canContinuePlaybook(with selected: Set<UUID>) -> Bool {
        !selected.isEmpty && selected.isSubset(of: playbookSendableIDs)
            && playbookLocalGroup.isSubset(of: selected)
    }

    func playbookMatches(for step: ConfirmedTaskBatch.Step, among items: [TaskItem]) -> [TaskItem] {
        guard step.hasAccountBinding, step.target != .local, batch.steps.contains(step) else { return [] }
        let known = Set(outcomes.values.compactMap { outcome -> TaskID? in
            if case .created(let id, _, _) = outcome { return id }
            return nil
        })
        return items.filter { item in
            guard item.id.source == step.target.source, item.container.id == step.draft.containerID,
                  item.title == step.title, !known.contains(item.id) else { return false }
            switch outcomes[step.id] {
            case .unconfirmed: return true
            case .jiraCreated(let key):
                return item.jiraKey == key || item.id.rawValue.split(separator: ":").last.map(String.init) == key
            default: return false
            }
        }
    }
}
