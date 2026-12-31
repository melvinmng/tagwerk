import Foundation
import Testing
@testable import Tagwerk

@MainActor
struct WakeListSearchTests {
    private let start = Calendar.current.date(from: DateComponents(year: 2027, month: 4, day: 19, hour: 5))!

    @Test func namesIncludeInactiveAlarmsAndPreserveListOrder() {
        let early = WakePlan(title: "Coffee", time: 360, date: start)
        let active = WakePlan(title: "Frühdienst", time: 450, date: start)
        let inactive = WakePlan(title: "Frühstück", enabled: false, time: 390, date: start)
        let all = WakeListEntry.ordered([inactive, active, early], after: start)
        let matches = WakeListSearch(all, query: "  FRUH ")
        #expect(matches.entries.map(\.id) == [active.id, inactive.id])
        #expect(matches.entries.last?.fire == nil)
        #expect(WakeListSearch(all, query: " \n").entries.map(\.id) == [early.id, active.id, inactive.id])
        #expect(WakeListSearch(all, query: "Lunch").hasNoMatches)
        #expect(!WakeListSearch([], query: " ").hasNoMatches)
        #expect(WakeListSearch([], query: "Lunch").hasNoMatches)
        #expect(all.first?.fire == WakePlan.at(360, on: start))
    }

    @Test func matchesRegularAndExceptionalTimesAsWellAsDisabledTimes() {
        let fire = WakePlan.at(495, on: start)
        let series = WakePlan(time: 450, weekdays: Set(1...7), exception: .init(date: fire, options: WakeOptions()))
        let inactive = WakePlan(enabled: false, time: 1050, date: start)
        let all = WakeListEntry.ordered([inactive, series], after: start)
        for query in ["07:30", "7:30", "730", "0730", "08:15", fire.formatted(date: .omitted, time: .shortened)] {
            #expect(WakeListSearch(all, query: query).entries.map(\.id) == [series.id])
        }
        #expect(WakeListSearch(all, query: "17:30").entries.map(\.id) == [inactive.id])
    }

    @Test func filteringKeepsTheOriginalTimeForStaleSelectionChecks() async {
        let changed = WakePlan(title: "Training", time: 480, date: start)
        let valid = WakePlan(title: "Training", time: 420, date: start)
        let plans = [valid, changed]
        let results = WakeListSearch(WakeListEntry.ordered(plans, after: start), query: "Train")
        let selection = results.visibleSelection([valid.id: WakePlan.at(420, on: start),
                                                  changed.id: WakePlan.at(450, on: start)])
        let result = await WakeSkipSelection.apply(selection, plans: { plans }, clock: { start }) { _ in
            Issue.record("A changed alarm must invalidate the entire selection")
            return true
        }
        #expect(result.failure == .stale)
        #expect(result.remaining == [valid.id: WakePlan.at(420, on: start)])
    }

    @Test func narrowingThenClearingSearchCannotRestoreHiddenSelections() async {
        let early = WakePlan(title: "Coffee", time: 360, date: start)
        let late = WakePlan(title: "Training", time: 450, date: start)
        let plans = [early, late]
        let all = WakeListEntry.ordered(plans, after: start)
        let selected = [early.id: WakePlan.at(360, on: start), late.id: WakePlan.at(450, on: start)]
        let narrowed = WakeListSearch(all, query: "Train").visibleSelection(selected)
        #expect(WakeListSearch(all, query: "Lunch").visibleSelection(selected).isEmpty)
        let restored = WakeListSearch(all, query: "").visibleSelection(narrowed)
        var writes: [UUID] = []
        let result = await WakeSkipSelection.apply(restored, plans: { plans }, clock: { start }) { plan in
            writes.append(plan.id)
            return true
        }
        #expect(result.failure == nil)
        #expect(writes == [late.id])
    }
}
