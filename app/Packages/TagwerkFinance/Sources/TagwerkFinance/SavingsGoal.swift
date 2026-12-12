import Foundation

public struct SavingsGoalStatus: Sendable, Hashable {
    public var remainingMonths: Int
    public var requiredPerMonth: Money
    public var assignedPerMonth: Money
    public var gapPerMonth: Money
    /// The target day is today or in the past.
    public var isDue: Bool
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
                                 isDue: months == 0, isReached: isReached, isOnTrack: isOnTrack)
    }
}
