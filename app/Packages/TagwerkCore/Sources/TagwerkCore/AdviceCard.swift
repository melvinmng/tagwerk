import Foundation

/// A stable key for each section and its reading order, independent of JSON key order.
public enum AdviceFormat: String, Codable, Hashable, Sendable, CaseIterable {
    case carnegie, habit, power, nature, profile, anti, receptive, strategy

    public var keys: [String] {
        switch self {
        case .carnegie: ["question", "motto", "idea", "reason", "practice"]
        case .habit: ["problem", "principle", "mechanism", "example", "implementation"]
        case .power: ["law", "background", "mechanism", "history", "violation", "limits"]
        case .nature: ["law", "origin", "forms", "signs", "example", "reflection", "response"]
        case .profile: ["profile", "appeal", "need", "traits", "history", "risks"]
        case .anti: ["profile", "mechanism", "signs", "example", "reflection", "limits"]
        case .receptive: ["profile", "need", "conflict", "appeal", "risks", "reflection"]
        case .strategy: ["strategy", "effect", "mechanism", "sequence", "example", "risks"]
        }
    }
}

public struct AdviceSection: Sendable, Hashable, Identifiable {
    public let id: String
    public let heading: String
    public let text: String
}

/// Global numbers drive rotation. Ordinals identify laws and profiles within their own series.
public struct AdviceCard: Sendable, Hashable, Identifiable {
    public let number: Int
    public let part: Int
    public let title: String
    public let format: AdviceFormat
    public let ordinal: Int
    public let source: String
    public let front: AdviceSection
    public let back: [AdviceSection]

    public var id: Int { number }
    public var isCarnegie: Bool { format == .carnegie }
    public var headline: String { isCarnegie ? (back.first?.text ?? title) : title }
    public var subtitle: String { isCarnegie ? title : source }

    /// Matches the fields shown in the advice list and on both sides of the card.
    public func matchesListSearch(_ query: String, partText: String) -> Bool {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return true }
        let sections = [front] + back
        let fields = [title, source, partText] + sections.flatMap { [$0.heading, $0.text] }
        return fields.contains { $0.localizedStandardContains(search) }
    }
}

struct CarnegieCard: Decodable {
    let number: Int
    let part: Int
    let title: String
    let question: String
    let motto: String
    let idea: String
    let reason: String
    let practice: String

    func card(in language: AdviceLanguage) -> AdviceCard {
        let german = language == .de
        return AdviceCard(number: number, part: part, title: title, format: .carnegie,
                          ordinal: number, source: "Dale Carnegie",
                          front: AdviceSection(id: "question", heading: "", text: question),
                          back: [
                              AdviceSection(id: "motto", heading: "", text: motto),
                              AdviceSection(id: "idea", heading: german ? "Kernidee" : "Core idea", text: idea),
                              AdviceSection(id: "reason", heading: german ? "Warum es wirkt" : "Why it works", text: reason),
                              AdviceSection(id: "practice", heading: german ? "Heute ausprobieren" : "Try it today", text: practice)
                          ])
    }
}

/// A group of cards with a heading, such as "Teil 2 · Sechs Wege, sympathisch zu wirken".
public struct AdvicePart: Sendable, Hashable, Codable, Identifiable {
    public var number: Int
    public var name: String

    public var id: Int { number }

    public init(number: Int, name: String) {
        self.number = number
        self.name = name
    }
}
