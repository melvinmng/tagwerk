import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct FocusStartSheetTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let base = FocusTimerSettings()

    private func block(minutes: Int) -> CalendarEvent {
        CalendarEvent(id: "block", externalID: nil, calendarID: "plan", title: "Block", start: start,
                      end: start.addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: false,
                      url: nil, isBusy: true, version: "1")
    }

    private func text(_ resource: LocalizedStringResource?, in language: VoiceLanguage) -> String? {
        guard var resource else { return nil }
        resource.locale = language.locale
        return String(localized: resource)
    }

    @Test func experimentOnlyChangesTheInitialDurationAndLeavesAllChoicesAvailable() {
        var settings = base
        settings.isPomodoro = true
        func initial(_ arm: ExperimentArm?, block: Bool, last: Int? = nil) -> FocusStartChoice {
            FocusStartSheet.initialChoice(base: settings, lastMinutes: last, hasBlock: block, suggestion: arm)
        }
        #expect(initial(.a, block: true, last: 45) == .minutes(25))
        #expect(initial(.b, block: false) == .minutes(50))
        #expect(initial(nil, block: true) == .untilBlockEnd)
        #expect(initial(nil, block: false, last: 45) == .minutes(45))
        #expect(initial(nil, block: false) == .pomodoro)
        let override = FocusStartPreview(base: settings, choice: .minutes(15), block: block(minutes: 20),
                                         now: start, calendar: testCalendar())
        #expect(override.overrunMinutes == nil)
    }

    @Test func shortBlockShowsMinimumAndRemainingTime() {
        let preview = FocusStartSheet.BlockDurationPreview(block: block(minutes: 2), now: start, base: base)
        #expect(preview.remainingMinutes == 2)
        #expect(preview.timerMinutes == 5)
        #expect(text(preview.title, in: .german) == "Fokusdauer · 5 min")
        #expect(text(preview.title, in: .english) == "Focus duration · 5 min")
        #expect(text(preview.note, in: .german) == "Im Zeitblock bleiben 2 min. Die Mindestdauer beträgt 5 min.")
        #expect(text(preview.note, in: .english) == "The time block has 2 min left. The minimum focus duration is 5 min.")
    }

    @Test func normalBlockShowsDurationWithoutLimitNote() {
        let preview = FocusStartSheet.BlockDurationPreview(block: block(minutes: 60),
                                                          now: start.addingTimeInterval(20 * 60 + 5), base: base)
        #expect(preview.remainingMinutes == 40)
        #expect(preview.timerMinutes == 40)
        #expect(text(preview.title, in: .german) == "Bis Blockende · 40 min")
        #expect(text(preview.title, in: .english) == "Until end of block · 40 min")
        #expect(preview.note == nil)
    }

    @Test func longBlockShowsMaximumAndRemainingTime() {
        let preview = FocusStartSheet.BlockDurationPreview(block: block(minutes: 150), now: start, base: base)
        #expect(preview.remainingMinutes == 150)
        #expect(preview.timerMinutes == 120)
        #expect(text(preview.title, in: .german) == "Fokusdauer · 120 min")
        #expect(text(preview.title, in: .english) == "Focus duration · 120 min")
        #expect(text(preview.note, in: .german) == "Im Zeitblock bleiben 150 min. Die Höchstdauer beträgt 120 min.")
        #expect(text(preview.note, in: .english) == "The time block has 150 min left. The maximum focus duration is 120 min.")
    }

    @Test func upcomingBlockShowsItsLength() {
        let preview = FocusStartSheet.BlockDurationPreview(block: block(minutes: 30),
                                                          now: start.addingTimeInterval(-15 * 60), base: base)
        #expect(preview.timerMinutes == 30)
        #expect(text(preview.title, in: .german) == "Blockdauer · 30 min")
        #expect(text(preview.title, in: .english) == "Block duration · 30 min")
        #expect(preview.note == nil)
    }

    @Test func previewRefreshesAtStartAndAtEachChangeOfRoundedMinutes() {
        var block = block(minutes: 2)
        block.end = block.end.addingTimeInterval(15)
        let before = start.addingTimeInterval(-10)
        let updates = FocusStartSheet.BlockDurationPreview.updates(for: block, from: before)
        #expect(Array(updates.prefix(6)) == [before, start, start.addingTimeInterval(15),
                                            start.addingTimeInterval(75), block.end])
        let during = start.addingTimeInterval(20)
        let remaining = FocusStartSheet.BlockDurationPreview.updates(for: block, from: during)
        #expect(Array(remaining.prefix(4)) == [during, start.addingTimeInterval(75), block.end])
        let ended = FocusStartSheet.BlockDurationPreview.updates(for: block, from: block.end)
        #expect(Array(ended.prefix(2)) == [block.end])
    }

    @Test func advancingTimeUpdatesDurationAndLimitNotes() {
        let block = block(minutes: 125)
        func preview(at now: Date) -> FocusStartSheet.BlockDurationPreview {
            FocusStartSheet.BlockDurationPreview(block: block, now: now, base: base)
        }

        let aboveMaximum = preview(at: start.addingTimeInterval(5 * 60 - 1))
        #expect(aboveMaximum.remainingMinutes == 121)
        #expect(aboveMaximum.timerMinutes == 120)
        #expect(aboveMaximum.note != nil)

        let atMaximum = preview(at: start.addingTimeInterval(5 * 60))
        #expect(atMaximum.timerMinutes == 120)
        #expect(atMaximum.note == nil)

        let atMinimum = preview(at: block.end.addingTimeInterval(-5 * 60))
        #expect(atMinimum.timerMinutes == 5)
        #expect(atMinimum.note == nil)

        let belowMinimum = preview(at: block.end.addingTimeInterval(-4 * 60))
        #expect(belowMinimum.remainingMinutes == 4)
        #expect(belowMinimum.timerMinutes == 5)
        #expect(belowMinimum.note != nil)

        let ended = preview(at: block.end)
        #expect(ended.remainingMinutes == 0)
        #expect(ended.timerMinutes == 5)
        #expect(ended.note != nil)
    }
}
