import Foundation

/// Only future and ongoing work belongs in a shield schedule. The timer supplies all
/// wall-clock boundaries, including manual pauses and skipped breaks.
public enum FocusShieldPolicy {
    public static func workIntervals(for state: FocusTimerState?, at now: Date) -> [DateInterval] {
        guard let state, state.pausedSince == nil, state.endedAt == nil else { return [] }
        return FocusTimerRules.workIntervals(of: state).filter { $0.end > now }
    }
}
