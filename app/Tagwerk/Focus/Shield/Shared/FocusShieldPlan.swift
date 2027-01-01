import Foundation
import ManagedSettings

/// A random revision distinguishes callbacks from an earlier plan, even when a
/// session was only paused. No task, calendar or account identifiers leave the app.
struct FocusShieldPlan: Codable, Equatable, Sendable {
    static let prefix = "tagwerk.focus."
    let revision: UUID
    let work: [DateInterval]

    /// Only a random device-local key is shared with the monitor. Legacy plans use the global preference.
    let selectionID: UUID?

    init(work: [DateInterval], selectionID: UUID? = nil) {
        self.selectionID = selectionID
        revision = UUID()
        self.work = work
    }

    func name(at index: Int) -> String { "\(Self.prefix)\(revision.uuidString).\(index)" }

    func owns(_ name: String) -> Bool { work.indices.contains { self.name(at: $0) == name } }

    func isWorking(at date: Date) -> Bool {
        work.contains { $0.start <= date && date < $0.end }
    }

    /// Device Activity requires a 15-minute interval. For shorter work, keep
    /// the real end and request an end warning at the real start. Earlier callbacks
    /// only reconcile the plan at the current time, so they cannot start work early.
    struct Window: Equatable {
        let start: Date
        let end: Date
        let warningSeconds: Int?

        init(_ work: DateInterval) {
            let from = Date(timeIntervalSince1970: work.start.timeIntervalSince1970.rounded(.up))
            end = Date(timeIntervalSince1970: work.end.timeIntervalSince1970.rounded(.up))
            start = min(from, end.addingTimeInterval(-15 * 60))
            warningSeconds = from > start && from < end ? Int(end.timeIntervalSince(from)) : nil
        }
    }
}

typealias FocusShieldState = FocusShieldSettings<ApplicationToken>

/// Preferences are local to this installation. A missing file opts into setup,
/// never into imposing a restriction. The extension enforces the same rule.
struct FocusShieldSettings<Token: Codable & Hashable>: Codable, Equatable {
    static var maximumExceptions: Int { 50 }
    private(set) var isEnabled: Bool
    private(set) var exceptions: Set<Token>
    private(set) var confirmedWithoutExceptions: Bool
    var plan: FocusShieldPlan?

    init(isEnabled: Bool = true) {
        self.isEnabled = isEnabled
        exceptions = []
        confirmedWithoutExceptions = false
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Earlier versions stored only enabled settings. Empty legacy selections
        // had no independent confirmation, so ask before shielding all categories.
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        exceptions = try values.decode(Set<Token>.self, forKey: .exceptions)
        confirmedWithoutExceptions = try values.decodeIfPresent(Bool.self, forKey: .confirmedWithoutExceptions) ?? false
        plan = try values.decodeIfPresent(FocusShieldPlan.self, forKey: .plan)
        guard exceptions.count <= Self.maximumExceptions else { throw CocoaError(.fileReadCorruptFile) }
    }

    var isConfigured: Bool { !exceptions.isEmpty || confirmedWithoutExceptions }

    mutating func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if !enabled { plan = nil }
    }

    mutating func select(_ tokens: Set<Token>) {
        exceptions = tokens
        confirmedWithoutExceptions = false
    }

    mutating func confirmWithoutExceptions() {
        guard exceptions.isEmpty else { return }
        confirmedWithoutExceptions = true
    }

    /// Dropping even one exception during refresh could unexpectedly block an app.
    mutating func refresh(using transform: (Set<Token>) throws -> Set<Token>) throws {
        guard !exceptions.isEmpty else { return }
        let updated = try transform(exceptions)
        guard updated.count == exceptions.count else { throw CocoaError(.fileReadCorruptFile) }
        exceptions = updated
    }

    func activeExceptions(at date: Date) -> Set<Token>? {
        guard plan?.selectionID == nil, isEnabled, isConfigured, exceptions.count <= Self.maximumExceptions,
              plan?.isWorking(at: date) == true else { return nil }
        return exceptions
    }
}

/// A profile can never opt into an empty allowance. Detect a misplaced file or a partial refresh before applying it.
struct FocusProfileExceptions<Token: Codable & Hashable>: Codable {
    let id: UUID
    private let count: Int
    let tokens: Set<Token>

    init(id: UUID, tokens: Set<Token>) throws {
        guard (1...FocusShieldSettings<Token>.maximumExceptions).contains(tokens.count) else {
            throw CocoaError(.fileWriteUnknown)
        }
        self.id = id
        self.count = tokens.count
        self.tokens = tokens
    }

    func validate(for expected: UUID) throws {
        guard id == expected, tokens.count == count, (1...FocusShieldSettings<Token>.maximumExceptions).contains(count) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    func refreshed(for expected: UUID, using transform: (Set<Token>) throws -> Set<Token>) throws -> Self {
        try validate(for: expected)
        let updated = try transform(tokens)
        guard updated.count == count else { throw CocoaError(.fileReadCorruptFile) }
        return try Self(id: id, tokens: updated)
    }
}
