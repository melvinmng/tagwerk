import Foundation
import SwiftData
import TagwerkCore

/// A new table in the local schema. The version belongs to the payload, independent of store migration.
@Model
final class DecisionRecord {
    @Attribute(.unique) var id: UUID
    var formatVersion: Int = 1
    var payload: Data
    /// The local scheduler can read pending dates without fetching the private payload.
    var pendingDayKey: String?

    init(card: DecisionCard) throws {
        guard card.isValid else { throw DecisionStoreError.invalid }
        id = card.id
        pendingDayKey = card.pendingReview?.day.dayKey
        payload = try JSONEncoder().encode(card)
    }

    /// Stage a complete set off-context before an import. Never let a duplicate trigger a SwiftData upsert.
    static func validatedRecords(for cards: [DecisionCard]) throws -> [DecisionRecord] {
        guard Set(cards.map(\.id)).count == cards.count else { throw DecisionStoreError.conflict }
        return try cards.map { try DecisionRecord(card: $0) }
    }

    func replace(with card: DecisionCard) throws {
        guard formatVersion == 1 else { throw DecisionStoreError.unsupportedVersion }
        guard card.id == id, card.isValid else { throw DecisionStoreError.invalid }
        payload = try JSONEncoder().encode(card)
        pendingDayKey = card.pendingReview?.day.dayKey
    }

    func card() throws -> DecisionCard {
        guard formatVersion == 1 else { throw DecisionStoreError.unsupportedVersion }
        let card = try JSONDecoder().decode(DecisionCard.self, from: payload)
        guard id == card.id, card.isValid, pendingDayKey == card.pendingReview?.day.dayKey else { throw DecisionStoreError.invalid }
        return card
    }

    /// Referential integrity must also hold while locked. Decode no question, prediction or review.
    func linkedLocalTaskID() throws -> UUID? {
        struct Reference: Decodable {
            let id: UUID
            let links: DecisionLinks
        }
        guard formatVersion == 1, let reference = try? JSONDecoder().decode(Reference.self, from: payload),
              reference.id == id, reference.links.isValid else { throw DecisionStoreError.invalid }
        return reference.links.localTaskID
    }
}
