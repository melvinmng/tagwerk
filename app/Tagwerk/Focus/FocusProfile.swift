import Foundation
import TagwerkCore

/// Portable values only. Device permissions, selection identifiers and tokens are never part of this type.
struct FocusProfile: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var timer: FocusTimerSettings
    var defaultLoad: CognitiveLoad?
    var sources: Set<TaskSource> = []
    var labels: Set<String> = []
    var projectKeys: Set<String> = []

    init(id: UUID = UUID(), name: String = "", timer: FocusTimerSettings = .init()) {
        self.id = id
        self.name = name
        self.timer = timer.clamped
    }

    var choice: FocusStartChoice { timer.isPomodoro ? .pomodoro : .minutes(timer.workMinutes) }

    /// Alternatives within a group, intersection across groups. A task may belong to multiple boards.
    func matches(_ item: TaskItem) -> Bool {
        guard !item.isCompleted, sources.isEmpty || sources.contains(item.id.source),
              projectKeys.isEmpty || !projectKeys.isDisjoint(with: ProjectProgressReference.keys(of: item)) else { return false }
        return labels.isEmpty || (item.labels ?? []).contains { candidate in
            labels.contains { $0.caseInsensitiveCompare(candidate) == .orderedSame }
        }
    }

    func normalized() throws -> Self {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !copy.name.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        copy.timer = timer.clamped
        return copy
    }
}

/// Backup and cloud adapters exchange this catalog through FocusProfileStore.catalog and replaceCatalog.
struct FocusProfileCatalog: Codable, Equatable, Sendable {
    var profiles: [FocusProfile] = []

    func validated() throws -> Self {
        guard Set(profiles.map(\.id)).count == profiles.count else { throw CocoaError(.fileReadCorruptFile) }
        return Self(profiles: try profiles.map { try $0.normalized() })
    }
}

/// The local snapshot for one running session. An explicit profile without a selection always means no shield.
struct FocusProfileRun: Codable, Equatable, Sendable {
    let name: String
    let load: CognitiveLoad?
    let selectionID: UUID?
}
