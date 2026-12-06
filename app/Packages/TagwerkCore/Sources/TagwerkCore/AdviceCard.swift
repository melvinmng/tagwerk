import Foundation

/// One advice card (#364): a principle with a check question on the front and the motto, the core idea, the
/// reason and a practice tip on the back. The texts live in `AdviceCards.<language>.json`, not in a string catalog.
public struct AdviceCard: Sendable, Hashable, Codable, Identifiable {
    public var number: Int
    /// Number of the `AdvicePart` this card belongs to.
    public var part: Int
    public var title: String
    public var question: String
    public var motto: String
    public var idea: String
    public var reason: String
    public var practice: String

    public var id: Int { number }

    public init(number: Int, part: Int, title: String, question: String, motto: String,
                idea: String, reason: String, practice: String) {
        self.number = number
        self.part = part
        self.title = title
        self.question = question
        self.motto = motto
        self.idea = idea
        self.reason = reason
        self.practice = practice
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
