import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct StudyGoalBackupTests {
    static func sample() throws -> StudyGoalArchive {
        let day = PlanDay(year: 2028, month: 5, day: 10)
        let unit = StudyUnit(title: "Unit A", prompt: "Question", initialMinutes: 30, reviewMinutes: 5)
        let goal = StudyGoal(title: "Exam A", exam: .manual(day), units: [unit])
        var archive = try StudyGoalArchive(goal: goal)
        try archive.record(.init(unitID: unit.id, day: PlanDay(year: 2028, month: 4, day: 30), rating: .again))
        return archive
    }

    @Test func bytesRemainStableAcrossRepeatedBackupAndCloudReads() throws {
        let original = try Self.sample()
        let value = try StudyGoalBackup(original)
        let once = try JSONDecoder().decode(StudyGoalBackup.self, from: JSONEncoder().encode(value))
        let rows = [once.cloudKey: once.payload, "settings/other": Data()]
        let twice = try #require(StudyGoalBackup.decodeRows(rows).first)
        #expect(try twice.archive() == original)
        #expect(try StudyGoalBackup(twice.archive()) == value)
        #expect(try StudyGoalBackup.decodeRows(["settings/other": Data()]).isEmpty)
    }

    @Test func taskScopesParticipateInLocalTaskReferenceChecks() throws {
        let id = UUID()
        let original = try Self.sample()
        var goal = original.goal
        goal.scopes = [.task(TaskID(source: .local, rawValue: id.uuidString.lowercased()))]
        let value = try StudyGoalBackup(original.editing(goal))
        #expect(try value.linkedLocalTaskIDs() == [id])
        #expect(try value.archive().answers == original.answers)
        #expect(CloudSnapshot.usesLearning([value.cloudKey: value.payload]))
    }

    @Test func damagedMiskeyedAndFutureRowsFailBeforeImport() throws {
        let value = try StudyGoalBackup(Self.sample())
        for key in ["StudyGoalRecord", "StudyGoalRecord/", "StudyGoalRecord/\(UUID())", value.cloudKey + "/extra"] {
            #expect(throws: StudyGoalArchive.Failure.invalidGoal) { try StudyGoalBackup.decodeRows([key: value.payload]) }
        }
        #expect(throws: DecodingError.self) { try StudyGoalBackup.decodeRows([value.cloudKey: Data()]) }
        #expect(throws: StudyGoalArchive.Failure.unsupportedVersion) {
            try StudyGoalBackup.decodeRows([value.cloudKey: Data(#"{"version":3}"#.utf8)])
        }
        #expect(throws: StudyGoalArchive.Failure.duplicateID) { try StudyGoalBackup.validate([value, value]) }
    }

    @MainActor
    @Test func cloudAdapterDistinguishesFutureArchivesFromDamagedRows() throws {
        let value = try StudyGoalBackup(Self.sample())
        let restored = try CloudLocalStore.studyGoals(from: [value.cloudKey: value.payload])
        #expect(restored == [value])
        #expect(throws: CloudFailure.newerVersion) {
            try CloudLocalStore.studyGoals(from: [value.cloudKey: Data(#"{"version":3}"#.utf8)])
        }
        #expect(throws: CloudFailure.invalidData) {
            try CloudLocalStore.studyGoals(from: [value.cloudKey: Data()])
        }
    }

    @Test func aLegacySnapshotDoesNotEraseLocalGoalsAndIndependentGoalsMerge() throws {
        let local = try StudyGoalBackup(Self.sample())
        let other = try StudyGoalBackup(Self.sample())
        let oldRows = ["settings/existing": Data([1])]
        var here = oldRows
        here[local.cloudKey] = local.payload
        let baseline = oldRows.mapValues(CloudSnapshot.digest)
        guard case .merged(let upgraded) = CloudMerge.merge(local: here, remote: oldRows, baseline: baseline, defaults: [:]) else {
            Issue.record("An earlier snapshot should accept a new goal.")
            return
        }
        #expect(upgraded == here)
        var remote = oldRows
        remote[other.cloudKey] = other.payload
        guard case .merged(let combined) = CloudMerge.merge(local: here, remote: remote, baseline: baseline, defaults: [:]) else {
            Issue.record("Independent goals must merge.")
            return
        }
        #expect(try StudyGoalBackup.decodeRows(combined).count == 2)
        guard case .merged(let afterDelete) = CloudMerge.merge(local: combined, remote: remote,
                                                              baseline: combined.mapValues(CloudSnapshot.digest), defaults: [:]) else {
            Issue.record("A deletion with an unchanged counterpart must propagate.")
            return
        }
        #expect(afterDelete == remote)
    }

    @Test func concurrentAnswersRequireReviewAndANewDeletionInvalidatesTheChoice() throws {
        let value = try Self.sample()
        let original = try StudyGoalBackup(value)
        func rows(_ rating: RecallRating) throws -> CloudRows {
            var next = value
            try next.record(.init(unitID: value.goal.units[0].id, day: value.answers[0].day, rating: rating))
            return [original.cloudKey: try StudyGoalBackup(next).payload]
        }
        let local = try rows(.easy)
        let remote = try rows(.hard)
        let baseline = [original.cloudKey: CloudSnapshot.digest(original.payload)]
        guard case .needsReview(let review) = CloudMerge.merge(local: local, remote: remote, baseline: baseline, defaults: [:]) else {
            Issue.record("Conflicting answers require a choice.")
            return
        }
        #expect(review.items.count == 1)
        #expect(!review.items[0].title.contains(value.goal.title))
        let resolution = CloudResolution(review: review, choice: .remote)
        guard case .needsReview(let changed) = CloudMerge.merge(local: local, remote: [:], baseline: baseline,
                                                               defaults: [:], resolution: resolution) else {
            Issue.record("A previous choice must not remove a changed goal.")
            return
        }
        #expect(changed.items.first?.remoteState == .deleted)
        guard case .merged(let chosen) = CloudMerge.merge(local: local, remote: remote, baseline: baseline,
                                                         defaults: [:], resolution: resolution) else {
            Issue.record("An unchanged reviewed version should apply.")
            return
        }
        #expect(chosen == remote)
    }

    @Test func aCrossGoalCollisionIsRejectedEvenWhenBothSnapshotsWereValid() throws {
        let first = try Self.sample()
        let goal = StudyGoal(title: "Exam B", exam: first.goal.exam, units: first.goal.units)
        let second = try StudyGoalArchive(goal: goal, answers: first.answers)
        let a = try StudyGoalBackup(first)
        let b = try StudyGoalBackup(second)
        #expect(throws: StudyGoalArchive.Failure.duplicateID) {
            try StudyGoalBackup.decodeRows([a.cloudKey: a.payload, b.cloudKey: b.payload])
        }
    }
}
