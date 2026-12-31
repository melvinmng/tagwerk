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
        var catalog = FocusProfileCatalog()
        var selections: [UUID: UUID] = [:]
        var preference = Preference()

        init() {}

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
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
    private let file: URL?
    private var index = Index()
    private(set) var unreadable = false
    var catalog: FocusProfileCatalog { index.catalog }

    var usesFocusFilter: Bool { index.preference.filterID != nil && !index.preference.overridden }
    var preferred: FocusProfile? { catalog.profiles.first { $0.id == index.preference.selectedID } }

    var controlProfiles: ControlFocusProfiles {
        ControlFocusProfiles(profiles: catalog.profiles.map { .init(id: $0.id, name: $0.name) },
                             selectedID: index.preference.selectedID)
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
        var next = index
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
        guard next.preference != index.preference else { return }
        try commit(next)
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

    func selectionID(for profile: FocusProfile) -> UUID? {
        guard catalog.profiles.contains(profile) else { return nil }
        return index.selections[profile.id]
    }

    /// Imported profiles cannot opt into a restriction. Keep existing local choices only for retained identities.
    func replaceCatalog(_ incoming: FocusProfileCatalog) throws {
        let catalog = try incoming.validated()
        let retained = Set(catalog.profiles.map(\.id))
        var next = index
        next.catalog = catalog
        next.selections = index.selections.filter { retained.contains($0.key) }
        next.preference.retain(retained)
        try commit(next)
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
        publishControls()
    }
}
