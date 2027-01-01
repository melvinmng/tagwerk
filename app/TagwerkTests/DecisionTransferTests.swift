import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct DecisionTransferTests {
    static func card(project: DecisionLinks.Project? = .local) -> DecisionCard {
        DecisionCard(id: UUID(), createdAt: Date(timeIntervalSinceReferenceDate: 820_000_000.625),
                     question: "Synthetic question", options: ["One", "Two"], choice: 1,
                     assumptions: "Synthetic assumptions", confidence: 75, prediction: "Synthetic prediction",
                     reviewDay: PlanDay(year: 2028, month: 2, day: 29),
                     links: DecisionLinks(project: project, localTaskID: UUID(), calculationID: UUID()))
    }

    static func review(_ occurred: Bool) -> DecisionReview {
        DecisionReview(completedAt: Date(timeIntervalSinceReferenceDate: 850_000_000),
                       occurred: occurred, result: "Synthetic result", lessons: "Synthetic lessons")
    }

    @Test func portableArchiveRetainsMissingReferencesAndReattachesOnlyMatchingDeviceLinks() throws {
        let local = Self.card(project: .remindersList("device-only-list"))
        var reviewed = local
        reviewed.review = Self.review(true)
        let project = Self.card(project: .gitHubProject("P01"))
        let archive = DecisionArchive(decisionsModuleEnabled: false, records: [DecisionBackup(reviewed), DecisionBackup(project)])
        let bytes = try JSONEncoder().encode(archive)
        let text = String(decoding: bytes, as: UTF8.self)
        for key in ["device-only-list", "decisionLockEnabled", "unlocked", "pendingDayKey"] {
            #expect(!text.contains(key))
        }
        let decoded = try JSONDecoder().decode(DecisionArchive.self, from: bytes)
        #expect(try decoded.validatedCards() == [reviewed.replacingProject(nil), project])
        #expect(decoded.records[0].retainingLocalLink(from: local) == reviewed)
        #expect(decoded.records[0].retainingLocalLink(from: Self.card(project: .remindersList("other"))) == reviewed.replacingProject(nil))
        let rows = try DecisionCloud.rows(for: decoded.records)
        #expect(rows.values.allSatisfy { !String(decoding: $0, as: UTF8.self).contains("device-only-list") })
        #expect(try DecisionCloud.rows(for: DecisionCloud.records(in: rows)) == rows)
    }

    @Test func duplicateInvalidNewerAndNonportableCardsAreRejected() throws {
        let card = Self.card()
        let value = DecisionBackup(card)
        var archive = DecisionArchive(decisionsModuleEnabled: true, records: [value, value])
        #expect(throws: DecisionBackup.Failure.invalid) { try archive.validatedCards() }
        var invalid = card
        invalid.review = DecisionReview(completedAt: card.createdAt, occurred: true, result: "", lessons: "Example")
        archive.records = [DecisionBackup(invalid)]
        #expect(throws: DecisionBackup.Failure.invalid) { try archive.validatedCards() }
        archive.records = [value]
        archive.records[0].version = 2
        #expect(throws: DecisionBackup.Failure.newerVersion(2)) { try archive.validatedCards() }
        let key = DecisionCloud.prefix + card.id.uuidString
        let newer = try JSONEncoder().encode(archive.records[0])
        #expect(throws: CloudFailure.newerVersion) { try DecisionCloud.records(in: [key: newer]) }
        let wrongKey = DecisionCloud.prefix + UUID().uuidString
        let bytes = try JSONEncoder().encode(value)
        #expect(throws: CloudFailure.invalidData) { try DecisionCloud.records(in: [wrongKey: bytes]) }
        let foreign = try JSONEncoder().encode(["card": card.replacingProject(.remindersList("foreign"))])
        var object = try #require(JSONSerialization.jsonObject(with: foreign) as? [String: Any])
        object["version"] = 1
        let injected = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        let row = try JSONDecoder().decode(DecisionBackup.self, from: injected)
        #expect(throws: DecisionBackup.Failure.invalid) { try row.validated() }
        #expect(throws: CloudFailure.invalidData) { try DecisionCloud.records(in: [key: injected]) }
        #expect(throws: CloudFailure.invalidData) { try DecisionCloud.records(in: ["settings/decisionLockEnabled": Data()]) }
    }

    @Test func olderSnapshotsAndCheckpointsPreserveNewOptInAndNeverInferMassDeletion() throws {
        let key = DecisionCloud.preference
        let defaults = [key: Data("false".utf8)]
        let optedIn = [key: Data("true".utf8)]
        var baseline: CloudRows? = [:]
        let migrated = try DecisionCloud.migrate(remote: [:], local: optedIn, baseline: &baseline, defaults: defaults)
        #expect(migrated == optedIn)
        #expect(baseline == defaults.mapValues(CloudSnapshot.digest))
        guard case .merged(let merged) = CloudMerge.merge(local: defaults, remote: optedIn, baseline: baseline, defaults: defaults)
        else { Issue.record("An old checkpoint must accept the new preference."); return }
        #expect(merged == optedIn)
        let rows = try DecisionCloud.rows(for: [DecisionBackup(Self.card())])
        baseline = rows.mapValues(CloudSnapshot.digest)
        #expect(throws: CloudFailure.invalidData) {
            try DecisionCloud.migrate(remote: [:], local: rows, baseline: &baseline, defaults: defaults)
        }
    }

    @Test func concurrentReviewsAndDeletionRequireFreshContentFreeChoices() throws {
        let card = Self.card()
        let baseline = try DecisionCloud.rows(for: [DecisionBackup(card)]).mapValues(CloudSnapshot.digest)
        var a = card
        var b = card
        a.review = Self.review(true)
        b.review = Self.review(false)
        let local = try DecisionCloud.rows(for: [DecisionBackup(a)])
        let remote = try DecisionCloud.rows(for: [DecisionBackup(b)])
        guard case .needsReview(let review) = CloudMerge.merge(local: local, remote: remote, baseline: baseline, defaults: [:])
        else { Issue.record("Concurrent reviews must conflict."); return }
        let item = try #require(review.items.first)
        #expect(item.title == String(localized: "Entscheidungen") && item.category == item.title)
        let resolution = CloudResolution(review: review, choice: .remote)
        guard case .needsReview(let deleted) = CloudMerge.merge(local: [:], remote: remote, baseline: baseline,
                                                              defaults: [:], resolution: resolution)
        else { Issue.record("A stale choice must not resolve a deletion."); return }
        #expect(!deleted.matches(review))
        #expect(deleted.items.first?.localState == .deleted)
        guard case .merged(let chosen) = CloudMerge.merge(local: local, remote: remote, baseline: baseline,
                                                         defaults: [:], resolution: resolution)
        else { Issue.record("A reviewed choice should resolve."); return }
        #expect(chosen == remote)
    }

    @Test func changesToSeparateCardsMergeAndOmissionOnlyDeletesKnownRows() throws {
        var first = Self.card()
        var second = Self.card()
        let removed = Self.card()
        let independent = Self.card()
        let base = try DecisionCloud.rows(for: [first, second, removed].map(DecisionBackup.init))
        let originalSecond = second
        second.review = Self.review(false)
        let remote = try DecisionCloud.rows(for: [first, second, removed].map(DecisionBackup.init))
        first.review = Self.review(true)
        let local = try DecisionCloud.rows(for: [first, originalSecond, independent].map(DecisionBackup.init))
        let baseline = base.mapValues(CloudSnapshot.digest)
        guard case .merged(let merged) = CloudMerge.merge(local: local, remote: remote, baseline: baseline, defaults: [:])
        else { Issue.record("Independent changes should merge."); return }
        #expect(try DecisionCloud.rows(for: [first, second, independent].map(DecisionBackup.init)) == merged)
    }

    @Test func decisionSnapshotsReadInterimVersionsAndRequireProfileMarkers() throws {
        var rows = try DecisionCloud.rows(for: [DecisionBackup(Self.card())])
        rows["RecallDeckRecord/example"] = Data([1])
        let snapshot = CloudSnapshot(version: 3, rows: rows)
        #expect(try CloudSnapshot.decode(PropertyListEncoder().encode(snapshot)) == snapshot)
        let profiles = CloudSnapshot(version: 4, rows: rows, focusProfilesVersion: 1)
        #expect(try CloudSnapshot.decode(PropertyListEncoder().encode(profiles)) == profiles)
        let missingMarker = try PropertyListEncoder().encode(CloudSnapshot(version: 4, rows: rows))
        #expect(throws: CloudFailure.invalidData) { try CloudSnapshot.decode(missingMarker) }
        let current = CloudSnapshot.forSync(rows: rows, tracksPlaybooks: false, tracksProfiles: false)
        #expect(current.version == 5 && current.focusProfilesVersion == nil)
        #expect(try CloudSnapshot.decode(PropertyListEncoder().encode(current)) == current)
        for version in [1, 2, 6] {
            let bytes = try PropertyListEncoder().encode(CloudSnapshot(version: version, rows: rows))
            #expect(throws: CloudFailure.newerVersion) { try CloudSnapshot.decode(bytes) }
        }
        let legacy = CloudSnapshot(version: 2, rows: ["RecallDeckRecord/example": Data([1])])
        #expect(try CloudSnapshot.decode(PropertyListEncoder().encode(legacy)) == legacy)
    }
}
