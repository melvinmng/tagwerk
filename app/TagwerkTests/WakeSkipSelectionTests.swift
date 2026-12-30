import Foundation
import Testing
@testable import Tagwerk

@MainActor
struct WakeSkipSelectionTests {
    private let start = Calendar.current.date(from: DateComponents(year: 2027, month: 4, day: 19, hour: 5))!

    @Test func staleSelectionRejectsAllWritesAndKeepsOnlyUnchangedTimes() async {
        let valid = WakePlan(time: 420, date: start)
        let expired = WakePlan(time: 360, weekdays: Set(1...7))
        let changed = WakePlan(time: 540, date: start)
        let disabled = WakePlan(enabled: false, time: 600, date: start)
        let kept = [valid.id: WakePlan.at(420, on: start)]
        var dates = kept
        dates[expired.id] = WakePlan.at(360, on: start)
        dates[changed.id] = WakePlan.at(480, on: start)
        dates[disabled.id] = WakePlan.at(600, on: start)
        dates[UUID()] = WakePlan.at(660, on: start)

        let result = await WakeSkipSelection.apply(dates, plans: { [valid, expired, changed, disabled] },
                                                   clock: { WakePlan.at(360, on: start) }) { _ in
            Issue.record("A stale selection must not write even the first valid alarm")
            return true
        }
        #expect(result.failure == .stale)
        #expect(result.skippedCount == 0)
        #expect(result.remaining == kept)
    }

    @Test func validSelectionSkipsOnlyTheChosenOccurrencesInListOrder() async {
        let series = WakePlan(time: 480, weekdays: Set(1...7))
        let once = WakePlan(time: 420, date: start)
        let dates = [once.id: WakePlan.at(420, on: start), series.id: WakePlan.at(480, on: start)]
        var writes: [WakePlan] = []
        let result = await WakeSkipSelection.apply(dates, plans: { [series, once] }, clock: { start }) { plan in
            writes.append(plan)
            return true
        }
        #expect(result.failure == nil)
        #expect(result.skippedCount == 2)
        #expect(result.remaining.isEmpty)
        #expect(writes.map(\.id) == [once.id, series.id])
        #expect(writes.first?.enabled == false)
        #expect(writes.last?.skippedDays == [Calendar.current.startOfDay(for: start)])
    }

    @Test(arguments: [true, false])
    func rechecksClockAndPlanAfterEachSave(timePassed: Bool) async {
        let first = WakePlan(time: 360, date: start)
        var series = WakePlan(time: 420, weekdays: Set(1...7))
        let last = WakePlan(time: 480, date: start)
        let fire = WakePlan.at(420, on: start)
        let dates = [first.id: WakePlan.at(360, on: start), series.id: fire, last.id: WakePlan.at(480, on: start)]
        var now = start
        var writes: [UUID] = []
        let result = await WakeSkipSelection.apply(dates, plans: { [first, series, last] }, clock: { now }) { plan in
            writes.append(plan.id)
            if timePassed { now = fire } else { series.time += 15 }
            return true
        }
        #expect(writes == [first.id])
        #expect(result.failure == .stale)
        #expect(result.skippedCount == 1)
        #expect(result.remaining == [last.id: WakePlan.at(480, on: start)])
    }

    @Test func saveFailureKeepsFailedAndUntouchedAlarmsForRetry() async {
        let first = WakePlan(time: 360, date: start)
        let second = WakePlan(title: "Training", time: 420, date: start)
        let last = WakePlan(time: 480, date: start)
        let plans = [first, second, last]
        let pending = [second.id: WakePlan.at(420, on: start), last.id: WakePlan.at(480, on: start)]
        var dates = pending
        dates[first.id] = WakePlan.at(360, on: start)
        var attempts: [UUID] = []
        let result = await WakeSkipSelection.apply(dates, plans: { plans }, clock: { start }) { plan in
            attempts.append(plan.id)
            return plan.id != second.id
        }
        #expect(attempts == [first.id, second.id])
        #expect(result.failure == .save(title: second.title, fire: WakePlan.at(420, on: start)))
        #expect(result.skippedCount == 1)
        #expect(result.remaining == pending)

        let retry = await WakeSkipSelection.apply(result.remaining, plans: { plans }, clock: { start }) { plan in
            attempts.append(plan.id)
            return true
        }
        #expect(attempts == [first.id, second.id, second.id, last.id])
        #expect(retry.failure == nil)
        #expect(retry.remaining.isEmpty)
    }

    @Test(arguments: [true, false])
    func singleAlarmChecksTheExactTimeImmediatelyBeforeSaving(expired: Bool) async {
        let plan = WakePlan(time: 420, weekdays: Set(1...7))
        let fire = WakePlan.at(420, on: start)
        var now = start
        var writes: [WakePlan] = []
        let result = await WakeSkipSelection.apply([plan.id: fire], plans: { [plan] }, clock: {
            defer { if expired { now = fire } }
            return now
        }) { updated in
            writes.append(updated)
            return true
        }
        #expect(result.failure == (expired ? .stale : nil))
        #expect(writes.count == (expired ? 0 : 1))
        #expect(result.remaining.isEmpty)
    }
}
