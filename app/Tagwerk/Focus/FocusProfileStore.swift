import Foundation
import Observation

/// An atomic index points to immutable device selections. Only the catalog crosses devices.
@MainActor
@Observable
final class FocusProfileStore {
    enum Selection {
        case manual(UUID?)
        case control(UUID, enabled: Bool)
        case focusFilter(UUID?)
    }

    /// The system filter temporarily overlays the device default. A manual change during a Focus wins
    /// until iOS reports a different filter, including across relaunches and repeated deliveries.
    private struct Preference: Codable, Equatable {
        var manualID: UUID?
        var filterID: UUID?
        var overridden = false
        var selectedID: UUID? { overridden ? manualID : filterID ?? manualID }

        mutating func choose(_ id: UUID?) {
            manualID = id
            overridden = filterID != nil
        }

        mutating func retain(_ ids: Set<UUID>) {
            if let manualID, !ids.contains(manualID) { self.manualID = nil }
            if let filterID, !ids.contains(filterID) { self.filterID = nil }
            if filterID == nil { overridden = false }
        }
    }

    private struct Index: Codable {
        // A replacement index must not inherit the previous file's deletion history.
        // Legacy indexes and their checkpoints both lack this identifier.
        var generation: UUID? = UUID()
        var catalog = FocusProfileCatalog()
        var selections: [UUID: UUID] = [:]
        var preference = Preference()

        init() {}

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            generation = try values.decodeIfPresent(UUID.self, forKey: .generation)
            catalog = try values.decode(FocusProfileCatalog.self, forKey: .catalog).validated()
            // Damaged device references do not prevent a timer from using the portable settings.
            let local = (try? values.decode([UUID: UUID].self, forKey: .selections)) ?? [:]
            let known = Set(catalog.profiles.map(\.id))
            selections = local.filter { known.contains($0.key) }
            preference = (try? values.decode(Preference.self, forKey: .preference)) ?? Preference()
            preference.retain(known)
        }
    }

    @ObservationIgnored private var controlState: ControlState?
    @ObservationIgnored private var reloader: ControlReloading?
    @ObservationIgnored var catalogDidChange: (@MainActor () -> Void)?
    private let file: URL?
    private var index: Index?
    private(set) var unreadable = false
    var generation: UUID? { index?.generation }
    var catalog: FocusProfileCatalog { index?.catalog ?? .init() }
    private var preference: Preference { index?.preference ?? .init() }

    var usesFocusFilter: Bool { preference.filterID != nil && !preference.overridden }
    var preferred: FocusProfile? { catalog.profiles.first { $0.id == preference.selectedID } }

    var controlProfiles: ControlFocusProfiles {
        ControlFocusProfiles(profiles: catalog.profiles.map { .init(id: $0.id, name: $0.name) },
                             selectedID: preference.selectedID)
    }

    func connectControls(state: ControlState?, reloader: ControlReloading?) {
        controlState = state
        self.reloader = reloader
        publishControls()
    }

    private func publishControls() {
        if controlState?.writeFocusProfiles(controlProfiles) == true {
            reloader?.reloadControls(ofKind: ControlKind.focusProfile)
        }
    }

    /// Validate against the private catalog, never the extension's cache. Selection does not touch a running timer.
    func select(_ selection: Selection) throws {
        guard var next = index else { return }
        switch selection {
        case .control(let id, let enabled):
            guard catalog.profiles.contains(where: { $0.id == id }),
                  enabled != (id == next.preference.selectedID) else { return }
            next.preference.choose(enabled ? id : nil)
        case .manual(let id):
            if let id, !catalog.profiles.contains(where: { $0.id == id }) { return }
            next.preference.choose(id)
        case .focusFilter(let id):
            if let id, !catalog.profiles.contains(where: { $0.id == id }) { return }
            guard id != next.preference.filterID else { return }
            next.preference.filterID = id
            next.preference.overridden = false
        }
        guard next.preference != preference else { return }
        try commit(next)
    }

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

    /// Omit a missing catalog from backups. Only a stored empty catalog can clear profiles.
    func portableCatalog() throws -> FocusProfileCatalog? {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        return index?.catalog
    }

    func matchesCheckpoint(generation: UUID?) -> Bool {
        guard let index else { return false }
        return index.generation == generation
    }

    func selectionID(for profile: FocusProfile) -> UUID? {
        guard catalog.profiles.contains(profile) else { return nil }
        return index?.selections[profile.id]
    }

    /// Keep a device choice only for an unchanged profile. The undo stays in memory because
    /// neither a safety copy nor a cloud snapshot can restore local selection identifiers.
    @discardableResult
    func replaceCatalog(_ incoming: FocusProfileCatalog) throws -> (@MainActor () throws -> Void)? {
        try incoming.validateImport()
        let previous = index
        guard try portableCatalog() != incoming else { return nil }
        let original = Dictionary(uniqueKeysWithValues: catalog.profiles.map { ($0.id, $0) })
        let unchanged = Set(incoming.profiles.filter { original[$0.id] == $0 }.map(\.id))
        var next = previous ?? Index()
        next.catalog = incoming
        next.selections = next.selections.filter { unchanged.contains($0.key) }
        next.preference.retain(Set(incoming.profiles.map(\.id)))
        try commit(next)
        return { try self.commit(previous) }
    }

    @discardableResult
    func save(_ draft: FocusProfile, selectionID: UUID?) throws -> FocusProfile {
        let profile = try draft.normalized()
        var next = index ?? Index()
        if let position = next.catalog.profiles.firstIndex(where: { $0.id == profile.id }) {
            next.catalog.profiles[position] = profile
        } else {
            next.catalog.profiles.append(profile)
        }
        next.selections[profile.id] = selectionID
        try commit(next)
        return profile
    }

    private func commit(_ next: Index?) throws {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        if let file, let next {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } else if let file {
            // Undoing a first import must restore absence, including across relaunches.
            try FileManager.default.removeItem(at: file)
        }
        let changed = index?.catalog != next?.catalog
        index = next
        publishControls()
        if changed { catalogDidChange?() }
    }
}
