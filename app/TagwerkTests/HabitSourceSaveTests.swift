import Foundation
import HealthBridge
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct HabitSourceSaveTests {
    private let container: ModelContainer
    private let store: HabitStore
    private let model: HabitsModel

    init() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let store = HabitStore(context: context, now: { testNow() })
        self.container = container
        self.store = store
        model = HabitsModel(store: store, intake: IntakeStore(context: context), health: FakeHealthStore(),
                            settings: try AppSettings.current(in: context), calendar: testCalendar(), now: { testNow() })
    }

    private func draft(for habit: Habit? = nil) -> HabitSheetDraft {
        HabitSheetDraft(habit: habit, today: model.today, calendar: model.calendar)
    }

    @Test func deletedOriginalCannotBeRecreatedByRetryingAnEdit() {
        let original = Habit(name: "Read", symbol: "book", order: 0, start: model.today)
        model.save(original)
        var draft = draft(for: original)
        draft.values.name = "Read at night"
        draft.values.isPaused = true
        let edits = draft.values
        store.delete(original.id)
        var listChanges = 0
        model.onListChanged = { listChanges += 1 }

        #expect(draft.save(in: model) == .staleOriginal)
        #expect(model.habits.isEmpty)
        #expect(draft.save(in: model) == .staleOriginal)
        #expect(store.habits().isEmpty)
        #expect(listChanges == 0)
        #expect(draft.values == edits)
        #expect(draft.hasChanges)
    }

    @Test func concurrentFieldChangesBlockTheEntireEdit() {
        let today = model.today
        let yesterday = today.adding(days: -1, calendar: model.calendar)
        let original = Habit(name: "Read", symbol: "book", order: 0, start: today)
        model.save(original)
        var draft = draft(for: original)
        draft.values.name = "Read at night"
        draft.values.isPaused = true
        let edits = draft.values
        let changes: [(inout Habit) -> Void] = [
            { $0.name = "Read at noon" }, { $0.symbol = "leaf" }, { $0.source = .journal },
            { $0.daysPerWeek = 4 }, { $0.start = yesterday }, { $0.daylightMinutes = 30 },
            { $0.pausedSince = yesterday }, { $0.pauses = [HabitPause(from: yesterday, to: yesterday)] }
        ]
        store.setCheck(original.id, on: today, checked: true, at: testNow())
        for change in changes {
            var current = original
            change(&current)
            store.save(current)
            #expect(draft.save(in: model) == .staleOriginal)
            #expect(store.habits() == [current])
            #expect(model.habits == [current])
            #expect(store.checks(in: today...today)[original.id] == [today])
            #expect(draft.values == edits)
            #expect(draft.hasChanges)
        }
    }

    @Test func concurrentReorderAndManualCheckSurviveAnEdit() {
        let original = Habit(name: "Read", symbol: "book", order: 0, start: model.today)
        let other = Habit(name: "Write", symbol: "pencil", order: 1, start: model.today)
        model.save(original)
        model.save(other)
        var draft = draft(for: original)
        draft.values.name = "Read at night"
        store.reorder([other.id, original.id])
        store.setCheck(original.id, on: model.today, checked: true, at: testNow())

        #expect(draft.save(in: model) == .saved)
        var updated = original
        updated.name = draft.values.name
        updated.order = 1
        var first = other
        first.order = 0
        #expect(store.habits() == [first, updated])
        #expect(model.facts.manualChecks[original.id] == [model.today])
    }

    @Test(arguments: [false, true])
    func reservationAfterSelectionBlocksCreationAndRefreshesPicker(paused: Bool) {
        var draft = draft()
        draft.values.name = "Morning walk"
        draft.values.source = .movement
        let edits = draft.values
        let owner = Habit(name: "Daily activity", symbol: "figure.walk", order: 0, source: .movement,
                          start: model.today, pausedSince: paused ? model.today : nil)
        store.save(owner)
        #expect(model.sourceOwners(excluding: nil)[.movement] == nil)
        var listChanges = 0
        model.onListChanged = { listChanges += 1 }

        let result = draft.save(in: model)
        #expect(result == .sourceTaken(by: owner))
        #expect(HabitText.sourceReservation(owner).contains(owner.name))
        #expect(model.sourceOwners(excluding: nil)[.movement] == owner)
        #expect(store.habits() == [owner])
        #expect(listChanges == 0)
        #expect(draft.values == edits)
        #expect(draft.hasChanges)
    }

    @Test func conflictPreventsPartialEditAndPauseUntilFreeSourceIsSelected() throws {
        let original = Habit(name: "Reading", symbol: "book", order: 0, start: model.today)
        model.save(original)
        var draft = draft(for: original)
        draft.values.name = "Evening reading"
        draft.values.source = .journal
        draft.values.isPaused = true
        let owner = Habit(name: "Writing", symbol: "pencil", order: 1, source: .journal, start: model.today)
        store.save(owner)

        #expect(draft.save(in: model) == .sourceTaken(by: owner))
        #expect(store.habits() == [original, owner])
        #expect(draft.hasChanges)
        draft.values.source = .bibleStudy
        #expect(draft.save(in: model) == .saved)
        let updated = try #require(store.habits().first { $0.id == original.id })
        #expect(updated.name == "Evening reading")
        #expect(updated.source == .bibleStudy)
        #expect(updated.pausedSince == model.today)
        #expect(store.habits() == [updated, owner])
    }

    @Test func retryUsesCurrentStoreWhenOwnerReleasesSource() {
        var draft = draft()
        draft.values.name = "Drink water"
        draft.values.source = .water
        var owner = Habit(name: "Morning routine", symbol: "drop", order: 0, source: .water, start: model.today)
        store.save(owner)
        #expect(draft.save(in: model) == .sourceTaken(by: owner))

        owner.source = .manual
        store.save(owner)
        #expect(model.sourceOwners(excluding: nil)[.water] != nil)
        #expect(draft.save(in: model) == .saved)
        #expect(store.habits().filter { $0.source == .water }.map(\.name) == ["Drink water"])
    }

    @Test func ownSourceAllowsRename() {
        var habit = Habit(name: "Walk", symbol: "figure.walk", order: 0, source: .steps, start: model.today)
        model.save(habit)
        habit.name = "Long walk"
        #expect(model.save(habit) == .saved)
        #expect(store.habits() == [habit])
    }

    @Test func multipleManualHabitsCanBeSaved() {
        let first = Habit(name: "Read", symbol: "book", order: 0, start: model.today)
        let second = Habit(name: "Write", symbol: "pencil", order: 1, start: model.today)
        #expect(model.save(first) == .saved)
        #expect(model.save(second) == .saved)
        #expect(store.habits() == [first, second])
    }
}
