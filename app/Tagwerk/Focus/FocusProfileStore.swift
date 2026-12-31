import Foundation
import Observation

/// An atomic index points to immutable device selections. Only the catalog crosses devices.
@MainActor
@Observable
final class FocusProfileStore {
    private struct Index: Codable {
        var catalog: FocusProfileCatalog
        var selections: [UUID: UUID]

        init(catalog: FocusProfileCatalog = .init(), selections: [UUID: UUID] = [:]) {
            self.catalog = catalog
            self.selections = selections
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            catalog = try values.decode(FocusProfileCatalog.self, forKey: .catalog).validated()
            // Damaged device references do not prevent a timer from using the portable settings.
            let local = (try? values.decode([UUID: UUID].self, forKey: .selections)) ?? [:]
            let known = Set(catalog.profiles.map(\.id))
            selections = local.filter { known.contains($0.key) }
        }
    }

    private let file: URL?
    private var index = Index()
    private(set) var unreadable = false
    var catalog: FocusProfileCatalog { index.catalog }

    /// An omitted URL keeps hosted tests and previews in memory.
    init(file: URL? = nil) {
        self.file = file
        guard let file else { return }
        do {
            index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return
        } catch {
            unreadable = true
        }
    }

    func selectionID(for profile: FocusProfile) -> UUID? {
        guard catalog.profiles.contains(profile) else { return nil }
        return index.selections[profile.id]
    }

    /// Imported profiles cannot opt into a restriction. Keep existing local choices only for retained identities.
    func replaceCatalog(_ incoming: FocusProfileCatalog) throws {
        let catalog = try incoming.validated()
        let retained = Set(catalog.profiles.map(\.id))
        try commit(Index(catalog: catalog, selections: index.selections.filter { retained.contains($0.key) }))
    }

    @discardableResult
    func save(_ draft: FocusProfile, selectionID: UUID?) throws -> FocusProfile {
        let profile = try draft.normalized()
        var next = index
        if let position = next.catalog.profiles.firstIndex(where: { $0.id == profile.id }) {
            next.catalog.profiles[position] = profile
        } else {
            next.catalog.profiles.append(profile)
        }
        next.selections[profile.id] = selectionID
        try commit(next)
        return profile
    }

    private func commit(_ next: Index) throws {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        index = next
    }
}
