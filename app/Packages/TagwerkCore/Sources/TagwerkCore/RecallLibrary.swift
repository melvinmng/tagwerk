import Foundation

public enum RecallLibraryError: Error, Equatable, Sendable {
    case invalidLearningData
    case emptyName
    case emptySide
    case invalidPage
    case duplicateDeck(UUID)
    case duplicateCard(UUID)
    case missingDeck(UUID)
    case missingCard(UUID)
    case duplicateReview(UUID)
    case outOfOrderReview(UUID)
}

public struct RecallDeck: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let folderID: UUID?
    public let importBatchID: UUID?
}

public struct RecallSource: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case note, book
    }

    public let kind: Kind
    public let id: UUID
    public let page: Int?

    public init(kind: Kind, id: UUID, page: Int? = nil) throws {
        if let page, page < 1 { throw RecallLibraryError.invalidPage }
        self.kind = kind
        self.id = id
        self.page = page
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(kind: fields.decode(Kind.self, forKey: .kind),
                      id: RecallExchange.identifier(fields.decode(String.self, forKey: .id)),
                      page: fields.decodeIfPresent(RecallInteger.self, forKey: .page)?.value)
    }
}

public struct RecallReview: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let day: PlanDay
    public let rating: RecallRating
    public let reviewedAtMilliseconds: Int?
    public let durationMilliseconds: Int?
    public var requiresLearningVersion: Bool {
        rating == .good || reviewedAtMilliseconds != nil || durationMilliseconds != nil
    }

    public init(id: UUID = UUID(), day: PlanDay, rating: RecallRating,
                reviewedAtMilliseconds: Int? = nil, durationMilliseconds: Int? = nil) {
        self.id = id
        self.day = day
        self.rating = rating
        self.reviewedAtMilliseconds = reviewedAtMilliseconds
        self.durationMilliseconds = durationMilliseconds
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: RecallExchange.identifier(fields.decode(String.self, forKey: .id)),
                      day: fields.decode(RecallDay.self, forKey: .day).value,
                      rating: fields.decode(RecallRating.self, forKey: .rating),
                      reviewedAtMilliseconds: fields.decodeIfPresent(RecallInteger.self, forKey: .reviewedAtMilliseconds)?.value,
                      durationMilliseconds: fields.decodeIfPresent(RecallInteger.self, forKey: .durationMilliseconds)?.value)
    }
}

public struct RecallCard: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let deckID: UUID
    public let front: String
    public let back: String
    public let source: RecallSource?
    public let learning: RecallLearning?
    public var fsrsState: FSRS6.State? { schedule?.fsrsState }
    public var retention: Double { Double(learning?.retentionPercent ?? 90) / 100 }
    public var suspended: Bool { learning?.suspended == true }
    public fileprivate(set) var reviews: [RecallReview] = []
    public fileprivate(set) var schedule: RecallSchedule?

    public func isDue(on day: PlanDay) -> Bool {
        !suspended && (schedule?.isDue(on: day) ?? true)
    }
}

/// User content only. Insertion order is stable, including for unseen cards and empty decks.
public struct RecallLibrary: Equatable, Sendable {
    public private(set) var decks: [RecallDeck] = []
    public private(set) var cards: [RecallCard] = []
    private var deckIDs: Set<UUID> = []
    private var cardIndices: [UUID: Int] = [:]
    private var reviewIDs: Set<UUID> = []

    public init() {}

    @discardableResult
    public mutating func addDeck(id: UUID = UUID(), name: String, folderID: UUID? = nil,
                                 importBatchID: UUID? = nil) throws -> UUID {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RecallLibraryError.emptyName
        }
        guard deckIDs.insert(id).inserted else { throw RecallLibraryError.duplicateDeck(id) }
        decks.append(RecallDeck(id: id, name: name, folderID: folderID, importBatchID: importBatchID))
        return id
    }

    @discardableResult
    public mutating func addCard(id: UUID = UUID(), deckID: UUID, front: String, back: String,
                                 source: RecallSource? = nil, learning: RecallLearning? = nil) throws -> UUID {
        guard deckIDs.contains(deckID) else { throw RecallLibraryError.missingDeck(deckID) }
        guard cardIndices[id] == nil else { throw RecallLibraryError.duplicateCard(id) }
        guard !front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RecallLibraryError.emptySide
        }
        try learning?.validate(front: front, back: back, source: source)
        cardIndices[id] = cards.count
        cards.append(RecallCard(id: id, deckID: deckID, front: front, back: back, source: source, learning: learning))
        return id
    }

    public func card(id: UUID) -> RecallCard? {
        cardIndices[id].map { cards[$0] }
    }

    public func dueCards(on day: PlanDay, deckID: UUID? = nil) -> [RecallCard] {
        cards.filter { (deckID == nil || $0.deckID == deckID) && $0.isDue(on: day) }
    }

    /// Keep the same event ID for retries. Each deliberate same-day review gets a new ID.
    @discardableResult
    public mutating func review(cardID: UUID, event: RecallReview) throws -> RecallSchedule {
        guard let index = cardIndices[cardID] else { throw RecallLibraryError.missingCard(cardID) }
        guard !reviewIDs.contains(event.id) else { throw RecallLibraryError.duplicateReview(event.id) }
        let previous = cards[index].schedule
        if let previous, event.day < previous.lastReviewDay {
            throw RecallLibraryError.outOfOrderReview(event.id)
        }
        guard (event.durationMilliseconds ?? 0) >= 0 else { throw RecallLibraryError.invalidLearningData }
        let schedule: RecallSchedule
        if cards[index].learning?.scheduler == .fsrs6 {
            schedule = try RecallSchedule.fsrs(event.rating, on: event.day, previous: previous,
                                               retention: cards[index].retention)
        } else {
            schedule = try RecallSchedule.review(event.rating, on: event.day, previous: previous)
        }
        cards[index].reviews.append(event)
        cards[index].schedule = schedule
        reviewIDs.insert(event.id)
        return schedule
    }
}
