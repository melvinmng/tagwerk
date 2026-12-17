import Foundation

/// The language of the advice texts. It follows the language of the interface (not the recipe or shopping
/// language) because the advice is part of the interface, not content of the user.
public enum AdviceLanguage: String, Sendable, Hashable, CaseIterable {
    case de
    case en

    /// The first preferred localization decides; anything that is not English reads German.
    public init(preferredLocalizations: [String]) {
        self = preferredLocalizations.first?.lowercased().hasPrefix("en") == true ? .en : .de
    }

    /// The language of the running process; the app and the widget extension each read their own bundle.
    public static var current: AdviceLanguage {
        AdviceLanguage(preferredLocalizations: Bundle.main.preferredLocalizations)
    }

    var resourceName: String { "AdviceCards.\(rawValue)" }
}

/// The advice cards of one language, read from the JSON resource of the package.
public struct AdviceDeck: Sendable, Hashable {
    public let cards: [AdviceCard]
    public let parts: [AdvicePart]

    public init(cards: [AdviceCard], parts: [AdvicePart]) {
        self.cards = cards
        self.parts = parts
    }

    /// The deck of a language that could not be read; callers treat it as "no advice".
    public static let empty = AdviceDeck(cards: [], parts: [])

    /// Number of cards. Callers use this for rotation and progress labels.
    public var count: Int { cards.count }

    public func card(number: Int) -> AdviceCard? {
        cards.first { $0.number == number }
    }

    public func part(of card: AdviceCard) -> AdvicePart? {
        parts.first { $0.number == card.part }
    }

    public func cards(in partNumber: Int) -> [AdviceCard] {
        cards.filter { $0.part == partNumber }
    }

    private struct File: Decodable {
        let parts: [AdvicePart]
        let cards: [CarnegieCard]
    }

    private struct Series: Decodable {
        struct Entry: Decodable {
            let number: Int
            let ordinal: Int
            let title: String
            let fields: [String: String]
        }

        let number: Int
        let kind: AdviceFormat
        let name: String
        let author: String
        let unit: String
        let headings: [String: String]
        let cards: [Entry]

        func card(_ entry: Entry) -> AdviceCard? {
            guard kind != .carnegie, Set(headings.keys) == Set(kind.keys),
                  Set(entry.fields.keys) == Set(kind.keys) else { return nil }
            let sections = kind.keys.compactMap { key -> AdviceSection? in
                guard let heading = headings[key], let text = entry.fields[key],
                      !heading.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return AdviceSection(id: key, heading: heading, text: text)
            }
            guard sections.count == kind.keys.count, let front = sections.first else { return nil }
            return AdviceCard(number: entry.number, part: number, title: entry.title, format: kind,
                              ordinal: entry.ordinal, source: "\(unit) \(entry.ordinal) · \(author)",
                              front: front, back: Array(sections.dropFirst()))
        }
    }

    /// Resolve both resources together so a language fallback never mixes translations.
    static func load(_ language: AdviceLanguage, bundle: Bundle = .module) -> AdviceDeck? {
        func read<T: Decodable>(_ name: String) -> T? {
            guard let url = bundle.url(forResource: name, withExtension: "json"),
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(T.self, from: data)
        }
        guard let file: File = read(language.resourceName),
              let books: [Series] = read("BookCards.\(language.rawValue)"),
              !file.cards.isEmpty, !books.isEmpty else { return nil }
        var cards = file.cards.map { $0.card(in: language) }
        var parts = file.parts
        for book in books {
            parts.append(AdvicePart(number: book.number, name: book.name))
            for entry in book.cards {
                guard let card = book.card(entry) else { return nil }
                cards.append(card)
            }
        }
        cards.sort { $0.number < $1.number }
        guard cards.enumerated().allSatisfy({ $0.element.number == $0.offset + 1 }) else { return nil }
        return AdviceDeck(cards: cards, parts: parts.sorted { $0.number < $1.number })
    }

    private static let german = load(.de)
    private static let english = load(.en)

    /// The deck of `language`, loaded once per process. A missing or unreadable English deck falls back to
    /// German; when German is unreadable too the deck is empty.
    public static func shared(for language: AdviceLanguage) -> AdviceDeck {
        resolve(language) { language in
            switch language {
            case .de: german
            case .en: english
            }
        }
    }

    /// The fallback rule of `shared(for:)` with an injectable source, so tests do not depend on which files exist.
    static func resolve(_ language: AdviceLanguage, load: (AdviceLanguage) -> AdviceDeck?) -> AdviceDeck {
        load(language) ?? load(.de) ?? .empty
    }
}
