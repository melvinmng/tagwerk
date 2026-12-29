import Foundation
import TagwerkCore

/// The chips under the field "Zuständig" of the sheet "Warte auf …".
enum WaitingPersonSuggestions {
    struct Suggestion: Hashable {
        var name: String
        /// `FriendRecord.id` when the suggestion identifies one friend.
        var friendID: UUID?
        var accountLabel: String? = nil

        var label: String {
            [name, accountLabel].compactMap { $0 }.joined(separator: " · ")
        }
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
            if case .friend(let friendID) = link {
                let service = task.id.source == .jira ? "Jira" : "GitHub"
                return Suggestion(name: person.name, friendID: friendID, accountLabel: "\(service) · \(fallback)")
            }
            return Suggestion(name: person.name, friendID: nil)
        }
    }

    /// Recent names, friends, and other assignees in that order, filtered by the typed text and deduplicated by label.
    static func make(recent: [String], friends: [(id: UUID, name: String)], assignees: [String], viewer: String?, query: String,
                     limit: Int = WaitingPersonSuggestions.limit, remote: [Suggestion] = []) -> [Suggestion] {
        let friendsByName = Dictionary(grouping: friends, by: { normalizedName($0.name) })
            .mapValues { Set($0.map(\.id)) }
        var candidates = (recent + friends.map(\.name)).map { name in
            let ids = friendsByName[normalizedName(name)]
            return Suggestion(name: name, friendID: ids?.count == 1 ? ids?.first : nil)
        }
        let remoteCandidates = remote.map { person in
            let hasNameCollision = (friendsByName[normalizedName(person.name)]?.count ?? 0) > 1
            return Suggestion(name: person.name, friendID: person.friendID,
                              accountLabel: hasNameCollision ? person.accountLabel : nil)
        }
        // Account labels can also collide (for example, two Jira assignees with the same display name).
        let remoteIDsByLabel = Dictionary(grouping: remoteCandidates, by: { normalizedName($0.label) })
            .mapValues { Set($0.map(\.friendID)) }
        candidates += remoteCandidates.filter { remoteIDsByLabel[normalizedName($0.label)]?.count == 1 }
        let viewerLogin = viewer?.lowercased()
        candidates += assignees.filter { $0.lowercased() != viewerLogin }.map { Suggestion(name: "@\($0)", friendID: nil) }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        var result: [Suggestion] = []
        for var candidate in candidates {
            candidate.name = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !candidate.name.isEmpty else { continue }
            let label = candidate.label
            // The @ marks a GitHub suggestion for display. An earlier suggestion with the same spelling takes precedence.
            let key = (label.hasPrefix("@") ? String(label.dropFirst()) : label).lowercased()
            guard !key.isEmpty else { continue }
            if !needle.isEmpty, !label.localizedCaseInsensitiveContains(needle) { continue }
            // An exact label match is already in the field.
            if !needle.isEmpty, label.caseInsensitiveCompare(needle) == .orderedSame { continue }
            guard seen.insert(key).inserted else { continue }
            result.append(candidate)
            if result.count >= limit { break }
        }
        return result
    }

    private static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
