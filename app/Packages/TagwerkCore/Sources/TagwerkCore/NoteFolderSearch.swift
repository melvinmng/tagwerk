import Foundation

/// Folder paths use the same separator in the overview, destination picker and share sheet.
public struct NoteFolderSearch: Sendable {
    private static let separator = " › "

    public struct Match: Identifiable, Sendable {
        public var id: UUID { node.id }
        public let node: NoteFolderNode
        public let path: String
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

    /// Nil keeps the complete overview. A nonempty query searches only branches made up of user folders.
    public func ownMatches(in tree: [NoteFolderNode]) -> [Match]? {
        guard !query.isEmpty else { return nil }

        var results: [Match] = []
        func visit(_ nodes: [NoteFolderNode], parents: [String]) {
            for node in nodes where node.folder.role == nil {
                let names = parents + [node.folder.name]
                let path = names.joined(separator: Self.separator)
                if matches(path) {
                    results.append(Match(node: node, path: path))
                }
                visit(node.children, parents: names)
            }
        }
        visit(tree, parents: [])
        return results
    }
}
