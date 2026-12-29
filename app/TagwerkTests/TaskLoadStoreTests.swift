import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The local rating of the cognitive load of a task (day planner S2): set, read, delete, who wins, and clean-up.
@MainActor
struct TaskLoadStoreTests {
    let container: ModelContainer
    let store: TaskLoadStore
    let a = TaskID(source: .local, rawValue: "a")
    let b = TaskID(source: .reminders, rawValue: "b")
    let c = TaskID(source: .github, rawValue: "I_c")
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = TaskLoadStore(context: container.mainContext)
    }

    @Test func setManual_storesTheLevelWithItsSource() {
        store.setManual(.high, for: a, at: now)
        let stored = store.stored(for: a)
        #expect(stored?.level == .high)
        #expect(stored?.source == .manual)
        #expect(stored?.updatedAt == now)
    }

    @Test func setManual_replacesThePreviousLevelWithoutASecondRecord() throws {
        store.setManual(.high, for: a, at: now)
        store.setManual(.low, for: a, at: now.addingTimeInterval(60))
        #expect(store.stored(for: a)?.level == .low)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<TaskLoadRecord>()) == 1)
    }

    @Test func setManualNil_deletesTheRecord() throws {
        store.setManual(.medium, for: a, at: now)
        store.setManual(nil, for: a, at: now)
        #expect(store.stored(for: a) == nil)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<TaskLoadRecord>()) == 0)
    }

    @Test func setManualNil_forAnUnratedTaskChangesNothing() {
        store.setManual(nil, for: a, at: now)
        #expect(store.all().isEmpty)
    }

    @Test func manualRating_overwritesAnAIEstimate() {
        #expect(store.setEstimate(.low, for: a, at: now))
        #expect(store.stored(for: a)?.source == .ai)
        store.setManual(.high, for: a, at: now.addingTimeInterval(60))
        #expect(store.stored(for: a)?.level == .high)
        #expect(store.stored(for: a)?.source == .manual)
    }

    @Test func aiEstimate_neverOverwritesAManualRating() {
        store.setManual(.high, for: a, at: now)
        #expect(!store.setEstimate(.low, for: a, at: now.addingTimeInterval(60)))
        #expect(store.stored(for: a)?.level == .high)
        #expect(store.stored(for: a)?.source == .manual)
    }

    @Test func aiEstimate_replacesAnEarlierAIEstimate() {
        #expect(store.setEstimate(.low, for: a, at: now))
        #expect(store.setEstimate(.medium, for: a, at: now.addingTimeInterval(60)))
        #expect(store.stored(for: a)?.level == .medium)
        #expect(store.stored(for: a)?.source == .ai)
    }

    @Test func requestedRatingsMatchIndividualReadsAndRespectManualPrecedence() {
        store.setManual(.high, for: a, at: now)
        store.setEstimate(.low, for: b, at: now)
        store.setManual(.medium, for: c, at: now)
        #expect(!store.setEstimate(.low, for: a, at: now))
        #expect(store.stored(for: []).isEmpty)
        #expect(store.stored(for: [a])[a] == store.stored(for: a))
        let selected = store.stored(for: [a, b])
        #expect(selected.count == 2)
        #expect(selected[a] == store.stored(for: a))
        #expect(selected[b] == store.stored(for: b))
        store.setManual(nil, for: b)
        #expect(store.stored(for: [a, b]) == store.stored(for: [a]))
    }

    @Test func all_listsEveryRatingByTaskID() {
        store.setManual(.high, for: a, at: now)
        store.setEstimate(.low, for: b, at: now)
        let all = store.all()
        #expect(all.count == 2)
        #expect(all[a]?.level == .high && all[b]?.level == .low)
    }

    @Test func prune_removesTheRatingsOfTasksThatAreGone() {
        store.setManual(.high, for: a, at: now)
        store.setManual(.low, for: b, at: now)
        let removed = store.prune(keeping: [a])
        #expect(store.stored(for: a) != nil && store.stored(for: b) == nil)
        #expect(removed[b]?.level == .low && removed.count == 1)
    }

    @Test func prune_withNothingToRemoveReturnsNothing() {
        store.setManual(.high, for: a, at: now)
        #expect(store.prune(keeping: [a, b]).isEmpty)
    }

    @Test func restore_putsAPrunedRatingBackAsItWas() {
        store.setManual(.high, for: a, at: now)
        let removed = store.prune(keeping: [])
        #expect(store.stored(for: a) == nil)
        for (id, value) in removed { store.restore(value, for: id) }
        #expect(store.stored(for: a)?.level == .high)
        #expect(store.stored(for: a)?.source == .manual)
        #expect(store.stored(for: a)?.updatedAt == now)
    }

    @Test func restore_doesNotOverwriteARatingSetInTheMeantime() {
        store.setManual(.high, for: a, at: now)
        let removed = store.prune(keeping: [])
        store.setManual(.low, for: a, at: now.addingTimeInterval(60))
        for (id, value) in removed { store.restore(value, for: id) }
        #expect(store.stored(for: a)?.level == .low)
    }

    @Test func recordWithAnUnknownLevelReadsAsUnrated() {
        container.mainContext.insert(TaskLoadRecord(taskKey: a.key, level: .high, source: .manual, updatedAt: now))
        let record = try? container.mainContext.fetch(FetchDescriptor<TaskLoadRecord>()).first
        record?.levelRaw = "unheard-of"
        #expect(store.stored(for: a) == nil, "a level a newer app version wrote counts as not rated")
    }

    @Test func recordWithADerivedSourceReadsAsUnrated() {
        // Derived values are computed from the list default and never stored; a stored one is not valid.
        container.mainContext.insert(TaskLoadRecord(taskKey: c.key, level: .high, source: .derived, updatedAt: now))
        #expect(store.stored(for: c) == nil)
    }
}
