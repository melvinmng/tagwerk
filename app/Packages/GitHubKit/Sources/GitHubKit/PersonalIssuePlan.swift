import Foundation
import TagwerkCore

/// Personal day bounds, separate from Project fields and actual calendar assignments.
public struct PersonalIssuePlan: Codable, Equatable, Sendable {
    public let start: PlanDay?
    public let due: PlanDay?

    public init?(start: PlanDay?, due: PlanDay?) {
        if let start, let due, start > due { return nil }
        self.start = start
        self.due = due
    }
}

@MainActor
public protocol PersonalIssuePlanStore {
    func plans(viewerID: String) throws -> [String: PersonalIssuePlan]
    func set(_ plan: PersonalIssuePlan?, viewerID: String, issueID: String) throws
}

public struct GitHubInboxIssue: Identifiable, Sendable {
    public var id: String { item.id.rawValue }
    public let item: TaskItem
    public let personalPlan: PersonalIssuePlan?
    public let projects: [TaskContainer]
    public let listedInProject: Bool
    public var needsProject: Bool { projects.isEmpty }
}
