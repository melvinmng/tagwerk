import Foundation

/// How the board of a project is laid out: its columns, the fields its cards show and whether cards may be moved (#355).
public struct ProjectBoardLayout: Sendable, Hashable, Codable {
    public enum Kind: Sendable, Hashable, Codable {
        /// The options of a single-select field or the iterations of an iteration field, in the order of the source.
        case field(ProjectBoardColumnField)
        /// Open and completed: every source without a column field.
        case completion
    }

    public var kind: Kind
    /// The source takes moves at all (writable project, reminders, local tasks).
    public var canMove: Bool
    /// The fields a card shows, in the order of the view.
    public var cardFields: [ProjectBoardCardField]
    /// Name of the GitHub view the board mirrors; `nil` for the fallback layouts.
    public var viewName: String?

    public init(kind: Kind, canMove: Bool, cardFields: [ProjectBoardCardField] = [], viewName: String? = nil) {
        self.kind = kind
        self.canMove = canMove
        self.cardFields = cardFields
        self.viewName = viewName
    }

    /// The column field of a field layout; `nil` for the completion layout.
    public var columnField: ProjectBoardColumnField? {
        if case .field(let field) = kind { field } else { nil }
    }
}

/// The field whose options or iterations are the columns of the board.
public struct ProjectBoardColumnField: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable { case singleSelect, iteration }

    /// Node ID of the project field.
    public var id: String
    public var name: String
    public var kind: Kind
    /// The column field is the Status field: moving into and out of "Done" closes and reopens the issue.
    public var isStatus: Bool
    public var options: [ProjectBoardOption]

    public init(id: String, name: String, kind: Kind, isStatus: Bool, options: [ProjectBoardOption]) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isStatus = isStatus
        self.options = options
    }
}

public struct ProjectBoardOption: Sendable, Hashable, Codable {
    public var id: String
    public var name: String
    public var color: ProjectOptionColor?

    public init(id: String, name: String, color: ProjectOptionColor? = nil) {
        self.id = id
        self.name = name
        self.color = color
    }
}

/// A field a card shows.
public struct ProjectBoardCardField: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case assignees, repository, labels, milestone, issueType, parentIssue, subIssuesProgress, linkedPullRequests, due, estimate
        /// A field of the project whose value is looked up in `ProjectItemFact.values` by `fieldID`.
        case value
    }

    public var kind: Kind
    public var name: String
    public var fieldID: String?

    public init(kind: Kind, name: String, fieldID: String? = nil) {
        self.kind = kind
        self.name = name
        self.fieldID = fieldID
    }
}

/// One column of the board with its cards.
public struct ProjectBoardColumn: Sendable, Hashable, Identifiable {
    public enum Key: Sendable, Hashable {
        /// Cards without a value in the column field; only listed when there are some.
        case noValue
        case option(id: String)
        /// A value that is no column of the field any more; the associated value is its name.
        case unknown(String)
        case open
        case done

        /// "noValue", "option:<id>", "unknown:<name>", "open" or "done".
        public var id: String {
            switch self {
            case .noValue: "noValue"
            case .option(let id): "option:\(id)"
            case .unknown(let name): "unknown:\(name)"
            case .open: "open"
            case .done: "done"
            }
        }
    }

    public var key: Key
    /// Name as the source spells it; `nil` for noValue, open and done (the app localises those).
    public var name: String?
    public var color: ProjectOptionColor?
    /// Cards may be moved into the column.
    public var isTarget: Bool
    /// The open cards in the order of rule 6.
    public var open: [ProjectItemFact]
    /// The closed cards, newest first.
    public var closed: [ProjectItemFact]

    public var count: Int { open.count + closed.count }
    public var id: String { key.id }

    public init(key: Key, name: String? = nil, color: ProjectOptionColor? = nil, isTarget: Bool, open: [ProjectItemFact] = [],
                closed: [ProjectItemFact] = []) {
        self.key = key
        self.name = name
        self.color = color
        self.isTarget = isTarget
        self.open = open
        self.closed = closed
    }
}

/// One move of a card, checked and ready to be written.
public struct ProjectBoardMove: Sendable, Hashable {
    public enum StateChange: Sendable, Hashable { case close, reopen }

    public var fact: ProjectItemFact
    public var from: ProjectBoardColumn.Key
    public var to: ProjectBoardColumn.Key
    /// Closing or reopening the issue; `nil` writes the column field only (and in the completion layout the target says what happens).
    public var stateChange: StateChange?

    public init(fact: ProjectItemFact, from: ProjectBoardColumn.Key, to: ProjectBoardColumn.Key, stateChange: StateChange?) {
        self.fact = fact
        self.from = from
        self.to = to
        self.stateChange = stateChange
    }
}

/// Why a card may not be moved.
public enum ProjectBoardMoveDenial: Error, Sendable, Hashable {
    case readOnly, noItem, notATarget, cannotClose, cannotReopen
}

/// The rules of the board: columns, order, targets, state changes. No texts, no network.
public enum ProjectBoardRules {
    /// The closed cards of a column that are shown at first and with every further request.
    public static let closedPageSize = 20
    /// The name of the option that finishes an item; the same as `GitHubMapping.doneStatus` (a test keeps them equal).
    public static let doneName = "Done"

    /// `name` is the "Done" option, compared without regard to case. No name counts as not done.
    public static func isDone(_ name: String?) -> Bool {
        name?.caseInsensitiveCompare(doneName) == .orderedSame
    }

    // MARK: Columns

    /// The column of an item; `nil` for an item that is not on the board (archived, or not planned in the completion layout).
    public static func key(of fact: ProjectItemFact, layout: ProjectBoardLayout) -> ProjectBoardColumn.Key? {
        guard !fact.isArchived else { return nil }
        switch layout.kind {
        case .completion:
            switch fact.state {
            case .open: return .open
            case .completed: return .done
            case .closedNotPlanned: return nil
            }
        case .field(let field):
            guard let value = fact.values.first(where: { $0.fieldID == field.id }) else { return .noValue }
            let optionID: String
            let name: String
            switch (field.kind, value.content) {
            case (.singleSelect, .option(let id, let valueName, _)): (optionID, name) = (id, valueName)
            case (.iteration, .iteration(let id, let title)): (optionID, name) = (id, title)
            default: return .noValue
            }
            return field.options.contains { $0.id == optionID } ? .option(id: optionID) : .unknown(name)
        }
    }

    /// The columns in display order with their cards. Archived items are left out.
    public static func columns(facts: [ProjectItemFact], layout: ProjectBoardLayout) -> [ProjectBoardColumn] {
        var cards: [ProjectBoardColumn.Key: [ProjectItemFact]] = [:]
        for fact in facts {
            if let key = key(of: fact, layout: layout) { cards[key, default: []].append(fact) }
        }
        func column(_ key: ProjectBoardColumn.Key, name: String? = nil, color: ProjectOptionColor? = nil, isTarget: Bool) -> ProjectBoardColumn {
            let all = cards[key] ?? []
            return ProjectBoardColumn(key: key, name: name, color: color, isTarget: isTarget,
                                      open: all.filter(\.isOpen).sorted(by: isOrderedBefore),
                                      closed: all.filter { !$0.isOpen }.sorted(by: isClosedOrderedBefore))
        }
        switch layout.kind {
        case .completion:
            return [column(.open, isTarget: true), column(.done, isTarget: true)]
        case .field(let field):
            var result: [ProjectBoardColumn] = []
            if !(cards[.noValue] ?? []).isEmpty { result.append(column(.noValue, isTarget: false)) }
            for option in field.options {
                result.append(column(.option(id: option.id), name: option.name, color: option.color, isTarget: true))
            }
            let unknown = cards.keys.compactMap { key -> String? in
                if case .unknown(let name) = key { name } else { nil }
            }
            for name in unknown.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                result.append(column(.unknown(name), name: name, isTarget: false))
            }
            return result
        }
    }

    /// The number of closed cards that are not on the board because they were closed as "not planned" (completion layout only).
    public static func hiddenNotPlanned(facts: [ProjectItemFact], layout: ProjectBoardLayout) -> Int {
        guard case .completion = layout.kind else { return 0 }
        return facts.filter { !$0.isArchived && $0.state == .closedNotPlanned }.count
    }

    // MARK: Order

    /// Open cards (rule 6): due date ascending, then priority (most important first), then newest first, then title. Items without a
    /// due date, priority or creation date come after the others of their level.
    static func isOrderedBefore(_ left: ProjectItemFact, _ right: ProjectItemFact) -> Bool {
        if let result = compare(left.due.map(dueKey), right.due.map(dueKey), ascending: true) { return result }
        if let result = compare(left.priorityRank, right.priorityRank, ascending: true) { return result }
        if let result = compare(left.createdAt, right.createdAt, ascending: false) { return result }
        return left.title.localizedStandardCompare(right.title) == .orderedAscending
    }

    /// Closed cards: closing date, newest first; without a date last.
    static func isClosedOrderedBefore(_ left: ProjectItemFact, _ right: ProjectItemFact) -> Bool {
        if let result = compare(left.closedAt, right.closedAt, ascending: false) { return result }
        return left.title.localizedStandardCompare(right.title) == .orderedAscending
    }

    /// Sorts by year, month, day, hour and minute; a date without a time counts as 00:00.
    private static func dueKey(_ due: DueDate) -> Int {
        (((due.year * 100 + due.month) * 100 + due.day) * 100 + (due.hour ?? 0)) * 100 + (due.minute ?? 0)
    }

    /// `true` when `left` goes first, `false` when `right` does, `nil` for a tie. A missing value goes last.
    private static func compare<Value: Comparable>(_ left: Value?, _ right: Value?, ascending: Bool) -> Bool? {
        switch (left, right) {
        case (nil, nil): return nil
        case (nil, _?): return false
        case (_?, nil): return true
        case (let left?, let right?):
            if left == right { return nil }
            return ascending ? left < right : left > right
        }
    }

    // MARK: Moving

    /// The columns a card can be moved into: the targets of the layout without the column the card is in. Empty when the board or the
    /// card cannot be moved.
    public static func targets(for fact: ProjectItemFact, in columns: [ProjectBoardColumn], layout: ProjectBoardLayout) -> [ProjectBoardColumn.Key] {
        guard layout.canMove, let current = key(of: fact, layout: layout) else { return [] }
        if case .field = layout.kind, fact.projectItemID == nil { return [] }
        return columns.filter { column in
            guard column.isTarget, column.key != current else { return false }
            if let allowed = fact.allowedColumnIDs, case .option(let id) = column.key { return allowed.contains(id) }
            return true
        }.map(\.key)
    }

    /// Checks a move and decides whether it closes or reopens the issue (rule 9). Throws `ProjectBoardMoveDenial`.
    public static func move(_ fact: ProjectItemFact, to key: ProjectBoardColumn.Key, layout: ProjectBoardLayout) throws -> ProjectBoardMove {
        guard layout.canMove else { throw ProjectBoardMoveDenial.readOnly }
        if case .field = layout.kind, fact.projectItemID == nil { throw ProjectBoardMoveDenial.noItem }
        guard let from = Self.key(of: fact, layout: layout), from != key, isColumn(key, in: layout) else {
            throw ProjectBoardMoveDenial.notATarget
        }
        if let allowed = fact.allowedColumnIDs, case .option(let id) = key, !allowed.contains(id) {
            throw ProjectBoardMoveDenial.notATarget
        }
        guard let field = layout.columnField, field.isStatus, case .option(let targetID) = key else {
            return ProjectBoardMove(fact: fact, from: from, to: key, stateChange: nil)
        }
        // Only the Status field closes and reopens (KB3). Into "Done" an open issue is closed; out of "Done" a closed one is reopened;
        // every other move keeps the state (A4).
        let toDone = field.options.first { $0.id == targetID }.map { isDone($0.name) } ?? false
        var fromDone = false
        if case .option(let fromID) = from { fromDone = field.options.first { $0.id == fromID }.map { isDone($0.name) } ?? false }
        if toDone, fact.state == .open {
            guard fact.canClose else { throw ProjectBoardMoveDenial.cannotClose }
            return ProjectBoardMove(fact: fact, from: from, to: key, stateChange: .close)
        }
        if fromDone, !toDone, fact.state != .open {
            guard fact.canReopen else { throw ProjectBoardMoveDenial.cannotReopen }
            return ProjectBoardMove(fact: fact, from: from, to: key, stateChange: .reopen)
        }
        return ProjectBoardMove(fact: fact, from: from, to: key, stateChange: nil)
    }

    /// The key is a column cards can be moved into: an option of the field, or open and done in the completion layout.
    private static func isColumn(_ key: ProjectBoardColumn.Key, in layout: ProjectBoardLayout) -> Bool {
        switch (layout.kind, key) {
        case (.completion, .open), (.completion, .done): true
        case (.field(let field), .option(let id)): field.options.contains { $0.id == id }
        default: false
        }
    }

    /// The facts as they stand once the move is written (shown before the source answers).
    public static func applying(_ move: ProjectBoardMove, to facts: [ProjectItemFact], layout: ProjectBoardLayout, now: Date) -> [ProjectItemFact] {
        facts.map { fact in
            guard fact.id == move.fact.id else { return fact }
            var changed = fact
            switch (layout.kind, move.to) {
            case (.completion, .done):
                changed.state = .completed
                changed.closedAt = now
            case (.completion, .open):
                changed.state = .open
                changed.closedAt = nil
            case (.field(let field), .option(let id)):
                guard let option = field.options.first(where: { $0.id == id }) else { return fact }
                let content: ProjectCardValue.Content = switch field.kind {
                case .singleSelect: .option(id: option.id, name: option.name, color: option.color)
                case .iteration: .iteration(id: option.id, title: option.name)
                }
                let value = ProjectCardValue(fieldID: field.id, content: content)
                if let index = changed.values.firstIndex(where: { $0.fieldID == field.id }) {
                    changed.values[index] = value
                } else {
                    changed.values.append(value)
                }
                if field.isStatus { changed.status = option.name }
                switch move.stateChange {
                case .close?:
                    changed.state = .completed
                    changed.closedAt = now
                case .reopen?:
                    changed.state = .open
                    changed.closedAt = nil
                case nil: break
                }
            default: return fact
            }
            return changed
        }
    }
}
