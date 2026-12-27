import Foundation
import Testing
@testable import TagwerkCore

struct PersonalExperimentsTests {
    private let calendar = makeCalendar()
    private let monday = PlanDay(year: 2027, month: 1, day: 11)
    private let evening = instant(2027, 1, 11, 20)

    @Test func eachWeekdayGetsItsOwnAdjacentPairsAndOneDrawPerPair() throws {
        var draws = 0
        let start = PlanDay(year: 2027, month: 3, day: 24)
        let planned = ExperimentDay.schedule(start: start, weekdays: [2, 5], weeks: 6, calendar: calendar) {
            draws += 1
            return draws.isMultiple(of: 2)
        }
        let days = try #require(planned)
        #expect(draws == 6)
        #expect(days.count == 12)
        #expect(Set(days.map(\.day)).count == 12)
        #expect(days.first?.day == PlanDay(year: 2027, month: 3, day: 25))
        #expect(days.first?.arm == .b)
        let comparison = ExperimentComparison(days: days.reversed())
        #expect(comparison.pairs.count == 6)
        #expect(comparison.compared == 0)
        for pair in comparison.pairs {
            #expect(abs(pair.a.day.days(to: pair.b.day, calendar: calendar)) == 7)
            #expect(pair.a.day.weekday(in: calendar) == pair.b.day.weekday(in: calendar))
            #expect(pair.id == min(pair.a.day, pair.b.day))
        }
    }

    @Test func unsupportedSchedulesAreRejected() {
        for weekdays: Set<Int> in [[], [0], [8], [1, 2, 3]] {
            #expect(ExperimentDay.schedule(start: monday, weekdays: weekdays, weeks: 4, calendar: calendar) == nil)
        }
        #expect(ExperimentDay.schedule(start: monday, weekdays: [2], weeks: 5, calendar: calendar) == nil)
    }

    @Test func workedExampleCountsPlannedPairsAndSeparatesActualBreaks() throws {
        var sequence = [true, false, false, false, true, false].makeIterator()
        let planned = ExperimentDay.schedule(start: monday, weekdays: [2, 5], weeks: 6, calendar: calendar) {
            sequence.next() ?? false
        }
        var days = try #require(planned)
        let ratings: [Int?] = [4, 2, 3, 4, 4, 3, 3, 3, nil, 3, 4, 4]
        for i in days.indices {
            guard let rating = ratings[i] else { continue }
            days[i].record(.rating(rating), at: evening)
            days[i].record(.actual([0, 3, 5, 7, 10, 11].contains(i) ? .a : .b), at: evening)
        }
        days[1].record(.context(.exam), at: evening)
        days[9].record(.context(.littleSleep), at: evening)
        days[6].toggleRelease()
        let total = ExperimentComparison(days: days)
        #expect(days.compactMap(\.rating).count == 11)
        #expect(total.compared == 5)
        #expect(total.higherA == 3)
        #expect(total.equal == 1)
        #expect(total.higherB == 1)
        #expect(total.observedA(whenPlanned: .a).count == 5)
        #expect(total.observedA(whenPlanned: .a).known == 6)
        #expect(total.observedA(whenPlanned: .b).count == 1)
        #expect(total.observedA(whenPlanned: .b).known == 5)
        let filtered = ExperimentComparison(days: days, omittingMarked: true)
        #expect(filtered.excluded == 2)
        #expect(filtered.higherA == 1)
        #expect(filtered.equal == 1)
        #expect(filtered.higherB == 1)
        #expect(filtered.pairs == total.pairs)
        #expect(filtered.observedA(whenPlanned: .b).known == 5)
    }

    @Test func resultRowsKeepEachRatingAndMarkInPlannedOrderWhenFiltering() throws {
        var draws = [true, false, false, false, true, false].makeIterator()
        let planned = ExperimentDay.schedule(start: monday, weekdays: [2, 5], weeks: 6, calendar: calendar) {
            draws.next() ?? false
        }
        var days = try #require(planned)
        let ratings: [Int?] = [4, 1, 3, 5, 4, 3, 3, 3, nil, 2, 4, 4]
        for i in days.indices {
            if let rating = ratings[i] { days[i].record(.rating(rating), at: evening) }
        }
        days[1].record(.context(.exam), at: evening)
        days[9].record(.context(.littleSleep), at: evening)
        let all = ExperimentComparison(days: days.reversed())
        try #require(all.pairs.count == 6)
        #expect(all.higherAPairs.map(\.a.rating) == [4, 5, 4])
        #expect(all.higherAPairs.map(\.b.rating) == [3, 1, 2])
        #expect(all.higherAPairs.map(\.marked) == [false, true, true])
        #expect(all.equalPairs == [all.pairs[3]])
        #expect(all.higherBPairs == [all.pairs[2]])
        #expect(!all.pairs[4].complete)
        #expect(all.compared == 5)

        let filtered = ExperimentComparison(days: days, omittingMarked: true)
        #expect(filtered.higherAPairs == [all.pairs[0]])
        #expect(filtered.equalPairs == all.equalPairs)
        #expect(filtered.higherBPairs == all.higherBPairs)
        #expect(filtered.compared == 3)
        #expect(filtered.excluded == 2)
        #expect(filtered.pairs == all.pairs)

        for i in [0, 4, 5, 10] { days[i].record(.context(.timePressure), at: evening) }
        let hidden = ExperimentComparison(days: days, omittingMarked: true)
        #expect(hidden.excluded == 5)
        #expect(hidden.compared == 0)
        #expect(hidden.higherAPairs.isEmpty && hidden.equalPairs.isEmpty && hidden.higherBPairs.isEmpty)
    }

    @Test func omissionAndClearNeverSubstituteAnotherDayOrAnAnswer() throws {
        let planned = ExperimentDay.schedule(start: monday, weekdays: [2], weeks: 4, calendar: calendar) { true }
        var days = try #require(planned)
        days[0].record(.rating(0), at: evening)
        days[0].record(.rating(6), at: evening)
        #expect(days[0].firstEntry == nil)
        for i in 0...2 { days[i].record(.rating(3), at: evening) }
        days[0].record(.actual(.other), at: evening)
        #expect(ExperimentComparison(days: days).observedA(whenPlanned: .a).known == 0)
        #expect(ExperimentComparison(days: days).equal == 1)
        days[0].record(.rating(3), at: evening)
        #expect(ExperimentComparison(days: days).compared == 0)
        days[0].record(.omit(.cancelled), at: evening, conflict: true)
        days[0].record(.rating(5), at: evening)
        #expect(days[0].actual == nil)
        #expect(days[0].rating == nil)
        #expect(days[0].buffer(startMinutes: 960, calendar: calendar) == nil)
        days[0].record(.restore, at: evening.addingTimeInterval(60))
        #expect(days[0].firstEntry == evening)
        #expect(days[0].lastEdit == evening.addingTimeInterval(60))
        #expect(days[0].hadConflict == true)
        #expect(days[0].buffer(startMinutes: 960, calendar: calendar) == 960..<990)
    }

    @Test func bufferRespectsClockChangesAndReleasingOnlyOneDay() throws {
        let sunday = PlanDay(year: 2027, month: 3, day: 28)
        let planned = ExperimentDay.schedule(start: sunday, weekdays: [1], weeks: 4, calendar: calendar) { true }
        var days = try #require(planned)
        #expect(days[0].buffer(startMinutes: 120, calendar: calendar) == nil)
        #expect(days[0].buffer(startMinutes: 960, calendar: calendar) == 900..<930)
        #expect(days[0].buffer(startMinutes: 1411, calendar: calendar) == nil)
        days[1].toggleRelease()
        #expect(!days[1].released)
        #expect(days[1].buffer(startMinutes: 960, calendar: calendar) == nil)
        days[0].toggleRelease()
        #expect(days[0].arm == .a)
        #expect(days[0].buffer(startMinutes: 960, calendar: calendar) == nil)
        #expect(days[2].buffer(startMinutes: 960, calendar: calendar) == 960..<990)
        days[0].toggleRelease()
        #expect(days[0].buffer(startMinutes: 960, calendar: calendar) == 900..<930)
    }
}

extension AIPlanningTests {
    @Test func aHalfHourReservationIncludesExistingPaddingAndOnlyAffectsTheLocalCopy() {
        let lectures = [event("Lecture", 15, to: 16), event("Group", 17, to: 18)]
        let original = PlanInputDay(day: today, hours: WorkHours(startMinutes: 900, endMinutes: 1080), lunch: nil,
                                    events: lectures, linkedEventIDs: [], deadlineCalendarIDs: [], blocks: [],
                                    untimedPlannedMinutes: 25, bufferMinutes: 5, calendar: calendar,
                                    countedTaskMinutes: ["local:study": 25])
        let local = original.reserving(960..<990)
        #expect(original.reservation == nil)
        #expect(original.events == local.events)
        #expect(original.busy == local.busy)
        #expect(local.blocks.isEmpty && local.travel.isEmpty)
        #expect(freeGaps(original, fromMinutes: nil) == [965..<1015])
        #expect(freeGaps(local, fromMinutes: nil) == [990..<1015])
        #expect(original.freeMinutes - local.freeMinutes == 25)
        #expect(local.withHours(WorkHours(startMinutes: 960, endMinutes: 1020)).freeMinutes == 25)
        let request = input(days: [local], tasks: [task("study", minutes: 25, plannedDay: today), task("extra", minutes: 25)])
        let tooEarly = validate(dayOutput([block("study", "16:05", 25)]), input: request)
        #expect(acceptedBlocks(tooEarly.accepted).isEmpty)
        let exactFit = validate(dayOutput([block("study", "16:30", 25)]), input: request)
        #expect(exactFit.violations.isEmpty)
        #expect(acceptedBlocks(exactFit.accepted) == ["local:study"])
        // A different task would add 25 minutes rather than replace the load already assigned to study.
        let extra = validate(dayOutput([block("extra", "16:30", 25)]), input: request)
        #expect(acceptedBlocks(extra.accepted).isEmpty)
        #expect(extra.violations == [PlanViolation(taskId: "local:extra", reason: .overCapacity)])
    }

    @Test func overlappingExistingBlocksTravelAndReservationsAreCountedExactlyOnce() {
        var input = CapacityInput(hours: WorkHours(startMinutes: 960, endMinutes: 1020),
                                  lunchStartMinutes: 0, lunchMinutes: 0, bufferMinutes: 5,
                                  busyIntervals: [900..<960, 975..<990], untimedPlannedMinutes: 0, estimatedCount: 0,
                                  travelIntervals: [965..<970], blockIntervals: [967..<972])
        input.nowMinutes = 966
        let baseline = capacity(input)
        input.reservation = 960..<990
        let result = capacity(input)
        #expect(result.plannedMinutes == baseline.plannedMinutes)
        #expect(result.freeMinutes == 25)
        #expect(result.remainingMinutes == 25)
        #expect(result.breakdown.reservedMinutes == 0)
        input.busyIntervals = [900..<960]
        input.blockIntervals = []
        #expect(capacity(input).breakdown.reservedMinutes == 20)
        #expect(capacity(input).remainingMinutes == 30)
        input.nowMinutes = 1000
        #expect(capacity(input).remainingMinutes == 20)
        input.bufferMinutes = 30
        #expect(capacity(input).breakdown.reservedMinutes == 0)
    }
}
