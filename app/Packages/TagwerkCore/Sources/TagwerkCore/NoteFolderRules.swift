import Foundation

/// A system folder of the notes: it has a fixed purpose, can be renamed but neither deleted nor moved.
public enum NoteFolderRole: String, Sendable, CaseIterable {
    case journal
    case bibleStudy
    /// Free-form thoughts; the user's own notes may be created in and moved into it.
    case brainDump
    /// Holds the morning thought notes of the daily routine.
    case morningRoutine
    /// Holds the evening thought notes of the daily routine.
    case eveningRoutine
    /// Holds the dream notes ("Dream Log"), one per day, written in the morning routine.
    case dreamLog
    /// The user's recipes, kept as structured notes (`RecipeNote`); own notes may be created in and moved into it.
    case recipes

    /// The folder a kind of note belongs to; `nil` for kinds that have no fixed folder (free notes, journal, Bible Study).
    public static func role(for kind: NoteKind) -> NoteFolderRole? {
        allCases.first { $0.noteKind == kind }
    }

    /// Notes in a private folder never leave the device (see `NoteKind.isPrivate`).
    public var isPrivate: Bool {
        switch self {
        case .journal, .bibleStudy, .dreamLog: true
        case .brainDump, .morningRoutine, .eveningRoutine, .recipes: false
        }
    }

    /// Whether a backup holds the folder without the switch "Tagebuch und Bible Study einschließen" (same rule as
    /// `NoteKind.isInDefaultBackup`).
    public var isInDefaultBackup: Bool {
        switch self {
        case .journal, .bibleStudy: false
        case .brainDump, .morningRoutine, .eveningRoutine, .dreamLog, .recipes: true
        }
    }

    /// Whether the user's own (free) notes may be moved into this folder. The routine folders and the Dream Log are
    /// filled by the routines only. Journal and Bible Study keep the behaviour they always had: the folder picker offers them.
    public var acceptsOwnNotes: Bool {
        switch self {
        case .journal, .bibleStudy, .brainDump, .recipes: true
        case .morningRoutine, .eveningRoutine, .dreamLog: false
        }
    }

    /// The kind of thought note that belongs into the folder; `nil` for folders without a fixed kind of note.
    public var noteKind: NoteKind? {
        switch self {
        case .morningRoutine: .morning
        case .eveningRoutine: .evening
        case .dreamLog: .dream
        case .journal, .bibleStudy, .brainDump, .recipes: nil
        }
    }
}

/// A folder as the rules see it, independent of the storage model.
public struct NoteFolderInfo: Sendable, Hashable, Identifiable {
    public let id: UUID
    public var name: String
    public var parentID: UUID?
    public var order: Int
    public var role: NoteFolderRole?

    public init(id: UUID, name: String, parentID: UUID? = nil, order: Int = 0, role: NoteFolderRole? = nil) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.order = order
        self.role = role
    }
}

/// One node of the folder tree; `depth` is 1 for a top-level folder.
public struct NoteFolderNode: Sendable, Hashable, Identifiable {
    // All nodes in a tree share a flat preorder array. Descendants occupy a contiguous range.
    fileprivate struct Entry: Sendable {
        let folder: NoteFolderInfo
        let parentIndex: Int?
        let depth: Int
        var subtreeEnd: Int
    }

    private let entries: [Entry]
    private let index: Int

    fileprivate init(entries: [Entry], index: Int) {
        self.entries = entries
        self.index = index
    }

    public var id: UUID { folder.id }
    public var folder: NoteFolderInfo { entries[index].folder }
    public var depth: Int { entries[index].depth }

    fileprivate var endIndex: Int { entries[index].subtreeEnd }

    public var children: [NoteFolderNode] {
        var result: [NoteFolderNode] = []
        var child = index + 1
        while child < endIndex {
            result.append(NoteFolderNode(entries: entries, index: child))
            child = entries[child].subtreeEnd
        }
        return result
    }

    /// This node followed by all its descendants, depth first.
    public var flattened: [NoteFolderNode] {
        (index..<endIndex).map { NoteFolderNode(entries: entries, index: $0) }
    }

    public var parentName: String? {
        entries[index].parentIndex.map { entries[$0].folder.name }
    }

    var pathComponents: [String] {
        var names: [String] = []
        var current: Int? = index
        while let position = current {
            names.append(entries[position].folder.name)
            current = entries[position].parentIndex
        }
        names.reverse()
        return names
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entries[lhs.index..<lhs.endIndex].elementsEqual(rhs.entries[rhs.index..<rhs.endIndex]) {
            $0.folder == $1.folder && $0.depth == $1.depth
        }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(endIndex - index)
        for entry in entries[index..<endIndex] {
            hasher.combine(entry.folder)
            hasher.combine(entry.depth)
        }
    }
}

/// Pure rules of the note folders: tree, depth, names, counts and the retention of deleted notes.
public enum NoteFolderRules {
    public static let nameLimit = HabitRules.nameLimit
    /// Deleted notes are removed for good after this many days.
    public static let retentionDays = 30

    public enum NameError: Error, Sendable, Equatable {
        case empty, tooLong, duplicate
    }

    public enum MoveError: Error, Sendable, Equatable {
        case systemFolder, cycle, unknownFolder
    }

    // MARK: Tree

    /// Top-level folders and their children, sorted by order, name and ID. Missing parents are treated as roots.
    /// Disconnected cycles and their descendants have no root and are left out of the display tree.
    public static func tree(_ folders: [NoteFolderInfo]) -> [NoteFolderNode] {
        var entries = displayEntries(folders, ordered: true)
        for index in entries.indices.reversed() {
            if let parent = entries[index].parentIndex {
                let end = entries[index].subtreeEnd
                entries[parent].subtreeEnd = max(entries[parent].subtreeEnd, end)
            }
        }

        var roots: [NoteFolderNode] = []
        var index = 0
        while index < entries.count {
            roots.append(NoteFolderNode(entries: entries, index: index))
            index = entries[index].subtreeEnd
        }
        return roots
    }

    private static func displayEntries(_ folders: [NoteFolderInfo], ordered: Bool) -> [NoteFolderNode.Entry] {
        let index = foldersByID(folders)
        let levels = Dictionary(grouping: index.values) { folder in
            folder.parentID.flatMap { index[$0]?.id }
        }
        func level(_ parent: UUID?) -> [NoteFolderInfo] {
            let folders = levels[parent] ?? []
            return ordered ? folders.sorted(by: precedes) : folders
        }
        var pending: [(folder: NoteFolderInfo, parent: Int?)] = level(nil).reversed().map { ($0, nil) }
        var entries: [NoteFolderNode.Entry] = []
        while let (folder, parent) = pending.popLast() {
            let position = entries.count
            let depth = parent.map { entries[$0].depth + 1 } ?? 1
            entries.append(NoteFolderNode.Entry(folder: folder, parentIndex: parent, depth: depth, subtreeEnd: position + 1))
            for child in level(folder.id).reversed() { pending.append((child, position)) }
        }
        return entries
    }

    private static func precedes(_ first: NoteFolderInfo, _ second: NoteFolderInfo) -> Bool {
        if first.order != second.order { return first.order < second.order }
        let nameOrder = first.name.localizedStandardCompare(second.name)
        if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
        return first.id.uuidString < second.id.uuidString
    }

    private static func foldersByID(_ folders: [NoteFolderInfo]) -> [UUID: NoteFolderInfo] {
        Dictionary(folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Depth of a folder (top level is 1); `nil` for an unknown folder or a disconnected cycle.
    public static func depth(of id: UUID, in folders: [NoteFolderInfo]) -> Int? {
        let index = foldersByID(folders)
        guard index[id] != nil else { return nil }
        return ancestry(of: id, in: index).depth
    }

    private static func ancestry(of id: UUID, in folders: [UUID: NoteFolderInfo],
                                 excluding excludedID: UUID? = nil) -> (depth: Int?, isPrivate: Bool) {
        var seen = Set<UUID>()
        if let excludedID { seen.insert(excludedID) }
        var isPrivate = false
        var current: UUID? = id
        while let id = current, let folder = folders[id] {
            guard seen.insert(id).inserted else { return (nil, isPrivate) }
            isPrivate = isPrivate || folder.role?.isPrivate == true
            current = folder.parentID
        }
        return (seen.count - (excludedID == nil ? 0 : 1), isPrivate)
    }

    /// The folder and everything below it, including any reachable cycle.
    public static func subtreeIDs(of id: UUID, in folders: [NoteFolderInfo]) -> Set<UUID> {
        subtreeIDs(of: [id], in: folders)
    }

    /// The union of several subtrees, walking each reachable folder once.
    public static func subtreeIDs(of roots: [UUID], in folders: [NoteFolderInfo]) -> Set<UUID> {
        guard !roots.isEmpty else { return [] }
        let ids = Set(folders.map(\.id))
        let children = Dictionary(grouping: folders, by: \.parentID)
        var pending = roots.filter(ids.contains)
        var result = Set<UUID>()
        while let id = pending.popLast() {
            guard result.insert(id).inserted else { continue }
            for child in children[id] ?? [] { pending.append(child.id) }
        }
        return result
    }

    /// Private roles and all descendants, including disconnected cycles with a private ancestor.
    public static func privateFolderIDs(in folders: [NoteFolderInfo]) -> Set<UUID> {
        subtreeIDs(of: folders.filter { $0.role?.isPrivate == true }.map(\.id), in: folders)
    }

    /// Whether a note may be shown to the assistant: its kind is not private, it does not lie in a private folder and it is
    /// not held back by the lock. `isLocked` means "locked and not unlocked right now" (`NoteProtection.holdsBack`): a locked
    /// note is available to the assistant while the lock session is open, a private kind or folder never is.
    public static func mayLeaveDevice(kind: NoteKind, folderID: UUID?, privateFolderIDs: Set<UUID>, isLocked: Bool = false) -> Bool {
        guard !kind.isPrivate, !isLocked else { return false }
        if let folderID, privateFolderIDs.contains(folderID) { return false }
        return true
    }

    /// Whether a new folder may be created below `parentID` (`nil` is the top level).
    public static func canCreateFolder(under parentID: UUID?, in folders: [NoteFolderInfo]) -> Bool {
        (try? validateCreation(under: parentID, in: folders)) != nil
    }

    /// Checks that the destination exists, has a path to the top level and accepts subfolders.
    public static func validateCreation(under parentID: UUID?, in folders: [NoteFolderInfo]) throws {
        guard let parentID else { return }
        let index = foldersByID(folders)
        try validateParent(parentID, in: index)
        guard ancestry(of: parentID, in: index).depth != nil else { throw MoveError.unknownFolder }
    }

    /// Checks the destination's ancestry to reject cycles without rebuilding the tree.
    public static func validateMove(_ id: UUID, to parentID: UUID?, in folders: [NoteFolderInfo]) throws {
        let index = foldersByID(folders)
        guard let folder = index[id] else { throw MoveError.unknownFolder }
        guard folder.role == nil else { throw MoveError.systemFolder }
        if let parentID {
            try validateParent(parentID, in: index)
            guard ancestry(of: parentID, in: index, excluding: id).depth != nil else { throw MoveError.cycle }
        }

        // Splitting a malformed private cycle can strip private ancestry from its folders.
        let source = ancestry(of: id, in: index)
        guard source.depth != nil || !source.isPrivate else { throw MoveError.cycle }
    }

    private static func validateParent(_ id: UUID, in folders: [UUID: NoteFolderInfo]) throws {
        guard let parent = folders[id] else { throw MoveError.unknownFolder }
        guard parent.role == nil else { throw MoveError.systemFolder }
    }

    // MARK: Names

    /// The trimmed name, or the reason it is not allowed: not empty, at most `nameLimit` characters, and unique
    /// among the folders below the same parent (ignoring case and accents). `excluding` is the folder being renamed.
    public static func validatedName(_ name: String, parentID: UUID?, in folders: [NoteFolderInfo],
                                     excluding: UUID? = nil) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw NameError.empty }
        guard trimmed.count <= nameLimit else { throw NameError.tooLong }
        let folded = SearchText.fold(trimmed)
        let clash = folders.contains { $0.id != excluding && $0.parentID == parentID && SearchText.fold($0.name) == folded }
        guard !clash else { throw NameError.duplicate }
        return trimmed
    }

    // MARK: Counts

    /// Notes per folder including the notes of all subfolders. `noteFolderIDs` holds the folder of each live note;
    /// `nil` stands for the default folder and is not counted here.
    public static func noteCounts(folders: [NoteFolderInfo], noteFolderIDs: [UUID?]) -> [UUID: Int] {
        let entries = displayEntries(folders, ordered: false)
        var direct: [UUID: Int] = [:]
        for case let id? in noteFolderIDs { direct[id, default: 0] += 1 }
        var totals = entries.map { direct[$0.folder.id, default: 0] }
        var counts: [UUID: Int] = [:]
        for index in entries.indices.reversed() {
            let total = totals[index]
            counts[entries[index].folder.id] = total
            if let parent = entries[index].parentIndex { totals[parent] += total }
        }
        return counts
    }

    // MARK: Retention

    /// Whether a note deleted at `deletedAt` is past the retention time at `now`.
    public static func isExpired(deletedAt: Date, now: Date, calendar: Calendar = .current) -> Bool {
        guard let limit = calendar.date(byAdding: .day, value: retentionDays, to: deletedAt) else { return false }
        return now >= limit
    }

    /// Days left before a deleted note is removed for good, at least 0.
    public static func daysLeft(deletedAt: Date, now: Date, calendar: Calendar = .current) -> Int {
        guard let limit = calendar.date(byAdding: .day, value: retentionDays, to: deletedAt) else { return 0 }
        let days = calendar.dateComponents([.day], from: now, to: limit).day ?? 0
        return max(0, days)
    }
}

/// What the order of a list of notes is based on.
public enum NoteSortOrder: String, Sendable, CaseIterable {
    case modified, created, title
}

/// The fields of a note that decide its place in a list.
public struct NoteSortKey: Sendable {
    public let isPinned: Bool
    public let createdAt: Date
    public let updatedAt: Date
    public let title: String

    public init(isPinned: Bool, createdAt: Date, updatedAt: Date, title: String) {
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.title = title
    }
}

extension NoteSortOrder {
    /// Pinned notes always come first. Dates sort newest first, titles alphabetically; ties fall back to the change date.
    /// `reversed` turns the order inside the pinned and the unpinned notes around (oldest first, "Z bis A"); pinned
    /// notes stay on top.
    public func precedes(_ first: NoteSortKey, _ second: NoteSortKey, reversed: Bool = false) -> Bool {
        if first.isPinned != second.isPinned { return first.isPinned }
        return reversed ? ordered(second, first) : ordered(first, second)
    }

    private func ordered(_ first: NoteSortKey, _ second: NoteSortKey) -> Bool {
        switch self {
        case .modified:
            return first.updatedAt > second.updatedAt
        case .created:
            if first.createdAt != second.createdAt { return first.createdAt > second.createdAt }
            return first.updatedAt > second.updatedAt
        case .title:
            let order = first.title.localizedStandardCompare(second.title)
            if order != .orderedSame { return order == .orderedAscending }
            return first.updatedAt > second.updatedAt
        }
    }

    /// The date a list sorted this way is grouped by; `nil` for the title order, which has no date groups.
    public func groupingDate(of key: NoteSortKey) -> Date? {
        switch self {
        case .modified: key.updatedAt
        case .created: key.createdAt
        case .title: nil
        }
    }
}
