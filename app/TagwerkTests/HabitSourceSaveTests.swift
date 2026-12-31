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

        let result = draft.save(habit: nil, in: model)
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

        #expect(draft.save(habit: original, in: model) == .sourceTaken(by: owner))
        #expect(store.habits() == [original, owner])
        #expect(draft.hasChanges)
        draft.values.source = .bibleStudy
        #expect(draft.save(habit: original, in: model) == .saved)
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
        #expect(draft.save(habit: nil, in: model) == .sourceTaken(by: owner))

        owner.source = .manual
        store.save(owner)
        #expect(model.sourceOwners(excluding: nil)[.water] != nil)
        #expect(draft.save(habit: nil, in: model) == .saved)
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
