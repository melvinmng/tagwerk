import GitHubKit
import TagwerkCore

/// Turns the stored GitHub catalog into the candidates of the search for repositories and projects.
enum GitHubTargetSearch {
    /// Repositories first (in the order of the catalog, the most recently pushed first), then the projects (by number). A project has
    /// no owner of its own in the catalog; the owners of its linked repositories stand in for it.
    static func items(from catalog: GitHubCatalog) -> [GitHubTargetSearchItem] {
        let repositories = catalog.repositories.map { fullName -> GitHubTargetSearchItem in
            let parts = owner(of: fullName)
            return GitHubTargetSearchItem(kind: .repository, targetID: fullName, title: parts.name, ownerText: parts.owner)
        }
        let projects = catalog.projects.map { project -> GitHubTargetSearchItem in
            var owners: [String] = []
            for repository in project.repositories {
                let name = owner(of: repository).owner
                if !name.isEmpty, !owners.contains(name) { owners.append(name) }
            }
            return GitHubTargetSearchItem(kind: .project, targetID: project.id, title: project.title,
                                          ownerText: owners.joined(separator: ", "), projectNumber: project.number)
        }
        return repositories + projects
    }

    private static func owner(of fullName: String) -> (owner: String, name: String) {
        guard let slash = fullName.firstIndex(of: "/") else { return ("", fullName) }
        return (String(fullName[..<slash]), String(fullName[fullName.index(after: slash)...]))
    }

    /// A missing catalog is retryable only while credentials still exist. An empty catalog is a successful read.
    @MainActor
    static func source(provider: any GitHubDirectory,
                       hasCredentials: @escaping @MainActor () async throws -> Bool) -> @MainActor () async -> [GitHubTargetSearchItem]? {
        {
            if let stored = provider.storedCatalog { return items(from: stored) }
            if let catalog = await provider.catalog(maxAge: 0) { return items(from: catalog) }
            // An unreadable keychain can recover. Only confirmed sign-out suppresses the retry.
            if (try? await hasCredentials()) == false { return [] }
            return nil
        }
    }
}
