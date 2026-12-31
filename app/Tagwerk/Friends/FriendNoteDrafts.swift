import Foundation

/// Only edited notes live here. The store outlives the detail page, including a back swipe.
struct FriendNoteDrafts {
    struct Conflict: Equatable {
        let mine: String
        let saved: String
    }

    enum Choice { case mine, saved }

    private struct Draft {
        let original: String
        var text: String
        var needsChoice = false
    }

    private var drafts: [UUID: Draft] = [:]

    func text(for id: UUID, saved: String) -> String {
        drafts[id]?.text ?? saved
    }

    mutating func edit(_ id: UUID, displayed: String, text: String) {
        let original = drafts[id]?.original ?? displayed
        drafts[id] = text == original ? nil : Draft(original: original, text: text)
    }

    func conflict(for id: UUID, saved: String) -> Conflict? {
        guard let draft = drafts[id], draft.text != saved,
              draft.needsChoice || draft.original != saved else { return nil }
        return Conflict(mine: draft.text, saved: saved)
    }

    /// Return a write only once, even when focus loss and disappearance both fire.
    mutating func finish(_ id: UUID, saved: String?) -> String? {
        guard let draft = drafts[id] else { return nil }
        guard let saved, saved != draft.text else {
            discard(id)
            return nil
        }
        guard conflict(for: id, saved: saved) == nil else {
            drafts[id]?.needsChoice = true
            return nil
        }
        discard(id)
        return draft.text
    }

    /// A choice applies only to the pair of texts the person actually saw.
    mutating func resolve(_ id: UUID, shown: Conflict, choice: Choice, saved: String) -> String? {
        guard conflict(for: id, saved: saved) == shown else { return nil }
        discard(id)
        return choice == .mine ? shown.mine : nil
    }

    mutating func discard(_ id: UUID) {
        drafts[id] = nil
    }
}
