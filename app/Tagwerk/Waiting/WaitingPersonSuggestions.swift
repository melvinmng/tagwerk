import Foundation
import TagwerkCore

/// The chips under the field "Zuständig" of the sheet "Warte auf …".
enum WaitingPersonSuggestions {
    struct Suggestion: Hashable {
        var name: String
        /// `FriendRecord.id` when the name is a friend's.
        var friendID: UUID?
    }

    static let limit = 8

    @MainActor
    static func remotePeople(_ task: TaskItem?, viewer: String?, jiraAccount: String?,
                             links: [String: RemoteContactLink], friends: FriendsStore) -> [Suggestion] {
        guard let task, task.id.source.isRemote else { return [] }
        let cloud = String(task.id.rawValue.prefix { $0 != ":" })
        return (task.assignees ?? []).compactMap { id -> Suggestion? in
            let key: String
            let fallback: String
            if task.id.source == .jira {
                guard id != jiraAccount, let name = task.assigneeNames[id],
                      let jiraKey = RemoteContactAccount.jiraKey(cloud: cloud, accountID: id) else { return nil }
                key = jiraKey
                fallback = name
            } else {
                guard id.lowercased() != viewer?.lowercased() else { return nil }
                key = id.lowercased()
                fallback = "@" + id
            }
            guard let link = links[key], let person = link.resolve(in: friends) else {
                return Suggestion(name: fallback, friendID: nil)
            }
            if case .friend(let friendID) = link { return Suggestion(name: person.name, friendID: friendID) }
            return Suggestion(name: person.name, friendID: nil)
        }
    }

    /// Names used before (newest first), then the friends, then the other assignees of the issue as "@login", without duplicates
    /// (case-insensitive, the first one stays), filtered by the text typed so far. The viewer is not offered as an assignee.
    static func make(recent: [String], friends: [(id: UUID, name: String)], assignees: [String], viewer: String?, query: String,
                     limit: Int = WaitingPersonSuggestions.limit, remote: [Suggestion] = []) -> [Suggestion] {
        // A name used before that is also a friend's name keeps the link to the friend.
        let friendIDs = Dictionary(friends.map { ($0.name.lowercased(), $0.id) }, uniquingKeysWith: { first, _ in first })
        var candidates = recent.map { Suggestion(name: $0, friendID: friendIDs[$0.lowercased()]) }
        candidates += friends.map { Suggestion(name: $0.name, friendID: $0.id) }
        candidates += remote
        let viewerLogin = viewer?.lowercased()
        candidates += assignees.filter { $0.lowercased() != viewerLogin }.map { Suggestion(name: "@\($0)", friendID: nil) }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        var result: [Suggestion] = []
        for candidate in candidates {
            let name = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
            // The @ marks a GitHub suggestion for display. An earlier suggestion with the same spelling takes precedence.
            let key = (name.hasPrefix("@") ? String(name.dropFirst()) : name).lowercased()
            guard !key.isEmpty else { continue }
            if !needle.isEmpty, !name.localizedCaseInsensitiveContains(needle) { continue }
            // A name that was typed in full is not offered again.
            if !needle.isEmpty, name.caseInsensitiveCompare(needle) == .orderedSame { continue }
            guard seen.insert(key).inserted else { continue }
            result.append(Suggestion(name: name, friendID: candidate.friendID))
            if result.count >= limit { break }
        }
        return result
    }
}
