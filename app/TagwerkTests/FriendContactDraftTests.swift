import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The rules behind the sheet "Kontakt festhalten": the day the person is due again, the limit of the day, and the hint for a message.
struct FriendContactDraftTests {
    private let calendar = testCalendar()
    private let today = PlanDay(year: 2026, month: 11, day: 18)

    private func person(rhythm: Int = 14, _ contacts: [FriendContact] = []) -> FriendLampInput {
        FriendLampInput(sortName: "Weber Jonas", rhythmDays: rhythm, contacts: contacts)
    }

    private func ago(_ days: Int) -> PlanDay { today.adding(days: -days, calendar: calendar) }

    @Test func newNoteProtectsOnlyTextThatWouldBeSaved() {
        var draft = FriendContactDraft(day: today)
        #expect(!draft.hasNoteChanges)
        draft.note = "  \n"
        #expect(!draft.hasNoteChanges)
        draft.note = "Umzug\nbesprochen"
        #expect(draft.hasNoteChanges)
        draft.note = ""
        #expect(!draft.hasNoteChanges)
    }

    @Test func editingProtectsReplacementAndDeletionUntilTheNoteIsRestored() {
        var draft = FriendContactDraft(day: today, note: "Umzug besprochen")
        draft.kind = .called
        draft.day = ago(1)
        #expect(!draft.hasNoteChanges)
        draft.note = "Umzug geplant"
        #expect(draft.hasNoteChanges)
        draft.note = ""
        #expect(draft.hasNoteChanges)
        draft.note = " Umzug besprochen\n"
        #expect(!draft.hasNoteChanges)
    }

    @Test func consequence_namesTheNewDueDay() {
        // A message holds a quarter of 14 days, rounded up: 4 days.
        let draft = FriendContactDraft(kind: .wrote, day: today)
        #expect(draft.dueDay(existing: person(), today: today, calendar: calendar) == today.adding(days: 4, calendar: calendar))
        // A meeting and a call hold the whole rhythm.
        #expect(FriendContactDraft(kind: .called, day: today).dueDay(existing: person(), today: today, calendar: calendar)
                == today.adding(days: 14, calendar: calendar))
    }

    @Test func consequence_keepsALaterRest() {
        // A meeting today holds 14 days; a message on top of it does not shorten that.
        let existing = person([FriendContact(day: today, kind: .met)])
        let draft = FriendContactDraft(kind: .wrote, day: today)
        #expect(draft.dueDay(existing: existing, today: today, calendar: calendar) == today.adding(days: 14, calendar: calendar))
    }

    @Test func consequence_ignoresLaterAndPause() {
        var existing = person([FriendContact(day: ago(30), kind: .met)])
        existing.snoozedUntil = today.adding(days: 5, calendar: calendar)
        existing.isPaused = true
        // Saving ends the "Später", and the pause is no part of the question.
        let draft = FriendContactDraft(kind: .wrote, day: today)
        #expect(draft.dueDay(existing: existing, today: today, calendar: calendar) == today.adding(days: 4, calendar: calendar))
    }

    @Test func date_cannotBeInTheFuture() {
        let tomorrow = today.adding(days: 1, calendar: calendar)
        #expect(FriendContactDraft.limited(tomorrow, today: today) == today)
        #expect(FriendContactDraft.limited(ago(3), today: today) == ago(3))
        #expect(FriendContactDraft(day: tomorrow).isInTheFuture(today: today))
        #expect(!FriendContactDraft(day: today).isInTheFuture(today: today))
    }

    @Test func messageHint_namesQuarterOfRhythm() {
        let draft = FriendContactDraft(kind: .wrote, day: today)
        #expect(draft.messageHint(rhythmDays: 14) == "Eine Nachricht hält ein Viertel des Rhythmus (4 von 14 Tagen).")
        #expect(FriendContactDraft(kind: .met, day: today).messageHint(rhythmDays: 14) == nil)
        #expect(FriendContactDraft(kind: .called, day: today).messageHint(rhythmDays: 14) == nil)
    }

    @Test func duplicates_looksAtDayAndKind() {
        let contacts = [FriendContact(day: today, kind: .met), FriendContact(day: ago(1), kind: .wrote)]
        #expect(FriendContactDraft(kind: .met, day: today).duplicates(in: contacts))
        #expect(!FriendContactDraft(kind: .wrote, day: today).duplicates(in: contacts))
        #expect(!FriendContactDraft(kind: .met, day: ago(1)).duplicates(in: contacts))
    }
}
