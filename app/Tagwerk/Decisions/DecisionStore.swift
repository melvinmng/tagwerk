import Foundation
import SwiftData
import TagwerkCore

enum DecisionStoreError: Error, Equatable {
    case unavailable, invalid, conflict, unsupportedVersion
}

/// Short-lived contexts isolate failed saves from unrelated pending edits in the app's main context.
@MainActor
final class DecisionStore {
    private let container: ModelContainer
    private let lock: DecisionLock
    /// Invalidate projections only after a successful local commit.
    var onChange: (@MainActor () -> Void)?

    init(container: ModelContainer, lock: DecisionLock) {
        self.container = container
        self.lock = lock
    }

    func cards() throws -> [DecisionCard] {
        guard lock.canRead else { throw DecisionStoreError.unavailable }
        let context = ModelContext(container)
        let records = try context.fetch(FetchDescriptor<DecisionRecord>())
        return try records.map { try $0.card() }.sorted { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) }
    }

    /// Revalidate a selection after a sync without loading unrelated cards.
    func isCurrent(_ card: DecisionCard) throws -> Bool {
        guard lock.canRead else { throw DecisionStoreError.unavailable }
        let context = ModelContext(container)
        return try record(id: card.id, in: context)?.card() == card
    }

    /// Only neutral metadata may leave the store for future reminder scheduling.
    func pendingReviews() throws -> [DecisionReviewDate] {
        guard lock.moduleEnabled else { return [] }
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<DecisionRecord>(predicate: #Predicate { $0.pendingDayKey != nil })
        descriptor.propertiesToFetch = [\.id, \.formatVersion, \.pendingDayKey]
        return try context.fetch(descriptor).map { record in
            guard record.formatVersion == 1 else { throw DecisionStoreError.unsupportedVersion }
            guard let key = record.pendingDayKey, let day = PlanDay(dayKey: key), DecisionReviewDate.isValid(day)
            else { throw DecisionStoreError.invalid }
            return DecisionReviewDate(id: record.id, day: day)
        }.sorted()
    }

    func create(_ card: DecisionCard) throws {
        guard lock.canRead else { throw DecisionStoreError.unavailable }
        guard card.review == nil else { throw DecisionStoreError.invalid }
        let context = ModelContext(container)
        guard try record(id: card.id, in: context) == nil else { throw DecisionStoreError.conflict }
        context.insert(try DecisionRecord(card: card))
        try context.save()
        onChange?()
    }

    func complete(_ original: DecisionCard, with review: DecisionReview) throws {
        guard review.isValid, original.review == nil else { throw DecisionStoreError.invalid }
        try update(original) { record, _ in
            var card = original
            card.review = review
            try record.replace(with: card)
        }
    }

    func delete(_ original: DecisionCard) throws {
        try update(original) { record, context in context.delete(record) }
    }

    private func update(_ original: DecisionCard, change: (DecisionRecord, ModelContext) throws -> Void) throws {
        guard lock.canRead else { throw DecisionStoreError.unavailable }
        let context = ModelContext(container)
        guard let record = try record(id: original.id, in: context), try record.card() == original else {
            throw DecisionStoreError.conflict
        }
        try change(record, context)
        try context.save()
        onChange?()
    }

    private func record(id: UUID, in context: ModelContext) throws -> DecisionRecord? {
        try context.fetch(FetchDescriptor<DecisionRecord>(predicate: #Predicate { $0.id == id })).first
    }
}
