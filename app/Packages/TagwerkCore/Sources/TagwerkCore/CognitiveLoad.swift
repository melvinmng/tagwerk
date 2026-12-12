import Foundation

// Cognitive load of a task (day planner design §4): a self-rated, ordinal level without a unit. "Unknown" is not a case of
// the enumeration but a missing value, so a stored "unknown" can never hide a later derivation.

/// Self-rated mental demand of a task. `nil` means "not rated".
public enum CognitiveLoad: String, Sendable, Codable, CaseIterable, Hashable {
    case low, medium, high
}

/// Where a rating comes from. A manual rating always wins.
public enum CognitiveLoadSource: String, Sendable, Codable, Hashable {
    case manual, derived, ai
}

/// A rating together with its source.
public struct RatedLoad: Sendable, Hashable, Codable {
    public var level: CognitiveLoad
    public var source: CognitiveLoadSource

    public init(level: CognitiveLoad, source: CognitiveLoadSource) {
        self.level = level
        self.source = source
    }
}

/// Resolves the rating of one task. The first applicable line wins:
/// 1. a rating the person set on the task (manual),
/// 2. the default of the task's list (derived),
/// 3. a stored AI estimate, but only while AI rating is switched on,
/// 4. nothing (`nil`, the task counts as unrated).
public func resolveLoad(manual: CognitiveLoad?, listDefault: CognitiveLoad?, ai: CognitiveLoad?,
                        aiEnabled: Bool) -> RatedLoad? {
    if let manual { return RatedLoad(level: manual, source: .manual) }
    if let listDefault { return RatedLoad(level: listDefault, source: .derived) }
    if aiEnabled, let ai { return RatedLoad(level: ai, source: .ai) }
    return nil
}
