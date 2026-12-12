import Foundation

/// Purchasing power under a constant inflation rate (specification 8.9).
public enum PurchasingPower {
    /// What `amount` is worth in today's purchasing power after `years` years: B / (1 + π)^n.
    public static func valueToday(of amount: Decimal, inflation: Decimal, years: Int) -> Money {
        Money(rounding: amount / (1 + inflation).power(max(0, years)))
    }

    /// The amount needed after `years` years to keep today's purchasing power of `amount`: B (1 + π)^n.
    public static func amountNeeded(for amount: Decimal, inflation: Decimal, years: Int) -> Money {
        Money(rounding: amount * (1 + inflation).power(max(0, years)))
    }
}
