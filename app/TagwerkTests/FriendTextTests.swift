import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The texts of the friends that are computed from data. The simulator runs the tests in German.
struct FriendTextTests {
    @Test func circleName_namesTheThreeCircles() {
        #expect(FriendText.circleName(.close) == "Enge Freunde")
        #expect(FriendText.circleName(.friends) == "Freunde")
        #expect(FriendText.circleName(.acquaintances) == "Bekannte")
    }

    @Test func initials_takeTheFirstAndTheLastWord() {
        #expect(FriendText.initials(of: "Jonas Weber") == "JW")
        #expect(FriendText.initials(of: "Mia") == "M")
        #expect(FriendText.initials(of: "  anna  maria  schulz ") == "AS")
        #expect(FriendText.initials(of: "") == "")
    }

    @Test func birthdayText_namesDayAndMonthInTheLanguageOfTheLocale() {
        #expect(FriendText.birthdayText(FriendBirthday(month: 3, day: 4), locale: Locale(identifier: "de_DE")) == "4. März")
        #expect(FriendText.birthdayText(FriendBirthday(month: 3, day: 4), locale: Locale(identifier: "en_US")) == "March 4")
        // The 29th of February is a real date for the text.
        #expect(!FriendText.birthdayText(FriendBirthday(month: 2, day: 29), locale: Locale(identifier: "de_DE")).isEmpty)
    }

    @Test func importSummary_namesWhatHappened() {
        #expect(FriendText.importSummary(FriendImportReport(added: 2, updated: 1, skipped: 0)) == "2 übernommen, 1 aktualisiert")
        #expect(FriendText.importSummary(FriendImportReport(added: 1, updated: 0, skipped: 2)) == "1 übernommen, 2 ohne Namen übersprungen")
        #expect(FriendText.importSummary(FriendImportReport()) == "Nichts übernommen")
    }

    @Test func importTitle_andNote_separateOneFromMany() {
        #expect(FriendText.importTitle(count: 1) == "1 Person übernehmen")
        #expect(FriendText.importTitle(count: 3) == "3 Personen übernehmen")
        #expect(FriendText.withoutNameNote(count: 1) == "1 Kontakt ohne Namen wird übersprungen.")
        #expect(FriendText.withoutNameNote(count: 2) == "2 Kontakte ohne Namen werden übersprungen.")
    }

    // MARK: Lamp texts

    private let calendar = testCalendar()
    /// A Saturday.
    private let today = PlanDay(year: 2026, month: 12, day: 12)
    private let german = Locale(identifier: "de_DE")

    private func ago(_ days: Int) -> PlanDay { today.adding(days: -days, calendar: calendar) }

    private func status(rhythm: Int = 14, paused: Bool = false, _ contacts: [(days: Int, kind: FriendContactKind)]) -> FriendLampStatus {
        FriendLamp.status(FriendLampInput(sortName: "Weber Jonas", rhythmDays: rhythm,
                                          contacts: contacts.map { FriendContact(day: ago($0.days), kind: $0.kind) }, isPaused: paused),
                          today: today, calendar: calendar)
    }

    @Test func levelName_isTheTextOfTheMark() {
        #expect(FriendText.levelName(.green) == "Alles gut")
        #expect(FriendText.levelName(.yellow) == "Bald melden")
        #expect(FriendText.levelName(.red) == "Melde dich")
        #expect(FriendText.levelName(.open) == "Noch offen")
        #expect(FriendText.levelName(.paused) == "Pausiert")
    }

    @Test func restText_yellowCountsTheDaysLeft() {
        // R = 28, met 24 days ago: due in 4 days; V = 7.
        #expect(FriendText.restText(status(rhythm: 28, [(24, .met)])) == "noch 4 Tage")
        // R = 14, met 13 days ago: due tomorrow.
        #expect(FriendText.restText(status([(13, .met)])) == "noch 1 Tag")
    }

    @Test func restText_redCountsTheOverdueDays() {
        #expect(FriendText.restText(status([(21, .met)])) == "seit 7 Tagen dran")
        #expect(FriendText.restText(status([(15, .met)])) == "seit 1 Tag dran")
        #expect(FriendText.restText(status([(14, .met)])) == "heute dran")
    }

    @Test func restText_isNilForGreenOpenAndPaused() {
        #expect(FriendText.restText(status([(2, .met)])) == nil)
        #expect(FriendText.restText(status([])) == nil)
        #expect(FriendText.restText(status(paused: true, [(30, .met)])) == nil)
    }

    @Test func lastSeenText_usesTheUnitThatFits() {
        func text(_ days: Int) -> String { FriendText.lastSeenText(ago(days), today: today, calendar: calendar) }
        #expect(text(0) == "Zuletzt gesehen heute")
        #expect(text(1) == "Zuletzt gesehen gestern")
        #expect(text(5) == "Zuletzt gesehen vor 5 Tagen")
        #expect(text(13) == "Zuletzt gesehen vor 13 Tagen")
        #expect(text(14) == "Zuletzt gesehen vor 2 Wochen")
        #expect(text(42) == "Zuletzt gesehen vor 6 Wochen")
        #expect(text(59) == "Zuletzt gesehen vor 8 Wochen")
        #expect(text(60) == "Zuletzt gesehen vor 2 Monaten")
        #expect(text(200) == "Zuletzt gesehen vor 6 Monaten")
        #expect(text(365) == "Zuletzt gesehen vor 1 Jahr")
        #expect(text(800) == "Zuletzt gesehen vor 2 Jahren")
    }

    @Test func historyText_withoutAnyEntry_saysNoDateYet() {
        #expect(FriendText.historyText(status([]), today: today, calendar: calendar, locale: german) == "Noch kein Datum")
    }

    @Test func historyText_ofAMeeting_isTheLastSeenText() {
        #expect(FriendText.historyText(status([(21, .met), (33, .wrote), (42, .met)]), today: today, calendar: calendar, locale: german)
            == "Zuletzt gesehen vor 3 Wochen")
    }

    @Test func historyText_namesTheCallThatDecidesTheLamp() {
        // The call five days ago ends the rest last; the last meeting was 30 days ago.
        let text = FriendText.historyText(status([(5, .called), (30, .met)]), today: today, calendar: calendar, locale: german)
        #expect(text.hasPrefix("Telefoniert am "))
        #expect(text.hasSuffix(" · Zuletzt gesehen vor 4 Wochen"))
        // Without any meeting only the call is named.
        let onlyCall = FriendText.historyText(status([(5, .called)]), today: today, calendar: calendar, locale: german)
        #expect(onlyCall.hasPrefix("Telefoniert am ") && !onlyCall.contains("Zuletzt gesehen"))
    }

    @Test func contactText_saysTodayAndYesterdayInWords() {
        func text(_ days: Int, _ kind: FriendContactKind) -> String {
            FriendText.contactText(FriendContact(day: ago(days), kind: kind), today: today, calendar: calendar, locale: german)
        }
        #expect(text(0, .called) == "Heute telefoniert")
        #expect(text(1, .called) == "Gestern telefoniert")
        #expect(text(0, .wrote) == "Heute geschrieben")
        #expect(text(1, .wrote) == "Gestern geschrieben")
        #expect(text(3, .wrote).hasPrefix("Geschrieben am "))
        // A week or more ago the date replaces the weekday.
        #expect(text(10, .called).hasPrefix("Telefoniert am ") && text(10, .called).contains("Dez"))
    }

    @Test func detailLine_appendsTheRest() {
        #expect(FriendText.detailLine(status([(21, .met)]), today: today, calendar: calendar, locale: german)
            == "Zuletzt gesehen vor 3 Wochen · seit 7 Tagen dran")
        #expect(FriendText.detailLine(status([(2, .met)]), today: today, calendar: calendar, locale: german) == "Zuletzt gesehen vor 2 Tagen")
    }

    @Test func rowLabel_readsNameLevelAndRest() {
        #expect(FriendText.rowLabel(name: "Jonas Weber", status: status([(21, .met)])) == "Jonas Weber, Melde dich, seit 7 Tagen dran")
        #expect(FriendText.rowLabel(name: "Tim Krüger", status: status([(2, .met)])) == "Tim Krüger, Alles gut")
        #expect(FriendText.rowLabel(name: "Sophie Brandt", status: status([])) == "Sophie Brandt, Noch offen")
    }

    // MARK: Entry row

    @Test func entrySubtitle_inAllFourStates() {
        #expect(FriendText.entrySubtitle(hasFriends: false, redNames: [], yellowNames: []) == "Freunde hinzufügen")
        #expect(FriendText.entrySubtitle(hasFriends: true, redNames: ["David"], yellowNames: ["Lea"]) == "David melden")
        #expect(FriendText.entrySubtitle(hasFriends: true, redNames: ["David", "Jonas"], yellowNames: []) == "David und Jonas melden")
        #expect(FriendText.entrySubtitle(hasFriends: true, redNames: ["David", "Jonas", "Ben", "Nina"], yellowNames: [])
            == "David, Jonas und 2 weitere melden")
        #expect(FriendText.entrySubtitle(hasFriends: true, redNames: [], yellowNames: ["Lea"]) == "Bald: Lea")
        #expect(FriendText.entrySubtitle(hasFriends: true, redNames: [], yellowNames: ["Lea", "Opa Karl"]) == "Bald: Lea und 1 weitere")
        #expect(FriendText.entrySubtitle(hasFriends: true, redNames: [], yellowNames: []) == "Alles gut")
    }

    @Test func pluginTileIdentifiesWhatTheCountMeans() {
        #expect(FriendText.waitingText(count: 0) == nil)
        #expect(FriendText.waitingText(count: 1) == "1 wartet")
        #expect(FriendText.waitingText(count: 4) == "4 warten")
    }

    @Test func entryCount_isTheNumberOfRedPeople() {
        #expect(FriendText.entryCount(redCount: 0) == nil)
        #expect(FriendText.entryCount(redCount: 4) == "4")
        #expect(FriendText.entryCountSpoken(redCount: 0) == nil)
        #expect(FriendText.entryCountSpoken(redCount: 1) == "1 Person wartet")
        #expect(FriendText.entryCountSpoken(redCount: 4) == "4 Personen warten")
    }
    // MARK: Later, birthday, task

    private func snoozedStatus(until days: Int) -> FriendLampStatus {
        FriendLamp.status(FriendLampInput(sortName: "Weber Jonas", rhythmDays: 14, contacts: [FriendContact(day: ago(21), kind: .met)],
                                          snoozedUntil: today.adding(days: days, calendar: calendar)),
                          today: today, calendar: calendar)
    }

    @Test func snoozed_saysUntilWhen() {
        // Met 21 days ago and sent away for a week: still due, but not before the snooze day (a Saturday, the 19th).
        let status = snoozedStatus(until: 7)
        #expect(status.isSnoozed)
        let text = FriendText.historyText(status, today: today, calendar: calendar, locale: german)
        #expect(text == "Zuletzt gesehen vor 3 Wochen · Später bis Sa. 19. Dez.")
        // The count down to the snooze day would say it twice.
        #expect(FriendText.restText(status) == nil)
        #expect(FriendText.detailLine(status, today: today, calendar: calendar, locale: german) == text)
    }

    @Test func snoozed_afterTheSnoozeDay_saysNothingAboutIt() {
        let text = FriendText.historyText(status([(21, .met)]), today: today, calendar: calendar, locale: german)
        #expect(!text.contains("Später"))
    }

    @Test func birthdayLine_namesTheDay() {
        func text(_ days: Int) -> String {
            FriendText.upcomingBirthdayText(daysAway: days, today: today, calendar: calendar, locale: german)
        }
        #expect(text(0) == "Geburtstag heute")
        #expect(text(1) == "Geburtstag morgen")
        // Three days after the Saturday, the 12th, is a Tuesday.
        #expect(text(3) == "Geburtstag am Di. 15. Dez.")
    }

    @Test func monthName_isTheStandaloneNameInTheLanguageOfTheLocale() {
        #expect(FriendText.monthName(3, locale: german) == "März")
        #expect(FriendText.monthName(3, locale: Locale(identifier: "en_US")) == "March")
        #expect(FriendText.monthName(13, locale: german).isEmpty)
    }

    @Test func taskTitle_isTheFirstNameOnly() {
        #expect(FriendText.taskTitle(firstName: "David") == "Bei David melden")
    }

    @Test func morningTexts_nameTheTaskAndTheOthersWaiting() {
        #expect(FriendText.morningFootnote(taskTitle: "Bei David melden").hasPrefix("Legt „Bei David melden“ für heute in deine Aufgaben."))
        #expect(FriendText.othersWaitingText(count: 0) == nil)
        #expect(FriendText.othersWaitingText(count: 1) == "1 weitere Person wartet in „Freunde“.")
        #expect(FriendText.othersWaitingText(count: 3) == "3 weitere warten in „Freunde“.")
        #expect(FriendText.adoptedText(taskTitle: "Bei David melden") == "Aufgabe „Bei David melden“ angelegt.")
        #expect(FriendText.promptTitle(firstName: "David") == "Kontakt mit David festhalten?")
    }
}
