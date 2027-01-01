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

    private enum CodingKeys: String, CodingKey {
        case id, name, timer, defaultLoad, sources, labels, projectKeys
    }

    /// Cloud baselines compare bytes. Sorting JSON object keys alone does not stabilize sets.
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(timer, forKey: .timer)
        try values.encodeIfPresent(defaultLoad, forKey: .defaultLoad)
        try values.encode(sources.sorted { $0.rawValue < $1.rawValue }, forKey: .sources)
        try values.encode(labels.sorted(), forKey: .labels)
        try values.encode(projectKeys.sorted(), forKey: .projectKeys)
    }

    var choice: FocusStartChoice { timer.isPomodoro ? .pomodoro : .minutes(timer.workMinutes) }

    var taskFilter: FocusTaskFilter {
        FocusTaskFilter(sources: sources, labels: labels, projectKeys: projectKeys)
    }

    func matches(_ item: TaskItem) -> Bool { taskFilter.matches(item) }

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

    /// Imports must already be valid. Repairing a damaged timer would change the reviewed values.
    func validateImport() throws {
        guard try validated() == self else { throw CocoaError(.fileReadCorruptFile) }
    }

    func validated() throws -> Self {
        guard Set(profiles.map(\.id)).count == profiles.count else { throw CocoaError(.fileReadCorruptFile) }
        return Self(profiles: try profiles.map { try $0.normalized() })
    }
}

/// The same predicate drives the start picker and the session's task list.
struct FocusTaskFilter: Codable, Equatable, Sendable {
    let sources: Set<TaskSource>
    let labels: Set<String>
    let projectKeys: Set<String>

    var isEmpty: Bool { sources.isEmpty && labels.isEmpty && projectKeys.isEmpty }

    /// Alternatives within a group, intersection across groups. A task may belong to multiple boards.
    func matches(_ item: TaskItem) -> Bool {
        guard !item.isCompleted, sources.isEmpty || sources.contains(item.id.source),
              projectKeys.isEmpty || !projectKeys.isDisjoint(with: ProjectProgressReference.keys(of: item)) else { return false }
        return labels.isEmpty || (item.labels ?? []).contains { candidate in
            labels.contains { $0.caseInsensitiveCompare(candidate) == .orderedSame }
        }
    }
}

/// The local snapshot for one running session. An explicit profile without a selection always means no shield.
struct FocusProfileRun: Codable, Equatable, Sendable {
    let name: String
    let load: CognitiveLoad?
    let selectionID: UUID?
    /// Older sessions and profiles without task criteria leave the manual controls in place.
    let taskFilter: FocusTaskFilter?

    init(name: String, load: CognitiveLoad?, selectionID: UUID?, taskFilter: FocusTaskFilter? = nil) {
        self.name = name
        self.load = load
        self.selectionID = selectionID
        self.taskFilter = taskFilter?.isEmpty == false ? taskFilter : nil
    }
}
