import Foundation
import Testing
@testable import TagwerkCore

/// What the calendar keeps of a reminder at a time of day on an entry with a time (plan KE6b). All data is invented.
struct ReminderStoredDistanceTests {
    let calendar = makeCalendar()
    let german = Locale(identifier: "de_DE")
    let english = Locale(identifier: "en_US")

    /// An entry on Friday, 20 Nov 2026 at 10:00.
    private var start: Date { instant(2026, 11, 20, 10, 0, in: calendar) }

    private func stored(_ offset: ReminderOffset, start: Date? = nil, isAllDay: Bool = false) -> ReminderStoredDistance? {
        ReminderStoredDistance.of(offset, start: start ?? self.start, isAllDay: isAllDay, calendar: calendar)
    }

    private func note(_ offset: ReminderOffset, locale: Locale, isAllDay: Bool = false) -> String? {
        ReminderStoredDistance.note(for: offset, start: start, isAllDay: isAllDay, subject: .event, locale: locale, calendar: calendar)
    }

    @Test func dayBeforeAt18_forAnEventAt10_is16Hours() {
        #expect(stored(.at(daysBefore: 1, hour: 18, minute: 0)) == .distance(.before(amount: 16, unit: .hours)))
    }

    @Test func wholeDays_readAsDays() {
        // "1 day before at 10:00" for an event at 10:00 is exactly one day, which reads back as "1 Tag vorher".
        #expect(stored(.at(daysBefore: 1, hour: 10, minute: 0)) == .distance(.before(amount: 1, unit: .days)))
        #expect(stored(.at(daysBefore: 7, hour: 10, minute: 0)) == .distance(.before(amount: 1, unit: .weeks)))
    }

    @Test func minutesStayMinutes() {
        #expect(stored(.at(daysBefore: 0, hour: 9, minute: 30)) == .distance(.before(amount: 30, unit: .minutes)))
    }

    @Test func sameDayAfterTheStart_isAfterStart() {
        #expect(stored(.at(daysBefore: 0, hour: 18, minute: 0)) == .afterStart)
    }

    @Test func atTheStart_isTheDistanceZero() {
        #expect(stored(.at(daysBefore: 0, hour: 10, minute: 0)) == .distance(.before(amount: 0, unit: .minutes)))
    }

    @Test func allDay_hasNoNote() {
        let offset = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)
        #expect(stored(offset, isAllDay: true) == nil)
        #expect(note(offset, locale: german, isAllDay: true) == nil)
    }

    @Test func relativeDistance_hasNoNote() {
        for offset in [ReminderOffset.before(amount: 15, unit: .minutes), .before(amount: 2, unit: .days), .before(amount: 0, unit: .minutes)] {
            #expect(stored(offset) == nil)
            #expect(note(offset, locale: german) == nil)
        }
    }

    @Test func fixedMoment_hasNoNote() {
        #expect(stored(.absolute(start.addingTimeInterval(-3600))) == nil)
    }

    @Test func daylightSavingDay_usesTheRealDistance() {
        // 25 Oct 2026 has 25 hours: from "1 day before at 18:00" (24 Oct) to 10:00 on the 25th are 17 hours, not 16.
        let changeDay = instant(2026, 10, 25, 10, 0, in: calendar)
        #expect(stored(.at(daysBefore: 1, hour: 18, minute: 0), start: changeDay) == .distance(.before(amount: 17, unit: .hours)))
    }

    @Test func note_german_namesTheStoredDistance() {
        #expect(note(.at(daysBefore: 1, hour: 18, minute: 0), locale: german)
            == "Der Kalender speichert das als „16 Stunden vorher“. Verschiebst du den Termin, verschiebt sich der Hinweis mit.")
    }

    @Test func note_german_afterTheStart() {
        #expect(note(.at(daysBefore: 0, hour: 18, minute: 0), locale: german)
            == "Liegt nach dem Beginn. Der Kalender kann das nicht als Hinweis vor dem Termin speichern.")
    }

    @Test func note_isLocalizedInBothLanguages() throws {
        let distanceNote = try #require(note(.at(daysBefore: 1, hour: 18, minute: 0), locale: english))
        #expect(distanceNote.hasPrefix("The calendar stores this as"))
        #expect(distanceNote.contains("16 hours"))
        let afterNote = try #require(note(.at(daysBefore: 0, hour: 18, minute: 0), locale: english))
        #expect(afterNote.hasPrefix("This is after the start."))
    }
}
