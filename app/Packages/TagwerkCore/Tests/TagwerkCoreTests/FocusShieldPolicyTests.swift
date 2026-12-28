import Foundation
import Testing
@testable import TagwerkCore

struct FocusShieldPolicyTests {
    private let start = instant(2026, 12, 26, 23, 50)

    private func at(_ minute: Int) -> Date { start.addingTimeInterval(Double(minute * 60)) }
    private func interval(_ start: Int, _ end: Int) -> DateInterval { DateInterval(start: at(start), end: at(end)) }

    @Test func noSessionPauseAndEarlyEndHaveNoWork() {
        var state = FocusTimerState(start: start, settings: .init())
        #expect(FocusShieldPolicy.workIntervals(for: nil, at: start).isEmpty)
        state.pausedSince = at(10)
        #expect(FocusShieldPolicy.workIntervals(for: state, at: at(20)).isEmpty)
        state.pausedSince = nil
        state.endedAt = at(2)
        #expect(FocusShieldPolicy.workIntervals(for: state, at: at(2)).isEmpty)
    }

    @Test func excludesAllBreaksAndStopsAtTheLastWorkBoundary() {
        let state = FocusTimerState(start: start, settings: .init(rounds: 2))
        #expect(FocusShieldPolicy.workIntervals(for: state, at: start) == [interval(0, 25), interval(30, 55)])
        #expect(FocusShieldPolicy.workIntervals(for: state, at: at(25)) == [interval(30, 55)])
        #expect(FocusShieldPolicy.workIntervals(for: state, at: at(55)).isEmpty)
    }

    @Test func resumeAndSkippedBreakUseActualWallClockBoundaries() {
        var state = FocusTimerState(start: start, settings: .init(rounds: 2), pauses: [interval(21, 28)])
        #expect(FocusShieldPolicy.workIntervals(for: state, at: at(28)) == [interval(28, 32), interval(37, 62)])
        state.skips = [at(33)]
        #expect(FocusShieldPolicy.workIntervals(for: state, at: at(33)) == [interval(33, 58)])
    }

    @Test func oneShotAndMaximumRounds() {
        let single = FocusTimerState(start: start, settings: .init(workMinutes: 5, isPomodoro: false))
        #expect(FocusShieldPolicy.workIntervals(for: single, at: start) == [interval(0, 5)])
        let maximum = FocusTimerState(start: start, settings: .init(workMinutes: 120, rounds: 8))
        #expect(FocusShieldPolicy.workIntervals(for: maximum, at: start).count == 8)
    }
}
