import Foundation

/// Re-encode validated values. Raw store payloads can contain device-only references or unknown fields.
struct DecisionBackup: Codable, Equatable {
    static let modelName = "DecisionRecord"
    var version = 1
    let card: DecisionCard

    init(_ source: DecisionCard) {
        if case .remindersList = source.links.project {
            card = source.replacingProject(nil)
        } else {
            card = source
        }
    }

    enum Failure: Error, Equatable {
        case invalid
        case newerVersion(Int)
    }

    func validated() throws -> DecisionCard {
        if version > 1 { throw Failure.newerVersion(version) }
        guard version == 1, card.isValid, card == Self(card).card else { throw Failure.invalid }
        return card
    }

    /// A remote review of the same forecast must not erase the originating device's local link.
    func retainingLocalLink(from existing: DecisionCard?) -> DecisionCard {
        guard var existing, case .remindersList = existing.links.project else { return card }
        existing.review = card.review
        return DecisionBackup(existing).card == card ? existing : card
    }
}

/// Absence of the whole group preserves local data. An explicit empty collection clears it.
struct DecisionArchive: Codable, Equatable {
    var decisionsModuleEnabled: Bool
    var records: [DecisionBackup]

    func validatedCards() throws -> [DecisionCard] {
        let cards = try records.map { try $0.validated() }
        guard Set(cards.map(\.id)).count == cards.count else { throw DecisionBackup.Failure.invalid }
        return cards
    }
}
