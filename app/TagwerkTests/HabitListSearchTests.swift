import Testing
import TagwerkCore
@testable import Tagwerk

struct HabitListSearchTests {
    private let today = PlanDay(year: 2026, month: 12, day: 30)

    @Test func matchesActiveAndPausedNamesInListOrder() {
        let first = Habit(name: "Zähne putzen", symbol: "checkmark", order: 0, start: today, pausedSince: today)
        let other = Habit(name: "Lesen", symbol: "book", order: 1, start: today)
        let last = Habit(name: "Abends Zähne reinigen", symbol: "checkmark", order: 2, start: today)
        let habits = [first, other, last]

        let search = HabitListSearch(habits: habits, query: "  ZAHN\n")
        #expect(search.results == [first, last])
        #expect(!search.canReorder)
        for query in ["", " \n "] {
            let cleared = HabitListSearch(habits: habits, query: query)
            #expect(cleared.results == habits)
            #expect(cleared.canReorder)
        }
    }

    @Test func searchesLocalizedAutomaticTitlesEvenWhenPaused() {
        for source in HabitSource.allCases where source != .manual {
            let habit = Habit(name: "Test", symbol: "checkmark", order: 0, source: source, start: today, pausedSince: today)
            let query = HabitText.sourceTitle(source).uppercased()
            #expect(HabitListSearch(habits: [habit], query: query).results == [habit])
        }
    }

    @Test func ignoresManualLabelRawSourceAndPauseStatus() {
        let manual = Habit(name: "Lesen", symbol: "book", order: 0, start: today)
        let automatic = Habit(name: "Reflexion", symbol: "moon", order: 1, source: .eveningClosed, start: today, pausedSince: today)
        for query in [HabitText.sourceTitle(.manual), HabitSource.eveningClosed.rawValue, "pausiert"] {
            let search = HabitListSearch(habits: [manual, automatic], query: query)
            #expect(search.results.isEmpty)
            #expect(!search.canReorder)
        }
    }

    @Test func blocksReorderingEvenWhenEveryHabitMatches() {
        let first = Habit(name: "Buch lesen", symbol: "book", order: 0, start: today)
        let second = Habit(name: "Zeitung lesen", symbol: "book", order: 1, start: today)
        let search = HabitListSearch(habits: [first, second], query: "lesen")
        #expect(search.results == [first, second])
        #expect(!search.canReorder)
        #expect(!HabitListSearch(habits: [first], query: "").canReorder)
    }
}
