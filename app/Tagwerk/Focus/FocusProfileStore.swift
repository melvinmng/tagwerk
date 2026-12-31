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

    @ObservationIgnored var catalogDidChange: (@MainActor () -> Void)?
    private let file: URL?
    private var index = Index()
    private(set) var unreadable = false
    var catalog: FocusProfileCatalog { index.catalog }

    /// The local index includes selection identifiers. Exclude its directory before moving
    /// the original file so atomic rewrites cannot drop the backup exclusion.
    static func deviceStore(in support: URL) -> FocusProfileStore {
        let manager = FileManager.default
        var directory = support.appending(path: "FocusProfiles", directoryHint: .isDirectory)
        let original = support.appending(path: "FocusProfiles.json")
        let destination = directory.appending(path: "index.json")
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            if manager.fileExists(atPath: original.path), !manager.fileExists(atPath: destination.path) {
                try manager.moveItem(at: original, to: destination)
            }
            return FocusProfileStore(file: destination)
        } catch {
            let store = FocusProfileStore()
            store.unreadable = true
            return store
        }
    }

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

    /// An unreadable index is not evidence that the user deleted every profile.
    func portableCatalog() throws -> FocusProfileCatalog {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        return catalog
    }

    func selectionID(for profile: FocusProfile) -> UUID? {
        guard catalog.profiles.contains(profile) else { return nil }
        return index.selections[profile.id]
    }

    /// Keep a device choice only for an unchanged profile. The undo stays in memory because
    /// neither a safety copy nor a cloud snapshot can restore local selection identifiers.
    @discardableResult
    func replaceCatalog(_ incoming: FocusProfileCatalog) throws -> (@MainActor () throws -> Void)? {
        try incoming.validateImport()
        let previous = index
        guard try portableCatalog() != incoming else { return nil }
        let original = Dictionary(uniqueKeysWithValues: previous.catalog.profiles.map { ($0.id, $0) })
        let unchanged = Set(incoming.profiles.filter { original[$0.id] == $0 }.map(\.id))
        var next = index
        next.catalog = incoming
        next.selections = index.selections.filter { unchanged.contains($0.key) }
        try commit(next)
        return { try self.commit(previous) }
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
        let changed = index.catalog != next.catalog
        index = next
        if changed { catalogDidChange?() }
    }
}
