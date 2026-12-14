import Foundation
import Testing
@testable import TagwerkCore

struct WaitingRuleTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static let today = PlanDay(year: 2026, month: 12, day: 14)

    private enum FollowUp: CaseIterable { case missing, yesterday, today, tomorrow }
    private enum Due: CaseIterable { case missing, yesterday, todayNoTime, todayEarlier, todayLater, tomorrow }

    private struct Combination: Sendable, CustomTestStringConvertible {
        let followUp: FollowUp
        let due: Due
        var testDescription: String { "followUp \(followUp), due \(due)" }
    }

    private static let combinations: [Combination] = FollowUp.allCases.flatMap { followUp in
        Due.allCases.map { Combination(followUp: followUp, due: $0) }
    }

    private static func followUpDay(_ value: FollowUp) -> PlanDay? {
        switch value {
        case .missing: nil
        case .yesterday: PlanDay(year: 2026, month: 12, day: 13)
        case .today: PlanDay(year: 2026, month: 12, day: 14)
        case .tomorrow: PlanDay(year: 2026, month: 12, day: 15)
        }
    }

    private static func dueDate(_ value: Due) -> DueDate? {
        switch value {
        case .missing: nil
        case .yesterday: DueDate(year: 2026, month: 12, day: 13)
        case .todayNoTime: DueDate(year: 2026, month: 12, day: 14)
        case .todayEarlier: DueDate(year: 2026, month: 12, day: 14, hour: 8, minute: 0)
        case .todayLater: DueDate(year: 2026, month: 12, day: 14, hour: 23, minute: 0)
        case .tomorrow: DueDate(year: 2026, month: 12, day: 15)
        }
    }

    /// The expected table of the specification (criterion 1), written out independently of the implementation.
    private static func expected(_ combination: Combination) -> WaitingState {
        switch combination.followUp {
        case .yesterday, .today:
            return .followUpDue
        case .missing, .tomorrow:
            switch combination.due {
            case .missing, .tomorrow: return .dormant
            case .yesterday, .todayNoTime, .todayEarlier, .todayLater: return .dueReached
            }
        }
    }

    @Test(arguments: combinations)
    private func state_fullTable(_ combination: Combination) {
        let state = WaitingRule.state(
            followUp: Self.followUpDay(combination.followUp),
            due: Self.dueDate(combination.due),
            today: Self.today
        )
        #expect(state == Self.expected(combination))
    }

    @Test func state_fullTable_coversTwentyFourCombinations() {
        #expect(Self.combinations.count == 24)
    }

    @Test func state_withoutMark_isNone() {
        #expect(WaitingRule.state(of: nil, due: nil, today: Self.today) == .none)
        #expect(WaitingRule.state(of: nil, due: DueDate(year: 2026, month: 12, day: 1), today: Self.today) == .none)
    }

    @Test func state_ofInfo_usesFollowUpAndDue() {
        let info = WaitingInfo(personName: "Anna", note: "", followUp: Self.today, since: Self.today)
        #expect(WaitingRule.state(of: info, due: nil, today: Self.today) == .followUpDue)
        let later = WaitingInfo(
            personName: "", note: "", followUp: PlanDay(year: 2026, month: 12, day: 20), since: Self.today
        )
        #expect(WaitingRule.state(of: later, due: nil, today: Self.today) == .dormant)
    }

    @Test func state_dueTimeOfToday_countsFromStartOfDay() {
        // Due today at 23:00, clock at 00:05: the day already counts.
        let due = DueDate(year: 2026, month: 12, day: 14, hour: 23, minute: 0)
        let clock = Self.calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 0, minute: 5))!
        let today = PlanDay(date: clock, calendar: Self.calendar)
        #expect(WaitingRule.state(followUp: nil, due: due, today: today) == .dueReached)
    }

    @Test func state_acrossNewYear() {
        let followUp = PlanDay(year: 2027, month: 1, day: 1)
        #expect(WaitingRule.state(followUp: followUp, due: nil, today: PlanDay(year: 2026, month: 12, day: 31)) == .dormant)
        #expect(WaitingRule.state(followUp: followUp, due: nil, today: PlanDay(year: 2027, month: 1, day: 1)) == .followUpDue)
    }

    @Test func canWait_excludesRecurringAndCompleted() {
        #expect(WaitingRule.canWait(isCompleted: false, isRecurring: false))
        #expect(!WaitingRule.canWait(isCompleted: true, isRecurring: false))
        #expect(!WaitingRule.canWait(isCompleted: false, isRecurring: true))
        #expect(!WaitingRule.canWait(isCompleted: true, isRecurring: true))
    }

    @Test func followUpOrder_longestOverdueFirst() {
        let rows = [
            ("today", PlanDay?.some(PlanDay(year: 2026, month: 12, day: 14))),
            ("threeDays", PlanDay?.some(PlanDay(year: 2026, month: 12, day: 11))),
            ("yesterday", PlanDay?.some(PlanDay(year: 2026, month: 12, day: 13))),
            ("alsoToday", PlanDay?.some(PlanDay(year: 2026, month: 12, day: 14))),
        ]
        let ordered = WaitingRule.followUpOrder(rows, followUp: { $0.1 }).map(\.0)
        #expect(ordered == ["threeDays", "yesterday", "today", "alsoToday"])
    }

    @Test func dormantOrder_earliestFirst_noneLast() {
        let rows = [
            ("none", PlanDay?.none),
            ("later", PlanDay?.some(PlanDay(year: 2026, month: 12, day: 28))),
            ("soon", PlanDay?.some(PlanDay(year: 2026, month: 12, day: 16))),
            ("alsoNone", PlanDay?.none),
        ]
        let ordered = WaitingRule.dormantOrder(rows, followUp: { $0.1 }).map(\.0)
        #expect(ordered == ["soon", "later", "none", "alsoNone"])
    }

    @Test func waitedDays_countsCalendarDays() {
        let today = Self.today
        #expect(WaitingRule.waitedDays(since: today, today: today, calendar: Self.calendar) == 0)
        #expect(WaitingRule.waitedDays(since: PlanDay(year: 2026, month: 12, day: 9), today: today, calendar: Self.calendar) == 5)
        #expect(WaitingRule.waitedDays(since: PlanDay(year: 2026, month: 11, day: 23), today: today, calendar: Self.calendar) == 21)
    }

    @Test func waitedDays_isNeverNegative() {
        // A mark set "tomorrow" after a time zone change must not report a negative duration.
        let tomorrow = PlanDay(year: 2026, month: 12, day: 15)
        #expect(WaitingRule.waitedDays(since: tomorrow, today: Self.today, calendar: Self.calendar) == 0)
    }

    @Test func quickFollowUpDays_are1_3_7_14() {
        #expect(WaitingRule.quickFollowUpDays == [1, 3, 7, 14])
        #expect(WaitingRule.allowedDefaultDays == 0...30)
    }
}
