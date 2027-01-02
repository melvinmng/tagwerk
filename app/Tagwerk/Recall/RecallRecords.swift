import Foundation
import SwiftData
import TagwerkCore

@Model
final class RecallDeckRecord {
    var id: UUID = UUID()
    var version: Int = 1
    var position: Int = 0
    var name: String = ""
    var folderID: UUID? = nil
    var importBatchID: UUID? = nil

    init(_ value: RecallDeckBackup) {
        id = value.id
        version = value.version
        position = value.position
        name = value.name
        folderID = value.folderID
        importBatchID = value.importBatchID
    }
}

@Model
final class RecallCardRecord {
    var id: UUID = UUID()
    var version: Int = 1
    var position: Int = 0
    var deckID: UUID = UUID()
    /// Source, sides and ordered reviews form one conflict unit.
    var content: Data = Data()

    init(_ value: RecallCardBackup) {
        id = value.id
        version = value.version
        position = value.position
        deckID = value.deckID
        content = value.content
    }
}

struct RecallDeckBackup: BackupEntity, Sendable {
    static let modelName = "RecallDeckRecord"
    let id: UUID
    let version: Int
    let position: Int
    var name: String
    let folderID: UUID?
    let importBatchID: UUID?

    init(_ record: RecallDeckRecord) {
        id = record.id
        version = record.version
        position = record.position
        name = record.name
        folderID = record.folderID
        importBatchID = record.importBatchID
    }

    init(id: UUID, position: Int, name: String, folderID: UUID? = nil, importBatchID: UUID? = nil) {
        self.id = id
        version = folderID == nil && importBatchID == nil ? 1 : 2
        self.position = position
        self.name = name
        self.folderID = folderID
        self.importBatchID = importBatchID
    }

    func makeRecord() -> RecallDeckRecord { RecallDeckRecord(self) }
}

struct RecallCardBackup: BackupEntity, Sendable {
    static let modelName = "RecallCardRecord"
    let id: UUID
    let version: Int
    let position: Int
    let deckID: UUID
    let content: Data

    struct Content: Codable {
        let front: String
        let back: String
        let source: RecallSource?
        let reviews: [RecallReview]
        var learning: RecallLearning? = nil
    }

    init(_ record: RecallCardRecord) {
        id = record.id
        version = record.version
        position = record.position
        deckID = record.deckID
        content = record.content
    }

    init(id: UUID, position: Int, deckID: UUID, front: String, back: String,
         source: RecallSource?, reviews: [RecallReview], learning: RecallLearning? = nil) throws {
        self.id = id
        version = learning != nil || reviews.contains(where: \.requiresLearningVersion) ? 2 : 1
        self.position = position
        self.deckID = deckID
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        content = try encoder.encode(Content(front: front, back: back, source: source, reviews: reviews, learning: learning))
    }

    func makeRecord() -> RecallCardRecord { RecallCardRecord(self) }
}

/// The same validation applies to the database, private sync and encrypted backups.
/// Ties after offline inserts are broken by UUID. Removing a card never reorders other rows.
struct RecallArchive: Codable, Equatable, Sendable {
    var version = 2
    var decks: [RecallDeckBackup] = []
    var cards: [RecallCardBackup] = []

    enum Failure: Error, Equatable {
        case unsupportedVersion(Int)
        case invalidPosition
    }

    func library() throws -> RecallLibrary {
        guard version == 1 || version == 2 else { throw Failure.unsupportedVersion(version) }
        func check(_ version: Int, position: Int) throws {
            guard version == 1 || version == 2 else { throw Failure.unsupportedVersion(version) }
            guard version <= self.version else { throw RecallLibraryError.invalidLearningData }
            guard position >= 0, position < Int.max else { throw Failure.invalidPosition }
        }
        var result = RecallLibrary()
        for deck in decks.sorted(by: { ($0.position, $0.id.uuidString) < ($1.position, $1.id.uuidString) }) {
            try check(deck.version, position: deck.position)
            guard deck.version == 2 || (deck.folderID == nil && deck.importBatchID == nil)
            else { throw RecallLibraryError.invalidLearningData }
            try result.addDeck(id: deck.id, name: deck.name, folderID: deck.folderID, importBatchID: deck.importBatchID)
        }
        let decoder = JSONDecoder()
        for card in cards.sorted(by: { ($0.position, $0.id.uuidString) < ($1.position, $1.id.uuidString) }) {
            try check(card.version, position: card.position)
            let value = try decoder.decode(RecallCardBackup.Content.self, from: card.content)
            guard card.version == 2 || (value.learning == nil && !value.reviews.contains(where: \.requiresLearningVersion))
            else { throw RecallLibraryError.invalidLearningData }
            try result.addCard(id: card.id, deckID: card.deckID, front: value.front, back: value.back,
                               source: value.source, learning: value.learning)
            for event in value.reviews { try result.review(cardID: card.id, event: event) }
        }
        return result
    }

    mutating func append(_ incoming: RecallLibrary) throws {
        var deckPosition = decks.map(\.position).max() ?? -1
        var cardPosition = cards.map(\.position).max() ?? -1
        for deck in incoming.decks {
            guard deckPosition < Int.max - 1 else { throw Failure.invalidPosition }
            deckPosition += 1
            decks.append(RecallDeckBackup(id: deck.id, position: deckPosition, name: deck.name,
                                          folderID: deck.folderID, importBatchID: deck.importBatchID))
        }
        for card in incoming.cards {
            guard cardPosition < Int.max - 1 else { throw Failure.invalidPosition }
            cardPosition += 1
            cards.append(try RecallCardBackup(id: card.id, position: cardPosition, deckID: card.deckID,
                                              front: card.front, back: card.back, source: card.source, reviews: card.reviews,
                                              learning: card.learning))
        }
    }
}

/// Keep unrelated edits outside the rollback boundary. Only replace changed rows.
@MainActor
struct RecallStorage {
    private let context: ModelContext
    private let decks: [RecallDeckRecord]
    private let cards: [RecallCardRecord]
    let archive: RecallArchive
    let library: RecallLibrary

    init(_ context: ModelContext) throws {
        self.context = context
        decks = try context.fetch(FetchDescriptor<RecallDeckRecord>())
        cards = try context.fetch(FetchDescriptor<RecallCardRecord>())
        archive = RecallArchive(decks: decks.map(RecallDeckBackup.init), cards: cards.map(RecallCardBackup.init))
        library = try archive.library()
    }

    func save(_ next: RecallArchive, alongside edit: () -> Void = {}) throws {
        _ = try next.library()
        if context.hasChanges { try context.save() }
        var pendingDecks = Dictionary(uniqueKeysWithValues: next.decks.map { ($0.id, $0) })
        var pendingCards = Dictionary(uniqueKeysWithValues: next.cards.map { ($0.id, $0) })
        for row in decks {
            if let value = pendingDecks.removeValue(forKey: row.id) {
                if row.version != value.version { row.version = value.version }
                if row.folderID != value.folderID { row.folderID = value.folderID }
                if row.importBatchID != value.importBatchID { row.importBatchID = value.importBatchID }
                if row.name != value.name { row.name = value.name }
                if row.position != value.position { row.position = value.position }
            } else { context.delete(row) }
        }
        for row in cards {
            if let value = pendingCards.removeValue(forKey: row.id) {
                if row.version != value.version { row.version = value.version }
                if row.deckID != value.deckID { row.deckID = value.deckID }
                if row.position != value.position { row.position = value.position }
                if row.content != value.content { row.content = value.content }
            } else { context.delete(row) }
        }
        for deck in pendingDecks.values { context.insert(deck.makeRecord()) }
        for card in pendingCards.values { context.insert(card.makeRecord()) }
        edit()
        do { try context.save() }
        catch {
            context.rollback()
            throw error
        }
    }
}
