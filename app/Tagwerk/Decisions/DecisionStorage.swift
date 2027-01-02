import Foundation
import SwiftData

/// Internal transfer path for encrypted archives and the private snapshot. It never grants a UI session.
/// Keep the original links and device settings in memory for rollback, outside the portable representation.
@MainActor
struct DecisionStorage {
    private let cards: [UUID: DecisionCard]
    private let enabled: Bool
    private let protected: Bool
    private let reminders: Bool

    init(context: ModelContext, settings: AppSettings) throws {
        // DecisionStore commits in short-lived contexts. Read committed values without a stale identity map.
        let pending = context.insertedModelsArray.contains { $0 is DecisionRecord }
            || context.changedModelsArray.contains { $0 is DecisionRecord }
            || context.deletedModelsArray.contains { $0 is DecisionRecord }
        let reader = pending ? context : ModelContext(context.container)
        var values: [UUID: DecisionCard] = [:]
        for record in try reader.fetch(FetchDescriptor<DecisionRecord>()) {
            guard values[record.id] == nil else { throw DecisionStoreError.conflict }
            values[record.id] = try record.card()
        }
        cards = values
        enabled = settings.decisionsModuleEnabled
        protected = settings.decisionLockEnabled
        reminders = settings.decisionReviewNotifications
    }

    var archive: DecisionArchive {
        DecisionArchive(decisionsModuleEnabled: enabled,
                        records: cards.values.sorted { $0.id.uuidString < $1.id.uuidString }.map(DecisionBackup.init))
    }

    /// Stage only changed rows in the caller's transaction. Validate the entire set before changing anything.
    func replace(with records: [DecisionBackup], in context: ModelContext) throws {
        let incoming = records.map { $0.retainingLocalLink(from: cards[$0.card.id]) }
        try stage(incoming, in: context)
    }

    func recover(in context: ModelContext, settings: AppSettings) throws {
        try stage(Array(cards.values), in: context)
        settings.decisionsModuleEnabled = enabled
        settings.decisionLockEnabled = protected
        settings.decisionReviewNotifications = reminders
        try context.save()
    }

    private func stage(_ incoming: [DecisionCard], in context: ModelContext) throws {
        let staged = try DecisionRecord.validatedRecords(for: incoming)
        var existing: [UUID: DecisionRecord] = [:]
        for record in try context.fetch(FetchDescriptor<DecisionRecord>()) {
            guard existing[record.id] == nil else { throw DecisionStoreError.conflict }
            existing[record.id] = record
        }
        for (card, record) in zip(incoming, staged) {
            if let current = existing.removeValue(forKey: card.id) {
                if try current.card() != card { try current.replace(with: card) }
            } else {
                context.insert(record)
            }
        }
        for record in existing.values { context.delete(record) }
    }
}
