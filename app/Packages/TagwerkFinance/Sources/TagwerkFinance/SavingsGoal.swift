import Foundation

public struct SavingsGoalStatus: Sendable, Hashable {
    public var remainingMonths: Int
    public var requiredPerMonth: Money
    public var assignedPerMonth: Money
    public var gapPerMonth: Money
    /// The target day is today or in the past.
    public var isDue: Bool { remainingDays == 0 }
    public var remainingDays: Int
    /// Open goals with no complete month left use a countdown instead of a monthly comparison.
    public var countdownDays: Int? {
        !isReached && !isDue && remainingMonths == 0 ? remainingDays : nil
    }
    public var isReached: Bool
    public var isOnTrack: Bool
}

/// Savings goal in the planning area (specification 8.4): no interest, a simple statement for short periods.
public enum SavingsGoal {
    public static func status(target: Money, saved: Money, today: FinanceDay, targetDay: FinanceDay, assignedPerMonth: Decimal) -> SavingsGoalStatus {
        let months = max(0, today.fullMonths(to: targetDay))
        let remaining = target.amount - saved.amount
        let isReached = remaining <= 0
        let required: Decimal
        if isReached {
            required = 0
        } else if months == 0 {
            required = remaining
        } else {
            required = Money.roundedUp(remaining / Decimal(months))
        }
        let isOnTrack = isReached || (months > 0 && assignedPerMonth >= required)
        let gap = isOnTrack ? Decimal(0) : max(0, required - assignedPerMonth)
        return SavingsGoalStatus(remainingMonths: months, requiredPerMonth: Money(rounding: required),
                                 assignedPerMonth: Money(rounding: assignedPerMonth), gapPerMonth: Money(rounding: gap),
                                 remainingDays: max(0, today.days(to: targetDay)), isReached: isReached, isOnTrack: isOnTrack)
    }
}
