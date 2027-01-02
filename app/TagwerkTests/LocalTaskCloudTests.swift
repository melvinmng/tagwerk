import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct LocalTaskCloudTests {
    @Test func newLinksAreReviewedTogetherAndAChangedDecisionInvalidatesTheChoice() throws {
        var card = DecisionTransferTests.card()
        let id = try #require(card.links.localTaskID)
        let taskKey = LocalTaskBackup.modelName + "/" + id.uuidString
        let decisionKey = DecisionCloud.prefix + card.id.uuidString
        let before = [taskKey: Data(#"{"title":"Exercise"}"#.utf8)]
        let baseline = before.mapValues(CloudSnapshot.digest)
        func goal(source: TaskSource) throws -> StudyGoalBackup {
            let item = TaskID(source: source, rawValue: id.uuidString.lowercased())
            let unit = StudyUnit(title: "Private unit", sources: [.task(item)], initialMinutes: 30, reviewMinutes: 5)
            let goal = StudyGoal(title: "Private exam", exam: .manual(card.reviewDay), units: [unit])
            return try StudyGoalBackup(StudyGoalArchive(goal: goal))
        }
        let linked = try goal(source: .local)
        let independent = try goal(source: .reminders)
        var remote = before
        remote[linked.cloudKey] = linked.payload
        remote[independent.cloudKey] = independent.payload
        remote[decisionKey] = try DecisionCloud.rows(for: [DecisionBackup(card)])[decisionKey]

        func merge(_ resolution: CloudResolution? = nil) throws -> CloudMerge {
            let keys = try LocalTaskCloud.linkedConflicts(local: [:], remote: remote, baseline: baseline)
            return CloudMerge.merge(local: [:], remote: remote, baseline: baseline, defaults: [:],
                                    resolution: resolution, linkedConflicts: keys)
        }
        guard case .needsReview(let review) = try merge() else {
            Issue.record("The new references must conflict with the deletion.")
            return
        }
        #expect(Set(review.items.map(\.key)) == [taskKey, linked.cloudKey, decisionKey])
        #expect(review.items.filter { $0.key != taskKey }.allSatisfy { $0.title == $0.category })
        card.review = DecisionTransferTests.review(true)
        remote[decisionKey] = try DecisionCloud.rows(for: [DecisionBackup(card)])[decisionKey]
        guard case .needsReview(let updated) = try merge(CloudResolution(review: review, choice: .local)),
              !updated.matches(review) else {
            Issue.record("A stale choice must not delete a newly reviewed decision.")
            return
        }
        guard case .merged(let deleted) = try merge(CloudResolution(review: updated, choice: .local)),
              case .merged(let kept) = try merge(CloudResolution(review: updated, choice: .remote)) else {
            Issue.record("Both choices must resolve the reviewed conflict.")
            return
        }
        #expect(deleted == [independent.cloudKey: independent.payload])
        #expect(kept == remote)
        let acknowledged = kept.mapValues(CloudSnapshot.digest)
        #expect(try LocalTaskCloud.linkedConflicts(local: kept, remote: deleted, baseline: acknowledged).isEmpty)
        #expect(try LocalTaskCloud.linkedConflicts(local: deleted, remote: kept, baseline: nil).isEmpty)
    }
}
