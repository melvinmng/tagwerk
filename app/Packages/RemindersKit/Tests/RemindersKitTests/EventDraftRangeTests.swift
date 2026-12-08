import Foundation
import Testing
@testable import RemindersKit

/// The start/end rules of the event editor: moving the start keeps the duration, and an inverted range is invalid.
struct EventDraftRangeTests {
    private func draft(start: TimeInterval, end: TimeInterval) -> EventDraft {
        EventDraft(title: "Meeting", start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end),
                   isAllDay: false, calendarID: "cal", notes: nil, location: nil, url: nil)
    }

    @Test func movingTheStartLaterKeepsTheDuration() {
        var draft = draft(start: 36_000, end: 39_600)
        draft.moveStart(to: Date(timeIntervalSince1970: 36_000 + 86_400))
        #expect(draft.start == Date(timeIntervalSince1970: 36_000 + 86_400))
        #expect(draft.end == Date(timeIntervalSince1970: 39_600 + 86_400))
        #expect(draft.hasValidRange)
    }

    @Test func movingTheStartEarlierKeepsTheDuration() {
        var draft = draft(start: 36_000, end: 41_400)
        draft.moveStart(to: Date(timeIntervalSince1970: 32_400))
        #expect(draft.end == Date(timeIntervalSince1970: 37_800))
    }

    @Test func aZeroLengthEventStaysZeroLength() {
        var draft = draft(start: 36_000, end: 36_000)
        draft.moveStart(to: Date(timeIntervalSince1970: 40_000))
        #expect(draft.end == draft.start)
        #expect(draft.hasValidRange)
    }

    @Test func anInvertedRangeIsInvalid() {
        #expect(!draft(start: 40_000, end: 36_000).hasValidRange)
        #expect(draft(start: 36_000, end: 36_000).hasValidRange)
        #expect(draft(start: 36_000, end: 40_000).hasValidRange)
    }

    @Test func movingTheStartOfAnInvertedDraftRepairsTheRange() {
        var draft = draft(start: 40_000, end: 36_000)
        draft.moveStart(to: Date(timeIntervalSince1970: 50_000))
        #expect(draft.hasValidRange)
    }
}
