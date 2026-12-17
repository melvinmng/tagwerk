import Foundation

/// What a task row needs to know about its waiting mark.
public struct WaitingInfo: Sendable, Hashable {
    /// Display name of the person; empty when nobody is named.
    public var personName: String
    public var note: String
    /// Follow-up day; `nil` means the mark has no follow-up date.
    public var followUp: PlanDay?
    /// Day the mark was set.
    public var since: PlanDay
    public var isGitHubFollowUp: Bool

    public init(personName: String, note: String, followUp: PlanDay?, since: PlanDay, isGitHubFollowUp: Bool = false) {
        self.isGitHubFollowUp = isGitHubFollowUp
        self.personName = personName
        self.note = note
        self.followUp = followUp
        self.since = since
    }
}

/// Where a task stands relative to its waiting mark.
public enum WaitingState: Sendable, Hashable {
    /// No mark.
    case none
    /// The task rests: neither the follow-up day nor its own due day is reached.
    case dormant
    /// The follow-up day is today or earlier.
    case followUpDue
    /// The task waits, its own due day is reached, the follow-up day is not.
    case dueReached
}

/// A follow-up the notification plan reminds of.
public struct FollowUpReminder: Sendable, Hashable {
    public var taskID: TaskID
    public var title: String
    public var day: PlanDay
    public var since: PlanDay
    public var personName: String

    public init(taskID: TaskID, title: String, day: PlanDay, since: PlanDay, personName: String) {
        self.taskID = taskID
        self.title = title
        self.day = day
        self.since = since
        self.personName = personName
    }
}

/// Pure rules of the waiting mark. Days are compared as calendar days; the time of a due date does not matter.
public enum WaitingRule {
    /// Quick choices for the follow-up date, in days from today.
    public static let quickFollowUpDays = [1, 3, 7, 14]
    /// Allowed range of the preselected follow-up distance in days (0 = no follow-up date).
    public static let allowedDefaultDays = 0...30

    /// State of a task that carries a mark. Checked in this order: follow-up day reached, own due day reached, otherwise dormant.
    /// A due time of today counts from the start of the day.
    public static func state(followUp: PlanDay?, due: DueDate?, today: PlanDay) -> WaitingState {
        if let followUp, followUp <= today { return .followUpDue }
        if let due, PlanDay(due) <= today { return .dueReached }
        return .dormant
    }

    /// State of a task with an optional mark; `.none` without a mark.
    public static func state(of info: WaitingInfo?, due: DueDate?, today: PlanDay) -> WaitingState {
        guard let info else { return .none }
        let current = state(followUp: info.followUp, due: due, today: today)
        // A linked contact has a reminder, but the task stays in its original queues.
        return info.isGitHubFollowUp && current == .dormant ? .none : current
    }

    /// Whether a task can carry a mark: open and not repeating.
    public static func canWait(isCompleted: Bool, isRecurring: Bool) -> Bool {
        !isCompleted && !isRecurring
    }

    /// Order of the section for due follow-ups: the longest overdue first, ties in the order given.
    public static func followUpOrder<T>(_ rows: [T], followUp: (T) -> PlanDay?) -> [T] {
        ordered(rows, followUp: followUp)
    }

    /// Order of the section for resting tasks: the earliest follow-up first, rows without a date last, ties in the order given.
    public static func dormantOrder<T>(_ rows: [T], followUp: (T) -> PlanDay?) -> [T] {
        ordered(rows, followUp: followUp)
    }

    /// Calendar days the task has been waited on; never negative.
    public static func waitedDays(since: PlanDay, today: PlanDay, calendar: Calendar) -> Int {
        max(0, since.days(to: today, calendar: calendar))
    }

    /// Earliest day first, no day last; the index keeps the sort stable.
    private static func ordered<T>(_ rows: [T], followUp: (T) -> PlanDay?) -> [T] {
        rows.enumerated().sorted { lhs, rhs in
            switch (followUp(lhs.element), followUp(rhs.element)) {
            case let (left?, right?):
                if left != right { return left < right }
                return lhs.offset < rhs.offset
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }
}
