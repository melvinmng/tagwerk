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

/// The 30 advice cards of one language, read from the JSON resource of the package.
public struct AdviceDeck: Sendable, Hashable {
    public let cards: [AdviceCard]
    public let parts: [AdvicePart]

    public init(cards: [AdviceCard], parts: [AdvicePart]) {
        self.cards = cards
        self.parts = parts
    }

    /// The deck of a language that could not be read; callers treat it as "no advice".
    public static let empty = AdviceDeck(cards: [], parts: [])

    /// Number of cards. Callers use this instead of writing 30.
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
        var parts: [AdvicePart]
        var cards: [AdviceCard]
    }

    /// Reads `AdviceCards.<language>.json` from `bundle` (internal: the default bundle is private to the package); `nil` when the file is missing or damaged.
    static func load(_ language: AdviceLanguage, bundle: Bundle = .module) -> AdviceDeck? {
        guard let url = bundle.url(forResource: language.resourceName, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data),
              !file.cards.isEmpty else { return nil }
        return AdviceDeck(cards: file.cards.sorted { $0.number < $1.number }, parts: file.parts.sorted { $0.number < $1.number })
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
