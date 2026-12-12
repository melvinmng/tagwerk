import Foundation
import Testing
@testable import TagwerkFinance

/// Reads a decimal literal with a dot. Never use floating-point literals for amounts: they would pass through `Double`.
func d(_ text: String) -> Decimal {
    guard let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else {
        preconditionFailure("Not a decimal literal: \(text)")
    }
    return value
}

/// An amount in cents from a dotted decimal literal.
func money(_ text: String) -> Money { Money(rounding: d(text)) }

func day(_ key: String) -> FinanceDay {
    guard let value = FinanceDay(key: key) else { preconditionFailure("Not a day key: \(key)") }
    return value
}

func month(_ year: Int, _ month: Int) -> FinanceMonth { FinanceMonth(year: year, month: month) }

let german = Locale(identifier: "de_DE")
let english = Locale(identifier: "en_US")

/// Absolute difference of two decimals is below `tolerance`.
func isClose(_ left: Decimal, _ right: Decimal, tolerance: String) -> Bool {
    let difference = left - right
    return (difference < 0 ? -difference : difference) < d(tolerance)
}
