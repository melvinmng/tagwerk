import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The rating "Anspruch" as the editor, the context menu and the settings page show it: words, source line, which value counts and
/// what a pending change of the editor does to the store.
@MainActor
struct TaskLoadTextTests {
    let container: ModelContainer
    let store: TaskLoadStore
    let id = TaskID(source: .local, rawValue: "t")
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = TaskLoadStore(context: container.mainContext)
    }

    // MARK: Words

    @Test func choices_areNoRatingThenTheThreeLevels() {
        #expect(TaskLoadText.choices == [nil, .low, .medium, .high])
        #expect(TaskLoadText.choices.map(TaskLoadText.choiceName) == ["Keine Angabe", "Niedrig", "Mittel", "Hoch"])
        #expect(TaskLoadText.choices.map(TaskLoadText.segmentTitle) == ["–", "Niedrig", "Mittel", "Hoch"])
        #expect(TaskLoadText.choices.map(TaskLoadText.identifierName) == ["none", "low", "medium", "high"])
    }

    @Test func caption_namesTheSourceOfTheValue() {
        #expect(TaskLoadText.caption(for: nil, listName: "Arbeit") == "keine Angabe")
        #expect(TaskLoadText.caption(for: RatedLoad(level: .high, source: .manual), listName: "Arbeit") == "von dir gesetzt")
        #expect(TaskLoadText.caption(for: RatedLoad(level: .medium, source: .derived), listName: "Arbeit") == "Standard der Liste „Arbeit“")
        #expect(TaskLoadText.caption(for: RatedLoad(level: .high, source: .ai), listName: "Arbeit") == "von der KI geschätzt")
    }

    @Test func footer_explainsEachState() {
        let states: [RatedLoad?] = [nil, RatedLoad(level: .low, source: .manual), RatedLoad(level: .low, source: .derived),
                                    RatedLoad(level: .low, source: .ai)]
        let footers = states.map { TaskLoadText.footer(for: $0) }
        #expect(Set(footers).count == 4, "every state has a footer of its own")
        #expect(footers.allSatisfy { !$0.isEmpty })
    }

    @Test func menuValue_isTheLevelOrNoRating() {
        #expect(TaskLoadText.menuValue(for: nil) == "keine Angabe")
        #expect(TaskLoadText.menuValue(for: RatedLoad(level: .high, source: .derived)) == "Hoch")
    }

    // MARK: Which value counts

    @Test func rating_manualBeatsTheListDefaultBeatsTheAIEstimate() {
        let settings = DayPlannerSettings(loadDefaults: ["work": .medium], aiRatingEnabled: true)
        let manual = StoredTaskLoad(level: .high, source: .manual, updatedAt: now)
        let estimate = StoredTaskLoad(level: .low, source: .ai, updatedAt: now)
        #expect(settings.rating(inContainer: "work", stored: manual) == RatedLoad(level: .high, source: .manual))
        #expect(settings.rating(inContainer: "work", stored: estimate) == RatedLoad(level: .medium, source: .derived))
        #expect(settings.rating(inContainer: "other", stored: estimate) == RatedLoad(level: .low, source: .ai))
        #expect(settings.rating(inContainer: "other", stored: nil) == nil)
    }

    @Test func rating_anAIEstimateCountsOnlyWhileAIRatingIsOn() {
        let estimate = StoredTaskLoad(level: .low, source: .ai, updatedAt: now)
        #expect(DayPlannerSettings(aiRatingEnabled: false).rating(inContainer: "x", stored: estimate) == nil)
        #expect(DayPlannerSettings(aiRatingEnabled: true).rating(inContainer: "x", stored: estimate)?.source == .ai)
    }

    // MARK: Pending change of the editor

    @Test func pending_setShowsAsManualBeforeItIsSaved() {
        let shown = store.stored(for: id, applying: .set(.high), at: now)
        #expect(shown == StoredTaskLoad(level: .high, source: .manual, updatedAt: now))
        #expect(store.stored(for: id) == nil, "nothing is written before \"Sichern\"")
    }

    @Test func pending_clearHidesTheStoredRatingBeforeItIsSaved() {
        store.setManual(.high, for: id, at: now)
        #expect(store.stored(for: id, applying: .clear) == nil)
        #expect(store.stored(for: id)?.level == .high)
    }

    @Test func apply_setWritesAManualRating() {
        store.apply(.set(.medium), to: id, at: now)
        #expect(store.stored(for: id) == StoredTaskLoad(level: .medium, source: .manual, updatedAt: now))
    }

    @Test func apply_theSameLevelAsAnAIEstimateMakesItTheOwnRating() {
        store.setEstimate(.high, for: id, at: now)
        store.apply(.set(.high), to: id, at: now.addingTimeInterval(60))
        #expect(store.stored(for: id)?.source == .manual)
    }

    @Test func apply_theSameManualLevelAgainChangesNothing() {
        store.setManual(.high, for: id, at: now)
        store.apply(.set(.high), to: id, at: now.addingTimeInterval(60))
        #expect(store.stored(for: id)?.updatedAt == now)
    }

    @Test func apply_clearRemovesTheRating() {
        store.setManual(.high, for: id, at: now)
        store.apply(.clear, to: id, at: now)
        #expect(store.stored(for: id) == nil)
    }

    @Test func pendingChoice_nilIsClear() {
        #expect(PendingTaskLoad(choice: nil) == .clear)
        #expect(PendingTaskLoad(choice: .low) == .set(.low))
    }

    // MARK: Settings page

    @Test func lists_mergeRemindersLoadedTasksAndStoredDefaultsOncePerIdentifier() {
        let work = TaskContainer(id: "a", name: "Arbeit", colorHex: nil)
        let home = TaskContainer(id: "b", name: "Haushalt", colorHex: nil)
        let local = TaskContainer(id: "local", name: "Lokal", colorHex: nil)
        let lists = TaskLoadLists.containers(reminderLists: [home, work], loaded: [local, work, local], withDefaults: ["gone": .low])
        // Sorted by name: Arbeit, Haushalt, Lokal, and the list that only a stored default still knows.
        #expect(lists.map(\.id) == ["a", "b", "local", "gone"])
        #expect(lists.filter { $0.id == "a" }.count == 1)
    }

    @Test func choices_keepAStoredValueThatIsNoChoice() {
        #expect(DayPlannerSettingsView.choices(DayPlannerSettingsView.focusChoices, including: 90).count == 10)
        #expect(DayPlannerSettingsView.choices(DayPlannerSettingsView.focusChoices, including: 100).contains(100))
        #expect(DayPlannerSettingsView.choices(DayPlannerSettingsView.focusChoices, including: 100) == (DayPlannerSettingsView.focusChoices + [100]).sorted())
        #expect(DayPlannerSettingsView.focusChoices.first == 45 && DayPlannerSettingsView.focusChoices.last == 180)
        #expect(DayPlannerSettingsView.recoveryChoices == [0, 10, 15, 20, 30])
    }

    @Test func settingsTexts_nameTheValues() {
        #expect(DayPlannerSettingsView.minutesText(90) == "90 min")
        #expect(DayPlannerSettingsView.recoveryText(0) == "Aus")
        #expect(DayPlannerSettingsView.recoveryText(15) == "15 min")
        #expect([Variety.off, .light, .strong].map(DayPlannerSettingsView.varietyName) == ["Aus", "Leicht", "Stark"])
    }
}
