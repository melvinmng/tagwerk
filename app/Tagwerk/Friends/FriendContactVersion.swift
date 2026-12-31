import Foundation

enum FriendContactEditError: Error, Equatable {
    case deleted, changed, duplicate, future, unavailable
}

/// A value copy of the editable fields. Never rebase an open draft on a refreshed row.
struct FriendContactVersion: Equatable {
    let id: UUID
    let friendID: UUID
    let dayKey: String
    let kindRaw: String
    let note: String

    func checkedIndex<C: Collection>(in history: C) throws(FriendContactEditError) -> C.Index where C.Element == Self {
        guard let index = history.firstIndex(where: { $0.id == id && $0.friendID == friendID }) else {
            throw .deleted
        }
        guard history[index] == self else { throw .changed }
        return index
    }

    func wouldDuplicate(dayKey: String, kindRaw: String, in history: some Sequence<Self>) -> Bool {
        history.contains { $0.friendID == friendID && $0.id != id && $0.dayKey == dayKey && $0.kindRaw == kindRaw }
    }
}
