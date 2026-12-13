import AppIntents
import Foundation
import TagwerkCore

/// A friend as the Shortcuts app and Siri see it: only the name, never notes, history or the lamp. Lives in the app target only; the
/// widget extension and the controls never get friends (unlike `HabitEntity`, which a control needs).
struct FriendEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Freund"
    static let defaultQuery = FriendEntityQuery()

    var id: UUID
    @Property(title: "Name") var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: LocalizedStringResource(stringLiteral: name)) }

    init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

/// Where the friends come from. The app installs the source at launch (the friends of the one model container); without it, for
/// instance in a process that has no app environment, there are none.
@MainActor
enum FriendEntitySource {
    /// `includePaused`: a saved shortcut keeps working for a person who is paused now, so resolving an id looks at everybody; the
    /// suggestions of the picker leave the paused people out.
    static var provider: (@MainActor (_ includePaused: Bool) -> [FriendEntity])?

    static func entities(includePaused: Bool) -> [FriendEntity] { provider?(includePaused) ?? [] }
}

struct FriendEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [FriendEntity] {
        FriendEntitySource.entities(includePaused: true).filter { identifiers.contains($0.id) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [FriendEntity] {
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return FriendEntitySource.entities(includePaused: false) }
        return FriendEntitySource.entities(includePaused: false).filter { $0.name.localizedStandardContains(needle) }
    }

    @MainActor
    func suggestedEntities() async throws -> [FriendEntity] {
        FriendEntitySource.entities(includePaused: false)
    }
}

/// The kind of entry the action writes; mirrors `FriendContactKind`.
enum FriendContactKindOption: String, AppEnum {
    case met, called, wrote

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Art des Kontakts"
    static let caseDisplayRepresentations: [FriendContactKindOption: DisplayRepresentation] = [
        .met: "Getroffen", .called: "Telefoniert", .wrote: "Geschrieben",
    ]

    var kind: FriendContactKind {
        switch self {
        case .met: .met
        case .called: .called
        case .wrote: .wrote
        }
    }
}

/// "Freund gesehen": writes a meeting (or a call, or a message) with a friend for today without opening the app. An action of the
/// Shortcuts app only: all ten App Shortcuts are used, so there is no spoken phrase (the owner decided on 2026-12-12; a shortcut made
/// from this action can be given a name for Siri in the Shortcuts app). There is no undo by voice; the entry can be deleted in the
/// history of the person.
struct LogFriendContactIntent: AppIntent {
    static let title: LocalizedStringResource = "Freund gesehen"
    static let description = IntentDescription("Hält ein Treffen, ein Telefonat oder eine Nachricht mit einem Freund für heute fest, ohne Tagwerk zu öffnen.")
    static let supportedModes: IntentModes = .background
    /// The names of friends are listed and spoken: the device has to be unlocked.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Wer?", requestValueDialog: "Wer?")
    var friend: FriendEntity

    @Parameter(title: "Art", default: .met)
    var kind: FriendContactKindOption

    @Dependency private var services: IntentServices

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = services.logFriendContact(id: friend.id, kind: kind.kind)
        return .result(dialog: IntentDialog(reply))
    }
}
