import AppIntents
import Foundation

/// Shared configuration for the system Focus filter and Control Center. Never contains a device selection.
struct FocusProfileEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Fokusprofil"
    static let defaultQuery = FocusProfileEntityQuery()

    let id: UUID
    @Property(title: "Name") var name: String

    init(_ profile: ControlFocusProfile) {
        id = profile.id
        name = profile.name
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

@MainActor
enum FocusProfileEntitySource {
    /// Installed by the app at launch. Only the extension needs the App Group fallback.
    static var profiles: (@MainActor () -> [ControlFocusProfile])?

    static func entities() -> [FocusProfileEntity] {
        let options = profiles?() ?? ControlState.live()?.focusProfiles().profiles ?? []
        return options.map(FocusProfileEntity.init)
    }
}

struct FocusProfileEntityQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [FocusProfileEntity] {
        FocusProfileEntitySource.entities().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async throws -> [FocusProfileEntity] {
        FocusProfileEntitySource.entities()
    }
}
