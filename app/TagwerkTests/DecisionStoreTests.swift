import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct DecisionStoreTests {
    let container: ModelContainer
    let settings: AppSettings
    let modules: ModuleController
    let authenticator = FakeDeviceOwnerAuthenticator()
    let lock: DecisionLock
    let store: DecisionStore
    let now = Date(timeIntervalSinceReferenceDate: 820_000_000)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        modules = ModuleController(settings: settings, context: container.mainContext)
        lock = DecisionLock(settings: settings, authenticator: authenticator)
        store = DecisionStore(container: container, lock: lock)
    }

    private func card(day: Int = 1, seconds: TimeInterval = 0) -> DecisionCard {
        DecisionCard(id: UUID(), createdAt: now.addingTimeInterval(seconds), question: "Test route?",
                     options: ["River", "Hill"], choice: 0, assumptions: "Dry", confidence: 80,
                     prediction: "Back by noon", reviewDay: PlanDay(year: 2027, month: 1, day: day),
                     links: DecisionLinks(project: .local, localTaskID: UUID(), calculationID: UUID()))
    }

    @Test func optInRetainsContentAndOrdersHistoryAndPendingDatesIndependently() throws {
        modules.classifyInitialInstall(freshInstall: false)
        #expect(!modules.isEnabled(.decisions))
        let first = card()
        let next = card(day: 2, seconds: 1)
        #expect(throws: DecisionStoreError.unavailable) { try store.create(first) }
        modules.confirmOnboardingSelection([.decisions])
        try store.create(first)
        try store.create(next)
        #expect(throws: DecisionStoreError.conflict) { try store.create(first) }
        #expect(modules.hasData(for: .decisions))
        #expect(try store.cards() == [next, first])
        #expect(try store.pendingReviews().map(\.id) == [first.id, next.id])
        modules.setEnabled(false, for: .decisions)
        #expect(throws: DecisionStoreError.unavailable) { try store.cards() }
        #expect(try store.pendingReviews().isEmpty)
        modules.setEnabled(true, for: .decisions)
        #expect(try store.cards() == [next, first])
    }

    @Test func reviewIsAtomicAndStaleSnapshotsCannotOverwriteOrDeleteIt() throws {
        settings.decisionsModuleEnabled = true
        let original = card()
        var changes = 0
        store.onChange = { changes += 1 }
        try store.create(original)
        let incomplete = DecisionReview(completedAt: now, occurred: false, result: "", lessons: "Test")
        #expect(throws: DecisionStoreError.invalid) { try store.complete(original, with: incomplete) }
        #expect(try store.cards() == [original])
        let review = DecisionReview(completedAt: now, occurred: false, result: "Late", lessons: "Plan ahead")
        try store.complete(original, with: review)
        #expect(throws: DecisionStoreError.conflict) { try store.complete(original, with: review) }
        #expect(throws: DecisionStoreError.conflict) { try store.delete(original) }
        #expect(try store.pendingReviews().isEmpty)
        var completed = original
        completed.review = review
        #expect(try store.cards() == [completed])
        try store.delete(completed)
        #expect(try store.cards().isEmpty)
        #expect(changes == 3)
    }

    @Test func stagingRejectsDuplicateIDsAndRebuildsPendingDatesFromValidatedContent() throws {
        let open = card()
        var closed = card(day: 2)
        closed.review = DecisionReview(completedAt: now, occurred: true, result: "On time", lessons: "Repeat")
        #expect(throws: DecisionStoreError.conflict) { try DecisionRecord.validatedRecords(for: [open, open]) }
        let records = try DecisionRecord.validatedRecords(for: [open, closed])
        #expect(try records.map { try $0.card() } == [open, closed])
        #expect(records.compactMap(\.pendingDayKey) == ["2027-01-01"])
        #expect(try container.mainContext.fetchCount(FetchDescriptor<DecisionRecord>()) == 0)
    }

    @Test func routinePreviewIsNeutralEvenWhenProtectedSessionIsOpenOrEmpty() async throws {
        let original = card()
        let scope = DecisionReviewScope.morning(original.reviewDay)
        let calendar = testCalendar()
        #expect(store.preview(for: scope, calendar: calendar) == .disabled)
        settings.decisionsModuleEnabled = true
        #expect(store.preview(for: scope, calendar: calendar) == .rows([]))
        try store.create(original)
        #expect(store.preview(for: scope, calendar: calendar) == .rows([
            .init(id: original.id, question: original.question, day: original.reviewDay, reviewed: false)
        ]))
        settings.decisionLockEnabled = true
        #expect(store.preview(for: scope, calendar: calendar) == .protected)
        #expect(await lock.authenticate())
        #expect(store.preview(for: scope, calendar: calendar) == .protected)
        try store.delete(original)
        #expect(store.preview(for: scope, calendar: calendar) == .protected)
    }

    @Test func lockGuardsReadsWritesAndBadgesButAllowsNeutralDates() async throws {
        settings.decisionsModuleEnabled = true
        let original = card()
        try store.create(original)
        #expect(await lock.authenticate(settingProtectionTo: true))
        lock.lockNow()
        #expect(!modules.hasData(for: .decisions))
        #expect(throws: DecisionStoreError.unavailable) { try store.cards() }
        #expect(throws: DecisionStoreError.unavailable) { try store.delete(original) }
        #expect(try store.pendingReviews() == [DecisionReviewDate(id: original.id, day: original.reviewDay)])
        authenticator.passcode = false
        #expect(!(await lock.authenticate()))
        #expect(!lock.canRead)
        authenticator.passcode = true
        #expect(await lock.authenticate())
        #expect(try store.cards() == [original])
        authenticator.result = false
        #expect(!(await lock.authenticate(settingProtectionTo: false)))
        #expect(lock.enabled)
    }

    @Test func closingTheSessionInvalidatesAnOutstandingDeviceCheck() async {
        settings.decisionsModuleEnabled = true
        settings.decisionLockEnabled = true
        authenticator.holds = true
        let attempt = Task { await lock.authenticate() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while authenticator.waitingCount == 0 && ContinuousClock.now < deadline { await Task.yield() }
        #expect(authenticator.waitingCount == 1)
        lock.lockNow()
        authenticator.release()
        let answer = await attempt.value
        #expect(!answer)
        #expect(!lock.canRead)
    }

    @Test func unsupportedOrCorruptPayloadsAreNeverTreatedAsAnEmptyStore() throws {
        settings.decisionsModuleEnabled = true
        let context = container.mainContext
        let record = try DecisionRecord(card: card())
        context.insert(record)
        record.formatVersion = 2
        try context.save()
        #expect(throws: DecisionStoreError.unsupportedVersion) { try store.cards() }
        #expect(throws: DecisionStoreError.unsupportedVersion) { try store.pendingReviews() }
        record.formatVersion = 1
        record.pendingDayKey = "2027-02-29"
        try context.save()
        #expect(throws: DecisionStoreError.invalid) { try store.pendingReviews() }
        #expect(throws: DecisionStoreError.invalid) { try store.cards() }
        record.payload = Data([0])
        try context.save()
        #expect(throws: DecodingError.self) { try store.cards() }
        #expect(try context.fetchCount(FetchDescriptor<DecisionRecord>()) == 1)
    }

    @Test func reopeningDiskStorePreservesCardsAndProtectionButNeverTheSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("decisions.store")
        let original = card()
        for pass in 0...2 {
            try autoreleasepool {
                let disk = try ModelContainerFactory.make(url: url)
                let preferences = try AppSettings.current(in: disk.mainContext)
                let session = DecisionLock(settings: preferences, authenticator: authenticator)
                let repository = DecisionStore(container: disk, lock: session)
                if pass == 0 {
                    preferences.decisionsModuleEnabled = true
                    try repository.create(original)
                    preferences.decisionLockEnabled = true
                    try disk.mainContext.save()
                }
                #expect(!session.canRead)
                #expect(session.enabled)
                #expect(try repository.pendingReviews().map(\.id) == [original.id])
            }
        }
    }
}
