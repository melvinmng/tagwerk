import Foundation

public enum RecallExchangeError: Error, Equatable, Sendable {
    case invalidIdentifier
    case invalidUTF8
    case unsupportedVersion(Int)
    case invalidJSON
    case invalidHeader
    case invalidRecord(Int)
    case unrepresentableCard(UUID)
    case emptyDeck
}

/// Keep the v1 representation until a deck, card or review needs extended metadata.
/// Decode into a separate value so an invalid record can never install a partial library.
public enum RecallExchange {
    public enum Format: CaseIterable, Sendable {
        case json, csv, markdown
    }

    private struct Archive: Codable {
        let version: Int
        let decks: [Deck]
        let cards: [Card]

        struct Deck: Codable {
            let id: String
            let name: String
            let placement: Placement?
        }

        struct Card: Codable {
            let id: String
            let deckID: String
            let front: String
            let back: String
            let source: RecallSource?
            let reviews: [RecallReview]
            let learning: RecallLearning?
        }
    }

    private struct Placement: Codable {
        let folderID: UUID?
        let importBatchID: UUID?

        init?(_ deck: RecallDeck) {
            guard deck.folderID != nil || deck.importBatchID != nil else { return nil }
            folderID = deck.folderID
            importBatchID = deck.importBatchID
        }
    }

    public static func encode(_ library: RecallLibrary, as format: Format) throws -> Data {
        let extended = library.decks.contains { Placement($0) != nil } ||
            library.cards.contains { $0.learning != nil || $0.reviews.contains(where: \.requiresLearningVersion) }
        if format == .json {
            let decks = library.decks.map { Archive.Deck(id: $0.id.uuidString, name: $0.name, placement: Placement($0)) }
            let cards = library.cards.map {
                Archive.Card(id: $0.id.uuidString, deckID: $0.deckID.uuidString, front: $0.front, back: $0.back,
                             source: $0.source, reviews: $0.reviews, learning: $0.learning)
            }
            return try json(Archive(version: extended ? 2 : 1, decks: decks, cards: cards))
        }

        var rows = try library.decks.map { deck in
            let metadata = try Placement(deck).map { String(decoding: try json($0), as: UTF8.self) } ?? ""
            return RecallRow(kind: "deck", id: deck.id.uuidString, nameOrFront: deck.name, metadata: metadata)
        }
        for card in library.cards {
            let source = try card.source.map { String(decoding: try json($0), as: UTF8.self) } ?? ""
            let reviews = String(decoding: try json(card.reviews), as: UTF8.self)
            let metadata = try card.learning.map { String(decoding: try json($0), as: UTF8.self) } ?? ""
            rows.append(RecallRow(kind: "card", id: card.id.uuidString, deckID: card.deckID.uuidString,
                                  nameOrFront: card.front, back: card.back, source: source, reviews: reviews, metadata: metadata))
        }
        let text = format == .csv ? RecallCSV.write(rows, extended: extended) : RecallMarkdown.write(rows, extended: extended)
        return Data(text.utf8)
    }

    public static func decode(_ data: Data, as format: Format) throws -> RecallLibrary {
        var library = RecallLibrary()

        func consume(_ row: RecallRow, record: Int) throws {
            let error = RecallExchangeError.invalidRecord(record)
            let id = try identifier(row.id)
            switch row.kind {
            case "deck":
                guard row.deckID.isEmpty, row.back.isEmpty, row.source.isEmpty,
                      row.reviews.isEmpty else { throw error }
                let placement = row.metadata.isEmpty ? nil : try parseJSON(Placement.self, row.metadata)
                try library.addDeck(id: id, name: row.nameOrFront, folderID: placement?.folderID,
                                    importBatchID: placement?.importBatchID)
            case "card":
                let deckID = try identifier(row.deckID)
                let source = row.source.isEmpty ? nil : try parseJSON(RecallSource.self, row.source)
                let reviews = try parseJSON([RecallReview].self, row.reviews)
                let metadata = row.metadata.isEmpty ? nil : try parseJSON(RecallLearning.self, row.metadata)
                guard row.extended || !reviews.contains(where: \.requiresLearningVersion) else { throw error }
                try library.addCard(id: id, deckID: deckID, front: row.nameOrFront, back: row.back, source: source,
                                    learning: metadata)
                for event in reviews { try library.review(cardID: id, event: event) }
            default:
                throw error
            }
        }

        switch format {
        case .json:
            let archive = try parseJSON(Archive.self, utf8(data))
            guard archive.version == 1 || archive.version == 2 else { throw RecallExchangeError.unsupportedVersion(archive.version) }
            for deck in archive.decks {
                guard archive.version == 2 || deck.placement == nil else { throw RecallExchangeError.invalidJSON }
                try library.addDeck(id: identifier(deck.id), name: deck.name, folderID: deck.placement?.folderID,
                                    importBatchID: deck.placement?.importBatchID)
            }
            for card in archive.cards {
                guard archive.version == 2 || (card.learning == nil && !card.reviews.contains(where: \.requiresLearningVersion))
                else { throw RecallExchangeError.invalidJSON }
                let id = try identifier(card.id)
                try library.addCard(id: id, deckID: identifier(card.deckID), front: card.front,
                                    back: card.back, source: card.source, learning: card.learning)
                for event in card.reviews { try library.review(cardID: id, event: event) }
            }
        case .csv:
            try RecallCSV.read(data, consume: consume)
        case .markdown:
            for (index, row) in try RecallMarkdown.read(utf8(data)).enumerated() {
                try consume(row, record: index + 1)
            }
        }
        return library
    }

    static func identifier(_ text: String) throws -> UUID {
        // Foundation can accept a valid UUID followed by a NUL and arbitrary bytes.
        guard text.utf8.count == 36, let id = UUID(uuidString: text) else {
            throw RecallExchangeError.invalidIdentifier
        }
        return id
    }

    static func utf8(_ data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else { throw RecallExchangeError.invalidUTF8 }
        return text.utf8.starts(with: [0xEF, 0xBB, 0xBF]) ? String(text.unicodeScalars.dropFirst()) : text
    }

    private static func json<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    private static func parseJSON<T: Codable>(_ type: T.Type, _ text: String) throws -> T {
        let input = try RecallJSON(Data(text.utf8))
        let value = try JSONDecoder().decode(type, from: input.data)
        // Every required key is decoded and every optional key is omitted when absent.
        // Unknown, repeated or explicit null members would disappear on re-encoding.
        guard try input.memberCount == RecallJSON(json(value)).memberCount else {
            throw RecallExchangeError.invalidJSON
        }
        return value
    }
}

/// Text fields shared by the two human-editable archive formats.
struct RecallRow {
    let kind: String
    let id: String
    var deckID = ""
    var nameOrFront: String
    var back = ""
    var source = ""
    var reviews = ""
    var metadata = ""
    var extended = false
}
