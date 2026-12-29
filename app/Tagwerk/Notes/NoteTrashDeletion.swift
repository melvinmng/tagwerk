import Foundation

/// A confirmation refers to one stay in the trash, even if a note is restored and trashed again.
struct NoteTrashDeletion {
    enum Scope {
        case all
        case selected(Set<UUID>)
    }

    private let dates: [UUID: Date]
    var ids: Dictionary<UUID, Date>.Keys { dates.keys }

    init?(visible: [(id: UUID, deletedAt: Date?)], scope: Scope, isSearching: Bool) {
        if case .all = scope, isSearching { return nil }
        var dates: [UUID: Date] = [:]
        for (id, deletedAt) in visible {
            guard let deletedAt else { continue }
            if case .selected(let selection) = scope, !selection.contains(id) { continue }
            dates[id] = deletedAt
        }
        self.init(dates: dates)
    }

    private init?(dates: [UUID: Date]) {
        guard !dates.isEmpty else { return nil }
        self.dates = dates
    }

    /// Neither a broader search nor new trash entries may extend a pending confirmation.
    func restricted(to visible: [(id: UUID, deletedAt: Date?)]) -> Self? {
        var remaining: [UUID: Date] = [:]
        for (id, deletedAt) in visible where contains(id: id, deletedAt: deletedAt) {
            remaining[id] = deletedAt
        }
        return Self(dates: remaining)
    }

    func contains(id: UUID, deletedAt: Date?) -> Bool {
        guard let deletedAt else { return false }
        return dates[id] == deletedAt
    }
}
