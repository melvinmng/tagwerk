import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The texts of the day page for waiting tasks. Reference: Wednesday, 18 November 2026. All names are invented.
struct DayWaitingTextTests {
    let calendar = Calendar.tagwerk
    let today = PlanDay(year: 2026, month: 11, day: 18)

    private func later(_ days: Int) -> PlanDay { today.adding(days: days, calendar: calendar) }

    private func info(_ person: String, followUp: PlanDay?) -> WaitingInfo {
        WaitingInfo(personName: person, note: "Geheime Notiz", followUp: followUp, since: later(-5))
    }

    @Test func hint_singularAndPlural() {
        #expect(DayWaitingText.hintTitle(count: 1) == "1 wartende Aufgabe ruht")
        #expect(DayWaitingText.hintTitle(count: 4) == "4 wartende Aufgaben ruhen")
    }

    @Test func hint_withoutNextFollowUp_hasOneLine() {
        #expect(DayWaitingText.hintNextFollowUp(nil, calendar: calendar) == nil)
        let line = DayWaitingText.hintNextFollowUp(later(5), calendar: calendar)
        #expect(line?.hasPrefix("nächste Wiedervorlage ") == true)
    }

    @Test func followUpLine_today_namesPersonAndDay() {
        #expect(DayWaitingText.followUpLine(info("Anna Weber", followUp: today), today: today, calendar: calendar)
                == "Anna Weber · Nachfassen heute")
        #expect(DayWaitingText.followUpLine(info("", followUp: today), today: today, calendar: calendar) == "Nachfassen heute")
        #expect(DayWaitingText.followUpLine(info("  ", followUp: today), today: today, calendar: calendar) == "Nachfassen heute")
    }

    @Test func followUpLine_sinceWeekday_withinSixDays() {
        let line = DayWaitingText.followUpLine(info("@jonas-k", followUp: later(-3)), today: today, calendar: calendar)
        // Sunday, 15 November.
        #expect(line == "@jonas-k · Nachfassen seit So.")
        let sixDays = DayWaitingText.followUpWhen(later(-6), today: today, calendar: calendar)
        // Thursday, 12 November.
        #expect(sixDays == "Nachfassen seit Do.")
    }

    @Test func followUpWhen_olderThanSixDays_namesTheDate() {
        // Wednesday, 11 November.
        let date = DateText.numericDay(later(-7), calendar: calendar)
        #expect(DayWaitingText.followUpWhen(later(-7), today: today, calendar: calendar) == "Nachfassen seit \(date)")
    }

    @Test func rowNote_followsTheState() {
        let waiting = info("Kanzlei Brandt", followUp: later(2))
        #expect(DayWaitingText.rowNote(state: .none, info: waiting, today: today, calendar: calendar) == nil)
        #expect(DayWaitingText.rowNote(state: .dueReached, info: nil, today: today, calendar: calendar) == nil)
        #expect(DayWaitingText.rowNote(state: .dueReached, info: waiting, today: today, calendar: calendar) == "wartet auf Kanzlei Brandt")
        #expect(DayWaitingText.rowNote(state: .dueReached, info: info("", followUp: nil), today: today, calendar: calendar) == "wartet")
        #expect(DayWaitingText.rowNote(state: .followUpDue, info: info("Mira", followUp: today), today: today, calendar: calendar)
                == "Mira · Nachfassen heute")
    }

    @Test func panelSummary_countsTheFollowUps() {
        #expect(DayWaitingText.panelSummary(count: 2) == "2 nachfassen")
    }

    @Test func footer_saysTheyCountOnceCommitted() {
        #expect(DayWaitingText.followUpFooter == "Zählt erst zur Auslastung, wenn du es einplanst.")
    }
}
