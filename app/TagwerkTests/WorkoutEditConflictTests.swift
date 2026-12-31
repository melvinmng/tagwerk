import Foundation
import HealthBridge
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct WorkoutEditConflictTests {
    private let container: ModelContainer
    private let store: IntakeStore
    private let health: FakeHealthStore
    private let model: CaptureModel
    private let original: WorkoutValue

    init() throws {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        container = try ModelContainerFactory.make(inMemory: true)
        store = IntakeStore(context: container.mainContext)
        health = FakeHealthStore()
        let settings = try AppSettings.current(in: container.mainContext)
        let mirror = HealthMirror(store: store, health: health, now: { now })
        model = CaptureModel(store: store, mirror: mirror, health: health, settings: settings,
                             now: { now }, waitsForHealth: true)
        original = WorkoutValue(id: UUID().uuidString, activity: .cycling, start: now.addingTimeInterval(-3600),
                                minutes: 30, kilocalories: 100.5, sourceName: nil, isOwn: true)
    }

    @Test func deletedWorkoutStaysDeletedAndDraftRemainsDirty() async throws {
        let id = try #require(UUID(uuidString: original.id))
        store.addWorkout(original)
        let opening = WorkoutDraft(model: model, existing: original)
        var draft = opening
        draft.minutes = 45
        store.delete(id, healthNotBefore: .distantPast)

        let accepted = await model.saveWorkout(draft.value, original: original)

        #expect(!accepted)
        #expect(draft.hasChanges(from: opening))
        #expect(draft.minutes == 45)
        #expect(!store.exists(id))
        #expect(store.dueDeletions(now: .distantFuture) == [id])
        #expect(store.unsyncedEntries().isEmpty)
        #expect(health.workouts.isEmpty)
        #expect(health.deleted.isEmpty)
        #expect(model.undo == nil)
    }

    @Test func eachContentChangePreservesTheNewerPendingVersion() async {
        store.addWorkout(original)
        var current = original
        let changes: [(inout WorkoutValue) -> Void] = [
            { $0.activity = .running },
            { $0.start.addTimeInterval(1) },
            { $0.minutes += 5 },
            { $0.kilocalories = nil }
        ]
        for change in changes {
            let opening = current
            change(&current)
            let updated = store.updateWorkout(current, original: opening)
            #expect(updated)
            let pending = store.unsyncedEntries()
            var draft = opening
            draft.minutes = 50
            let accepted = await model.saveWorkout(draft, original: opening)
            #expect(!accepted)
            #expect(store.latestWorkout() == current)
            #expect(store.unsyncedEntries() == pending)
            #expect(health.workouts.isEmpty)
        }
    }

    @Test func staleDraftDoesNotRequeueAnAlreadyMirroredWorkout() async throws {
        let id = try #require(UUID(uuidString: original.id))
        var newer = original
        newer.minutes = 40
        store.addWorkout(newer)
        store.markSynced(id, version: 1, energyInHealth: true)
        var draft = original
        draft.minutes = 45

        let accepted = await model.saveWorkout(draft, original: original)

        #expect(!accepted)
        #expect(store.healthSynced(id))
        #expect(store.latestWorkout() == newer)
        #expect(store.unsyncedEntries().isEmpty)
        #expect(health.workouts.isEmpty)
    }

    @Test func changeFromAnotherContextCannotBeOverwritten() async {
        store.addWorkout(original)
        let writer = IntakeStore(context: ModelContext(container))
        var newer = original
        newer.kilocalories = 100.6
        let updated = writer.updateWorkout(newer, original: original)
        #expect(updated)
        var draft = original
        draft.minutes = 40
        let accepted = await model.saveWorkout(draft, original: original)
        #expect(!accepted)
        #expect(IntakeStore(context: ModelContext(container)).latestWorkout() == newer)
        #expect(health.workouts.isEmpty)
    }

    @Test func newWorkoutAndSubsequentEditMirrorOncePerVersion() async {
        let created = await model.saveWorkout(original, original: nil)
        #expect(created)
        #expect(model.undo != nil)
        var draft = original
        draft.minutes = 45
        let accepted = await model.saveWorkout(draft, original: original)
        #expect(accepted)
        #expect(store.latestWorkout() == draft)
        #expect(health.workouts.map(\.version) == [1, 2])
        #expect(store.unsyncedEntries().isEmpty)
    }
}
