import Foundation

/// Folder paths use the same separator in the overview, destination picker and share sheet.
public struct NoteFolderSearch: Sendable {
    private static let separator = " › "

    public struct Match: Identifiable, Sendable {
        public var id: UUID { node.id }
        public let node: NoteFolderNode
        public var path: String { NoteFolderSearch.path(node) }
    }

    public let query: String

    public init(_ text: String) {
        query = Self.normalized(text)
    }

    private static func normalized(_ text: String) -> String {
        text.split { $0 == "/" || $0 == "›" }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: separator)
    }

    public func matches(_ path: String) -> Bool {
        if query.isEmpty || path.localizedStandardContains(query) { return true }
        // A separator is also valid inside a name. Keep the original spelling in the result.
        return query.contains(Self.separator) && Self.normalized(path).localizedStandardContains(query)
    }

    public static func path(_ folder: NoteFolderInfo, in folders: [UUID: NoteFolderInfo]) -> String {
        var names = [folder.name]
        var visited = Set([folder.id])
        var parent = folder.parentID
        while let id = parent, visited.insert(id).inserted, let ancestor = folders[id] {
            names.append(ancestor.name)
            parent = ancestor.parentID
        }
        return names.reversed().joined(separator: separator)
    }

    public static func path(_ node: NoteFolderNode) -> String {
        node.pathComponents.joined(separator: separator)
    }

    /// Nil keeps the complete overview. A nonempty query searches only branches made up of user folders.
    public func ownMatches(in tree: [NoteFolderNode]) -> [Match]? {
        guard !query.isEmpty else { return nil }
        return matchingNodes(in: tree, onlyOwnFolders: true).map { Match(node: $0) }
    }

    /// Matches any visible branch, including system folders in destination pickers.
    public func matchingIDs(in tree: [NoteFolderNode]) -> Set<UUID> {
        guard !query.isEmpty else { return Set(tree.flatMap(\.flattened).map(\.id)) }
        return Set(matchingNodes(in: tree, onlyOwnFolders: false).map(\.id))
    }

    private func matchingNodes(in tree: [NoteFolderNode], onlyOwnFolders: Bool) -> [NoteFolderNode] {
        // A new hit can span at most this many folder names. Inherited hits need no further matching.
        let windowSize = query.split(separator: "›").count
        let isPathQuery = windowSize > 1
        var results: [NoteFolderNode] = []
        for root in tree {
            var names: [String] = []
            var normalizedNames: [String] = []
            var ancestors: [(matched: Bool, blocked: Bool, hasNormalizedName: Bool)] = []
            for node in root.flattened {
                while ancestors.count >= node.depth, let previous = ancestors.popLast() {
                    names.removeLast()
                    if previous.hasNormalizedName { normalizedNames.removeLast() }
                }

                let name = node.folder.name
                let normalized = isPathQuery ? Self.normalized(name) : ""
                names.append(name)
                if !normalized.isEmpty { normalizedNames.append(normalized) }

                let blocked = ancestors.last?.blocked == true || (onlyOwnFolders && node.folder.role != nil)
                var matched = false
                if !blocked {
                    matched = ancestors.last?.matched == true ||
                        names.suffix(windowSize).joined(separator: Self.separator).localizedStandardContains(query)
                    if !matched && isPathQuery {
                        matched = normalizedNames.suffix(windowSize).joined(separator: Self.separator).localizedStandardContains(query)
                    }
                }
                ancestors.append((matched, blocked, !normalized.isEmpty))
                if matched { results.append(node) }
            }
        }
        return results
    }
}
