import Foundation
import Testing
@testable import TagwerkCore

/// The rules of the friend lamp (calendar days, gregorian, UTC). All names are invented.
struct FriendLampTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int) -> PlanDay { PlanDay(year: year, month: month, day: day) }

    private func input(rhythm: Int = 14, _ contacts: [FriendContact] = [], snoozedUntil: PlanDay? = nil, paused: Bool = false,
                       name: String = "Weber Jonas", birthday: FriendBirthday? = nil) -> FriendLampInput {
        FriendLampInput(sortName: name, rhythmDays: rhythm, contacts: contacts, snoozedUntil: snoozedUntil, isPaused: paused, birthday: birthday)
    }

    private func met(_ day: PlanDay) -> FriendContact { FriendContact(day: day, kind: .met) }
    private func called(_ day: PlanDay) -> FriendContact { FriendContact(day: day, kind: .called) }
    private func wrote(_ day: PlanDay) -> FriendContact { FriendContact(day: day, kind: .wrote) }

    private func status(_ input: FriendLampInput, today: PlanDay) -> FriendLampStatus {
        FriendLamp.status(input, today: today, calendar: calendar)
    }

    // MARK: Weights and rests

    @Test func weights_callCountsInFull() {
        #expect(FriendContactKind.met.weightQuarters == 4)
        #expect(FriendContactKind.called.weightQuarters == 4)
        #expect(FriendContactKind.wrote.weightQuarters == 1)
    }

    @Test func restDays_roundsUp() {
        #expect(FriendLamp.restDays(kind: .met, rhythmDays: 14) == 14)
        #expect(FriendLamp.restDays(kind: .called, rhythmDays: 14) == 14)
        #expect(FriendLamp.restDays(kind: .wrote, rhythmDays: 14) == 4)
        #expect(FriendLamp.restDays(kind: .wrote, rhythmDays: 28) == 7)
        #expect(FriendLamp.restDays(kind: .wrote, rhythmDays: 1) == 1)
    }

    @Test func warningDays_isAtLeastTwo() {
        let rhythms = [14, 28, 84, 7, 2, 1]
        #expect(rhythms.map { FriendLamp.warningDays(rhythmDays: $0) } == [4, 7, 21, 2, 2, 2])
    }

    // MARK: The examples of the design (rhythm 14, today 12 December 2026)

    @Test func example_meetingThreeWeeksAgo_isRed() {
        let result = status(input([met(day(2026, 11, 21))]), today: day(2026, 12, 12))
        #expect(result.dueDay == day(2026, 12, 5))
        #expect(result.daysLeft == -7)
        #expect(result.level == .red)
    }

    @Test func example_messageToday_turnsYellow() {
        let result = status(input([met(day(2026, 11, 21)), wrote(day(2026, 12, 12))]), today: day(2026, 12, 12))
        #expect(result.dueDay == day(2026, 12, 16))
        #expect(result.daysLeft == 4)
        #expect(result.warningDays == 4)
        #expect(result.level == .yellow)
    }

    @Test func example_meetingToday_turnsGreen() {
        let result = status(input([met(day(2026, 11, 21)), met(day(2026, 12, 12))]), today: day(2026, 12, 12))
        #expect(result.dueDay == day(2026, 12, 26))
        #expect(result.daysLeft == 14)
        #expect(result.level == .green)
    }

    @Test func example_callToday_turnsGreenLikeAMeeting() {
        let result = status(input([met(day(2026, 11, 21)), called(day(2026, 12, 12))]), today: day(2026, 12, 12))
        #expect(result.dueDay == day(2026, 12, 26))
        #expect(result.level == .green)
    }

    // MARK: Rules

    @Test func weakerContact_neverShortensTheRest() {
        let result = status(input(rhythm: 28, [met(day(2026, 12, 1)), wrote(day(2026, 12, 2))]), today: day(2026, 12, 3))
        #expect(result.dueDay == day(2026, 12, 29))
        #expect(result.deciding == met(day(2026, 12, 1)))
    }

    @Test func boundaries_fourWeeks() {
        let start = day(2026, 12, 1)
        let person = input(rhythm: 28, [met(start)])
        let atDay20 = status(person, today: start.adding(days: 20, calendar: calendar))
        #expect(atDay20.level == .green && atDay20.daysLeft == 8)
        let atDay21 = status(person, today: start.adding(days: 21, calendar: calendar))
        #expect(atDay21.level == .yellow && atDay21.daysLeft == 7)
        let atDay27 = status(person, today: start.adding(days: 27, calendar: calendar))
        #expect(atDay27.level == .yellow && atDay27.daysLeft == 1)
        let atDay28 = status(person, today: start.adding(days: 28, calendar: calendar))
        #expect(atDay28.level == .red && atDay28.daysLeft == 0)
    }

    @Test func noContact_isOpen_evenWhenSnoozed() {
        let today = day(2026, 12, 12)
        let result = status(input(snoozedUntil: today.adding(days: 7, calendar: calendar)), today: today)
        #expect(result.level == .open)
        #expect(result.dueDay == nil && result.daysLeft == nil)
        #expect(!result.isSnoozed)
    }

    @Test func paused_winsOverEverything() {
        let result = status(input([met(day(2026, 11, 1))], paused: true), today: day(2026, 12, 12))
        #expect(result.level == .paused)
        let withoutContact = status(input(paused: true), today: day(2026, 12, 12))
        #expect(withoutContact.level == .paused)
    }

    @Test func snooze_movesTheDueDay() {
        let today = day(2026, 12, 12)
        let snoozeDay = today.adding(days: 7, calendar: calendar)
        let result = status(input(rhythm: 14, [met(day(2026, 11, 1))], snoozedUntil: snoozeDay), today: today)
        #expect(result.dueDay == snoozeDay)
        #expect(result.level == .green)
        #expect(result.isSnoozed)
    }

    @Test func snooze_earlierThanRest_isIgnored() {
        let today = day(2026, 12, 12)
        let result = status(input(rhythm: 14, [met(day(2026, 12, 10))], snoozedUntil: day(2026, 12, 15)), today: today)
        #expect(result.dueDay == day(2026, 12, 24))
        #expect(!result.isSnoozed)
    }

    @Test func snooze_inThePast_isNotMarkedAsSnoozed() {
        let today = day(2026, 12, 12)
        let result = status(input(rhythm: 14, [met(day(2026, 11, 1))], snoozedUntil: day(2026, 12, 5)), today: today)
        #expect(result.dueDay == day(2026, 12, 5))
        #expect(!result.isSnoozed)
    }

    @Test func lastMet_ignoresCallsAndMessages() {
        let result = status(input([met(day(2026, 12, 1)), called(day(2026, 12, 10))]), today: day(2026, 12, 12))
        #expect(result.lastMet == day(2026, 12, 1))
        #expect(result.deciding?.kind == .called)
    }

    @Test func lastMet_isNilWithoutAMeeting() {
        let result = status(input([called(day(2026, 12, 10))]), today: day(2026, 12, 12))
        #expect(result.lastMet == nil)
    }

    @Test func rhythm_isClamped() {
        let zero = status(input(rhythm: 0, [met(day(2026, 12, 1))]), today: day(2026, 12, 1))
        #expect(zero.dueDay == day(2026, 12, 2))
        #expect(zero.warningDays == 2)
        let huge = status(input(rhythm: 1000, [met(day(2026, 12, 1))]), today: day(2026, 12, 1))
        #expect(huge.dueDay == day(2026, 12, 1).adding(days: 365, calendar: calendar))
        #expect(FriendLamp.restDays(kind: .wrote, rhythmDays: 1000) == 92)
        #expect(FriendLamp.warningDays(rhythmDays: 0) == 2)
    }

    @Test func rhythm_customOverridesCircle() {
        let rhythm = FriendRhythm()
        #expect(rhythm.days(circle: .close, custom: 7) == 7)
        #expect(rhythm.days(circle: .close, custom: nil) == 14)
        #expect(rhythm.days(circle: .friends, custom: nil) == 28)
        #expect(rhythm.days(circle: .acquaintances, custom: nil) == 84)
        #expect(rhythm.days(circle: .friends, custom: 0) == 1)
        #expect(rhythm.days(circle: .friends, custom: 999) == 365)
    }

    @Test func yearEnd_countsCalendarDays() {
        let result = status(input(rhythm: 14, [met(day(2026, 12, 25))]), today: day(2027, 1, 5))
        #expect(result.dueDay == day(2027, 1, 8))
        #expect(result.daysLeft == 3)
        #expect(result.level == .yellow)
    }

    @Test func daysLeft_isRightAcrossASpringForwardInBerlin() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let person = input(rhythm: 28, [met(day(2027, 3, 20))])
        // Due on 17 April; 27 March 2027 is two days before the change on 28 March.
        let result = FriendLamp.status(person, today: day(2027, 3, 27), calendar: berlin)
        #expect(result.dueDay == day(2027, 4, 17))
        #expect(result.daysLeft == 21)
    }
}
