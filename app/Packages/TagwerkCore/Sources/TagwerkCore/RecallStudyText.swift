import Foundation

/// Explicitly content-only transfer of one deck. Use RecallExchange for complete archives.
public enum RecallStudyText: Sendable, CaseIterable {
    case remNote
    case anki

    private var separator: String { self == .anki ? "\t" : " >> " }

    public func exportSides(from library: RecallLibrary, deckID: UUID) throws -> Data {
        guard library.decks.contains(where: { $0.id == deckID }) else {
            throw RecallLibraryError.missingDeck(deckID)
        }
        var result = ""
        for card in library.cards where card.deckID == deckID {
            guard valid(card.front, card.back) else {
                throw RecallExchangeError.unrepresentableCard(card.id)
            }
            result += card.front + separator + card.back + "\n"
        }
        guard !result.isEmpty else { throw RecallExchangeError.emptyDeck }
        return Data(result.utf8)
    }

    /// Each successful import is a fresh deck with unseen cards and new IDs.
    public func importSides(_ data: Data, deckName: String) throws -> RecallLibrary {
        let text = try RecallExchange.utf8(data)
        var lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
        if lines.last == "" { lines.removeLast() }
        guard !lines.isEmpty else { throw RecallExchangeError.emptyDeck }
        var library = RecallLibrary()
        let deck = try library.addDeck(name: deckName)
        for (index, line) in lines.enumerated() {
            let error = RecallExchangeError.invalidRecord(index + 1)
            let bytes = line.utf8
            guard let split = bytes.firstRange(of: separator.utf8) else { throw error }
            let front = String(decoding: bytes[..<split.lowerBound], as: UTF8.self)
            let back = String(decoding: bytes[split.upperBound...], as: UTF8.self)
            guard valid(front, back) else { throw error }
            try library.addCard(deckID: deck, front: front, back: back)
        }
        return library
    }

    private func valid(_ front: String, _ back: String) -> Bool {
        guard front.utf8.first != UInt8(ascii: "#"), !front.utf8.starts(with: [0xEF, 0xBB, 0xBF]) else { return false }
        for side in [front, back] {
            guard !side.isEmpty, side == side.trimmingCharacters(in: .whitespacesAndNewlines),
                  side.rangeOfCharacter(from: .newlines) == nil, !side.utf8.contains(where: { $0 < 32 || $0 == 127 }) else { return false }
            switch self {
            case .remNote:
                if side.utf8.contains(">>".utf8) || side.utf8.contains("<<".utf8) { return false }
            case .anki:
                if side.utf8.contains(34) { return false }
            }
        }
        return true
    }
}
