import Foundation
import Testing
@testable import Tagwerk

struct SleepHistoryTests {
    @Test func legacyHistoryKeepsTheOriginalSnoreCountAndCorrectedDurationAfterReload() throws {
        // Seconds since 2001-01-01 UTC. The first night runs from 23:00 to 08:00.
        let data = Data("""
        [
          {"id":"00000000-0000-0000-0000-000000000001","start":82800,"end":115200,"snores":7},
          {"id":"00000000-0000-0000-0000-000000000002","start":100,"end":200}
        ]
        """.utf8)
        var history = try JSONDecoder().decode([Night].self, from: data)
        let original = history[0]
        let other = history[1]
        #expect(other.snores == nil)
        let morning = Date(timeIntervalSinceReferenceDate: 108_000)
        let saved = history.shorten(original, to: morning)
        #expect(saved)

        let encoded = try JSONEncoder().encode(history)
        var restored = try JSONDecoder().decode([Night].self, from: encoded)
        try #require(restored.count == 2)
        let edited = restored[0]
        #expect(edited.id == original.id)
        #expect(edited.start == original.start)
        #expect(edited.end == morning)
        #expect(edited.duration == 7 * 3600)
        #expect(edited.snores == 7)
        #expect(restored[1] == other)

        let evening = Date(timeIntervalSinceReferenceDate: 84_600)
        let shortenedAgain = restored.shorten(edited, to: evening)
        #expect(shortenedAgain)
        #expect(restored[0].duration == 30 * 60)
        #expect(restored[0].snores == 7)
        #expect(restored[0].shortened(to: morning) == nil)
    }

    @Test func onlyEndsStrictlyInsideTheCurrentIntervalAreAccepted() throws {
        let start = Date(timeIntervalSinceReferenceDate: 123.5)
        let night = Night(start: start, end: start.addingTimeInterval(30), snores: 0)
        var history = [night]
        for offset in [-1.0, 0, 30, 31] {
            let saved = history.shorten(night, to: start.addingTimeInterval(offset))
            #expect(!saved)
            #expect(history == [night])
        }
        let preview = try #require(night.shortened(to: start.addingTimeInterval(5)))
        #expect(preview.duration == 5)
        #expect(preview.showsSeconds)
        #expect(preview.snores == 0)
        #expect(history == [night])
    }

    @Test func anInsertedNightDoesNotRedirectAnEditAndStaleEditsAreRejected() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let night = Night(start: start, end: start.addingTimeInterval(3600), snores: nil)
        let other = Night(start: start, end: night.end, snores: nil)
        var history = [other, night]
        let saved = history.shorten(night, to: start.addingTimeInterval(900))
        #expect(saved)
        #expect(history.first == other)
        #expect(history.last?.id == night.id)
        #expect(history.last?.duration == 900)
        #expect(history.last?.snores == nil)

        let stale = history.shorten(night, to: start.addingTimeInterval(1800))
        #expect(!stale)
        #expect(history.last?.duration == 900)
        history.removeLast()
        let missing = history.shorten(night, to: start.addingTimeInterval(600))
        #expect(!missing)
        #expect(history == [other])
    }

    @Test func durationUsesElapsedTimeWhenTheClockRepeatsAnHour() throws {
        let start = try Date("2026-10-24T23:30:00+02:00", strategy: .iso8601)
        let end = try Date("2026-10-25T07:30:00+01:00", strategy: .iso8601)
        let newEnd = try Date("2026-10-25T02:30:00+01:00", strategy: .iso8601)
        let night = Night(start: start, end: end, snores: nil)
        let shortened = try #require(night.shortened(to: newEnd))
        #expect(shortened.duration == 4 * 3600)
    }
}
