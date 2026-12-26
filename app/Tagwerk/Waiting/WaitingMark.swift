import Foundation
import SwiftData
import TagwerkCore

/// A waiting mark of a task (Tagwerk only; never written to the source).
/// Schema rule: later attributes must be optional or have a default value.
@Model
final class WaitingMark {
    /// `TaskID.key`: "local:<uuid>", "reminders:<calendarItemIdentifier>", "github:<issue node id>".
    @Attribute(.unique) var taskKey: String
    /// Display name of the person; empty when nobody is named.
    var personName: String = ""
    /// Persisted under its original name for migration. Applies to dependency follow-ups from both remote sources.
    var isGitHubFollowUp: Bool = false
    /// Positive values track the deadline. Zero pins a GitHub override, nil also supports legacy records.
    var leadDays: Int?
    /// `FriendRecord.id` when the person was picked from "Freunde"; the name stays when the friend is deleted.
    var friendID: UUID?
    /// What the user is waiting for.
    var note: String = ""
    /// Follow-up day; all three `nil` means no follow-up date.
    var followUpYear: Int?
    var followUpMonth: Int?
    var followUpDay: Int?
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// Snapshot for a mark whose task left the lists.
    var title: String = ""
    var containerName: String = ""
    var urlString: String?
    /// Set when the task was first missing from a completely loaded source or left the lists in Tagwerk.
    var detachedSince: Date?
    /// Why the task left the lists, when that was known at the time (`WaitingDetachedReason.rawValue`); `nil` = unknown.
    var detachedReasonRaw: String?
    /// Detail of the reason, for instance "@mira".
    var detachedDetail: String = ""

    init(taskKey: String, createdAt: Date = .now) {
        self.taskKey = taskKey
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }

    var followUp: PlanDay? {
        get {
            guard let followUpYear, let followUpMonth, let followUpDay else { return nil }
            return PlanDay(year: followUpYear, month: followUpMonth, day: followUpDay)
        }
        set {
            followUpYear = newValue?.year
            followUpMonth = newValue?.month
            followUpDay = newValue?.day
        }
    }
}

/// Why a task with a waiting mark left the user's lists.
enum WaitingDetachedReason: String, Sendable, Hashable, CaseIterable {
    case handedOver
    case noProject
    case doneInSelection
}

/// A value copy of a `WaitingMark` that views and models read; it carries every field, so `restore` can bring a mark back unchanged.
struct WaitingMarkValue: Sendable, Hashable {
    var taskKey: String
    var personName: String
    var friendID: UUID?
    var note: String
    var followUp: PlanDay?
    var createdAt: Date
    var updatedAt: Date
    var title: String
    var containerName: String
    var urlString: String?
    var detachedSince: Date?
    var detachedReason: WaitingDetachedReason?
    var detachedDetail: String
    /// The day the mark was set, in the calendar of the store that built this value.
    var since: PlanDay
    var isGitHubFollowUp = false
    var leadDays: Int?

    var isDetached: Bool { detachedSince != nil }

    var taskID: TaskID? { TaskID(key: taskKey) }

    var url: URL? { urlString.flatMap(URL.init(string:)) }

    var info: WaitingInfo {
        WaitingInfo(personName: personName, note: note, followUp: followUp, since: since, isGitHubFollowUp: isGitHubFollowUp)
    }
}
