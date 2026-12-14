import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The texts of the waiting marks: the badge under a task title, the spoken form, the head of the section and the hint rows.
@MainActor
struct WaitingTextTests {
    let calendar = testCalendar()
    let german = Locale(identifier: "de_DE")
    /// Monday, 14 December 2026.
    let today = PlanDay(year: 2026, month: 12, day: 14)

    private func day(_ offset: Int) -> PlanDay { today.adding(days: offset, calendar: calendar) }

    private func info(person: String = "Anna Weber", followUp: PlanDay?, sinceDays: Int = 5) -> WaitingInfo {
        WaitingInfo(personName: person, note: "Geheim", followUp: followUp, since: day(-sinceDays))
    }

    private func badge(_ info: WaitingInfo, _ state: WaitingState, due: DueDate? = nil) -> WaitingBadge? {
        WaitingText.badge(info: info, state: state, due: due, today: today, calendar: calendar, locale: german)
    }

    @Test func badge_followUpToday() {
        let result = badge(info(followUp: today), .followUpDue)
        #expect(result?.text == "Anna Weber · Nachfassen heute")
        #expect(result?.isDue == true)
    }

    @Test func badge_followUpSinceWeekday_withinSixDays() {
        // Friday, three days back.
        #expect(badge(info(person: "@jonas-k", followUp: day(-3)), .followUpDue)?.text == "@jonas-k · Nachfassen seit Fr.")
        #expect(badge(info(person: "@jonas-k", followUp: day(-6)), .followUpDue)?.text == "@jonas-k · Nachfassen seit Di.")
    }

    @Test func badge_followUpSinceDate_olderThanSixDays() {
        #expect(badge(info(followUp: day(-7)), .followUpDue)?.text == "Anna Weber · Nachfassen seit 07.12.")
    }

    @Test func badge_followUpWithoutPerson() {
        #expect(badge(info(person: "", followUp: today), .followUpDue)?.text == "Nachfassen heute")
    }

    @Test func badge_dormant_withPersonDateAndSince() {
        let result = badge(info(person: "Hr. Brandt", followUp: day(2), sinceDays: 5), .dormant)
        #expect(result?.isDue == false)
        let text = result?.text ?? ""
        #expect(text.hasPrefix("Hr. Brandt · Nachfassen Mi."))
        #expect(text.contains("16. Dez"))
        #expect(text.hasSuffix(" · seit 5 Tagen"))
    }

    @Test func badge_withoutPerson() {
        #expect(badge(info(person: "", followUp: day(3), sinceDays: 21), .dormant)?.text.hasPrefix("ohne Person · Nachfassen ") == true)
        #expect(badge(info(person: "", followUp: day(3), sinceDays: 21), .dormant)?.text.hasSuffix(" · seit 3 Wochen") == true)
    }

    @Test func badge_withoutDate_namesDue() {
        let due = DueDate(year: 2026, month: 12, day: 18)
        let text = badge(info(person: "Lea", followUp: nil), .dormant, due: due)?.text ?? ""
        #expect(text.hasPrefix("Lea · ohne Nachfassdatum · fällig "))
        #expect(text.contains("18. Dez"))
        // Without a due date either, the time of waiting stands in its place.
        #expect(badge(info(person: "Lea", followUp: nil, sinceDays: 2), .dormant)?.text == "Lea · ohne Nachfassdatum · seit 2 Tagen")
    }

    @Test func badge_dueReached_waitsForPerson() {
        #expect(badge(info(person: "Kanzlei Brandt", followUp: day(2)), .dueReached)?.text == "wartet auf Kanzlei Brandt")
        #expect(badge(info(person: "", followUp: day(2)), .dueReached)?.text == "wartet")
        #expect(badge(info(followUp: day(2)), .none) == nil)
        #expect(WaitingText.badge(info: nil, state: .none, due: nil, today: today, calendar: calendar, locale: german) == nil)
    }

    @Test func since_today_yesterday_days_weeks() {
        #expect(WaitingText.since(days: 0) == "seit heute")
        #expect(WaitingText.since(days: -2) == "seit heute")
        #expect(WaitingText.since(days: 1) == "seit gestern")
        #expect(WaitingText.since(days: 5) == "seit 5 Tagen")
        #expect(WaitingText.since(days: 13) == "seit 13 Tagen")
        #expect(WaitingText.since(days: 14) == "seit 2 Wochen")
        #expect(WaitingText.since(days: 21) == "seit 3 Wochen")
    }

    @Test func accessibility_spellsOutTheDay() {
        let dormant = badge(info(followUp: day(2)), .dormant)
        #expect(dormant?.spoken == "wartet auf Anna Weber, nachfassen Mittwoch, 16. Dezember")
        #expect(badge(info(person: "Lea", followUp: nil), .dormant)?.spoken == "wartet auf Lea, ohne Nachfassdatum")
        #expect(badge(info(followUp: today), .followUpDue)?.spoken == "wartet auf Anna Weber, nachfassen heute")
        // The spoken text becomes part of the row label.
        let item = makeTask("Angebot", source: .local)
        let label = TaskRowText.accessibilityLabel(item: item, isRecurring: false, now: testNow(), calendar: calendar,
                                                   waiting: dormant?.spoken)
        #expect(label == "Angebot, local, wartet auf Anna Weber, nachfassen Mittwoch, 16. Dezember")
    }

    @Test func headerValue_collapsedAndExpanded() {
        #expect(WaitingText.headerValue(expanded: false) == "eingeklappt")
        #expect(WaitingText.headerValue(expanded: true) == "aufgeklappt")
        #expect(WaitingText.headerLabel(count: 4) == "Warte auf, 4 Aufgaben")
        #expect(WaitingText.headerLabel(count: 1) == "Warte auf, 1 Aufgabe")
    }

    // MARK: Hint rows

    private func mark(key: String, reason: WaitingDetachedReason? = nil, detail: String = "", followUp: PlanDay? = nil,
                      person: String = "Hr. Brandt") -> WaitingMarkValue {
        WaitingMarkValue(taskKey: key, personName: person, friendID: nil, note: "", followUp: followUp, createdAt: testNow(),
                         updatedAt: testNow(), title: "Steuerbescheid abwarten", containerName: "Privat", urlString: nil,
                         detachedSince: testNow(), detachedReason: reason, detachedDetail: detail, since: day(-8))
    }

    @Test func detached_unknownReason_perSource() {
        #expect(WaitingText.detachedReason(mark(key: "reminders:x")) == "Nicht mehr in Erinnerungen: dort erledigt oder gelöscht.")
        #expect(WaitingText.detachedReason(mark(key: "github:x")) == "Nicht mehr in deinen GitHub-Listen.")
        #expect(WaitingText.detachedReason(mark(key: "local:00000000-0000-0000-0000-000000000001")) == "Nicht mehr in deinen Listen.")
    }

    @Test func detached_handedOver_namesAssignees() {
        #expect(WaitingText.detachedReason(mark(key: "github:x", reason: .handedOver, detail: "@mira"))
                == "Vergeben an @mira · nicht mehr in deinen Listen.")
        #expect(WaitingText.detachedReason(mark(key: "github:x", reason: .handedOver)) == "Vergeben · nicht mehr in deinen Listen.")
        #expect(WaitingText.detachedReason(mark(key: "github:x", reason: .noProject)) == "In keinem Projekt mehr.")
        #expect(WaitingText.detachedReason(mark(key: "github:x", reason: .doneInSelection)) == "In der Auswahl erledigt.")
    }

    @Test func detached_pastFollowUp_saysWas() {
        let past = WaitingText.detachedBadge(mark(key: "github:x", followUp: day(-2)), today: today, calendar: calendar)
        #expect(past.hasPrefix("Hr. Brandt · Nachfassen war "))
        let future = WaitingText.detachedBadge(mark(key: "github:x", followUp: day(2)), today: today, calendar: calendar)
        #expect(future.hasPrefix("Hr. Brandt · Nachfassen ") && !future.contains("war"))
        #expect(WaitingText.detachedBadge(mark(key: "github:x", person: ""), today: today, calendar: calendar) == "ohne Nachfassdatum")
    }
}
