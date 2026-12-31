import Foundation

/// Origin of a task.
public enum TaskSource: String, Sendable, Hashable, Codable, CaseIterable {
    case reminders, github, jira, local

    public var isRemote: Bool { self == .github || self == .jira }
}

/// Stable identity of a task across reloads: the source plus the source's own identifier.
public struct TaskID: Sendable, Hashable, Codable {
    public let source: TaskSource
    public let rawValue: String

    /// Stable string form "<source>:<rawValue>" for storage and drag & drop.
    public var key: String { "\(source.rawValue):\(rawValue)" }

    public init?(key: String) {
        guard let separator = key.firstIndex(of: ":"),
              let source = TaskSource(rawValue: String(key[..<separator])) else { return nil }
        self.init(source: source, rawValue: String(key[key.index(after: separator)...]))
    }

    public init(source: TaskSource, rawValue: String) {
        self.source = source
        self.rawValue = rawValue
    }
}

/// Grouping a task belongs to, such as a reminder list, a repository or "Lokal".
public struct TaskContainer: Sendable, Hashable, Codable {
    public let id: String
    public let name: String
    public let colorHex: String?

    public init(id: String, name: String, colorHex: String?) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }
}

/// Fields the editor can show and change. A source lists only the fields it supports.
public enum TaskField: Sendable, Hashable, Codable {
    case title, notes, due, priority, estimate, container, labels, recurrence, assignees, status, parent
}

/// Status of a task in one sub-container (for GitHub: the Status field of one Project).
/// `options` lists the stages of that sub-container in its own order, including the finishing stage.
public struct SubContainerStatus: Hashable, Sendable {
    public let subContainerID: String
    public let subContainerName: String
    /// Current stage; `nil` when the item has no value yet.
    public var current: String?
    public let options: [String]
    /// Whether the user may change the status (readable foreign boards may be read-only).
    public let isWritable: Bool
    /// Values of this placement only. The issue's consolidated fields may come from other projects.
    public let due: DueDate?
    public let estimateMinutes: Int?

    public init(subContainerID: String, subContainerName: String, current: String?, options: [String], isWritable: Bool,
                due: DueDate? = nil, estimateMinutes: Int? = nil) {
        self.subContainerID = subContainerID
        self.subContainerName = subContainerName
        self.current = current
        self.options = options
        self.isWritable = isWritable
        self.due = due
        self.estimateMinutes = estimateMinutes
    }
}

/// An independent board metric such as story points. Only time estimates feed the calendar.
public struct BoardEstimate: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public var value: Double?
    public var isWritable: Bool

    public init(id: String, name: String, value: Double?, isWritable: Bool) {
        self.id = id
        self.name = name
        self.value = value
        self.isWritable = isWritable
    }
}

/// Repository issue state is independent of the status of each Project placement.
public enum GitHubCloseReason: String, Sendable, Hashable {
    case completed = "COMPLETED"
    case notPlanned = "NOT_PLANNED"
}

/// Source-independent view of a task.
public struct TaskItem: Identifiable, Sendable, Hashable {
    /// Lower bound for planning, independent of a day assignment and any calendar block.
    public var earliestStartDay: PlanDay?
    public let id: TaskID
    public var title: String
    public var notes: String?
    public var due: DueDate?
    public var priority: Priority?
    public var estimateMinutes: Int?
    public var boardEstimates: [BoardEstimate] = []
    public var isCompleted: Bool
    public var gitHubCloseReason: GitHubCloseReason?
    public var container: TaskContainer
    public var url: URL?
    /// Opaque change marker of the source, compared before every write.
    public var version: String
    public var editableFields: Set<TaskField>
    /// Secondary groupings, such as the GitHub Projects an issue belongs to.
    public var subContainers: [TaskContainer]
    /// Labels, for sources that have them (GitHub); `nil` otherwise.
    public var labels: [String]?
    /// Parent issue (GitHub sub-issues), used for epic deadlines.
    public var epic: EpicInfo?
    /// True for GitHub issues labelled `epic`.
    public var isEpic: Bool
    /// Repetition of the task (reminders only in stage 1); its `start` follows the due date.
    public var recurrence: Recurrence?
    /// Assigned logins in the order of the source (GitHub); `nil` for sources without assignment.
    public var assignees: [String]?

    /// Missing assignment data is different from an explicit empty list.
    public var isUnassignedGitHubIssue: Bool { id.source == .github && assignees?.isEmpty == true }

    /// Status per sub-container (GitHub Projects), one entry per placement; empty for other sources and
    /// for issues without a Project.
    public var statuses: [SubContainerStatus]
    /// Direct open dependencies only. An empty list means no visible assignee.
    public var blockerLogins: [String]?
    /// Opaque local lookup keys aligned with the visible blockers. Never use these for a remote assignment.
    public var blockerContactKeys: [String?] = []
    public var openBlockerReferences: [String]?
    /// A native priority can carry more information than the five planning ranks.
    public var priorityID: String?
    public var priorityName: String?
    public var parentKey: String?
    public var assigneeNames: [String: String] = [:]
    public var canToggleCompletion = true

    public var jiraKey: String? { id.source == .jira ? url?.lastPathComponent : nil }

    public init(
        id: TaskID, title: String, notes: String?, due: DueDate?, priority: Priority?,
        estimateMinutes: Int?, isCompleted: Bool, container: TaskContainer, url: URL?,
        version: String, editableFields: Set<TaskField>,
        subContainers: [TaskContainer] = [], labels: [String]? = nil, epic: EpicInfo? = nil, isEpic: Bool = false,
        recurrence: Recurrence? = nil, assignees: [String]? = nil, statuses: [SubContainerStatus] = [], blockerLogins: [String]? = nil, openBlockerReferences: [String]? = nil
    ) {
        self.statuses = statuses
        self.blockerLogins = blockerLogins
        self.openBlockerReferences = openBlockerReferences
        self.recurrence = recurrence
        self.assignees = assignees
        self.epic = epic
        self.isEpic = isEpic
        self.id = id
        self.title = title
        self.notes = notes
        self.due = due
        self.priority = priority
        self.estimateMinutes = estimateMinutes
        self.isCompleted = isCompleted
        self.container = container
        self.url = url
        self.version = version
        self.editableFields = editableFields
        self.subContainers = subContainers
        self.labels = labels
    }
}

/// Input for creating a task in a source.
public struct TaskDraft: Sendable, Hashable {
    public var title: String
    public var notes: String?
    public var due: DueDate?
    public var priority: Priority?
    public var estimateMinutes: Int?
    public var boardEstimates: [BoardEstimate] = []
    /// Target container; `nil` lets the source pick its default.
    public var containerID: String?
    /// Secondary targets, such as the GitHub Projects of a new issue.
    public var subContainerIDs: [String]
    /// Repetition of the new task; requires a due date.
    public var recurrence: Recurrence?
    /// People to assign; `nil` is the default of the source (GitHub: the signed-in user), `[]` is no one.
    public var assignees: [String]?
    /// Initial stage in every target sub-container; `nil` lets the source choose its default.
    public var startStatus: String?
    public var issueTypeID: String?
    public var parentKey: String?
    public var priorityID: String?
    public var labels: [String] = []
    /// Values requested by the source’s current creation form, keyed by field ID.
    public var creationFields: [String: String] = [:]

    public init(title: String, notes: String? = nil, due: DueDate? = nil, priority: Priority? = nil,
                estimateMinutes: Int? = nil, containerID: String? = nil, subContainerIDs: [String] = [],
                recurrence: Recurrence? = nil, assignees: [String]? = nil, startStatus: String? = nil) {
        self.startStatus = startStatus
        self.recurrence = recurrence
        self.assignees = assignees
        self.subContainerIDs = subContainerIDs
        self.title = title
        self.notes = notes
        self.due = due
        self.priority = priority
        self.estimateMinutes = estimateMinutes
        self.containerID = containerID
    }
}
