import Foundation

/// An amount of money in whole cents. All finance results are rounded to cents exactly once, at the point they are produced.
public struct Money: Sendable, Hashable, Comparable, Codable {
    public var cents: Int64

    public static let zero = Money(cents: 0)

    public init(cents: Int64) {
        self.cents = cents
    }

    /// Rounds half away from zero to two digits (`NSDecimalNumber.RoundingMode.plain`).
    public init(rounding amount: Decimal) {
        // The scaled value is integral after rounding, so the conversion keeps the exact value.
        self.cents = NSDecimalNumber(decimal: Money.rounded(amount) * 100).int64Value
    }

    public var amount: Decimal {
        Decimal(Int(cents)) / 100
    }

    /// Rounds half away from zero to `scale` fraction digits.
    public static func rounded(_ amount: Decimal, scale: Int = 2) -> Decimal {
        var source = amount
        var result = Decimal()
        NSDecimalRound(&result, &source, scale, .plain)
        return result
    }

    /// Rounds a positive amount up to the next cent (monthly rate of a savings goal).
    public static func roundedUp(_ amount: Decimal) -> Decimal {
        var source = amount
        var result = Decimal()
        NSDecimalRound(&result, &source, 2, .up)
        return result
    }

    public static func < (lhs: Money, rhs: Money) -> Bool { lhs.cents < rhs.cents }
    public static func + (lhs: Money, rhs: Money) -> Money { Money(cents: lhs.cents + rhs.cents) }
    public static func - (lhs: Money, rhs: Money) -> Money { Money(cents: lhs.cents - rhs.cents) }
    public static prefix func - (value: Money) -> Money { Money(cents: -value.cents) }
}

/// Limits of the inputs of the calculators (specification 8.1).
public enum FinanceLimits {
    public static let amount: ClosedRange<Decimal> = Decimal(string: "0.01", locale: posixLocale)!...100_000_000
    public static let months = 1...600
    public static let yearlyRate: ClosedRange<Decimal> = Decimal(string: "-0.10", locale: posixLocale)!...Decimal(string: "0.30", locale: posixLocale)!
}

/// A rejected input. Calculators return this instead of computing with values outside the limits.
public enum FinanceInputError: Error, Sendable, Hashable {
    case amountOutOfRange
    case termOutOfRange
    case rateOutOfRange
    case emptySeries
}

let posixLocale = Locale(identifier: "en_US_POSIX")

/// Parses a decimal literal written with a dot. Never goes through `Double`.
func decimalLiteral(_ text: String) -> Decimal {
    guard let value = Decimal(string: text, locale: posixLocale) else {
        preconditionFailure("Not a decimal literal: \(text)")
    }
    return value
}

extension Decimal {
    /// Integer power computed in decimal arithmetic. A negative exponent divides.
    func power(_ exponent: Int) -> Decimal {
        if exponent >= 0 { return pow(self, exponent) }
        return 1 / pow(self, -exponent)
    }

    var doubleValue: Double { NSDecimalNumber(decimal: self).doubleValue }

    /// Converts a `Double` factor (monthly factor, logarithm) back into a decimal.
    static func from(_ value: Double) -> Decimal { Decimal(value) }
}
