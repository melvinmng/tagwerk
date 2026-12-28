import Foundation

/// Reads amounts and percentages typed by the user. Never goes through `Double`.
public enum MoneyEntry {
    /// Reads one typed amount in cents, with at most two fraction digits and an optional euro sign at either edge.
    /// In a language with a decimal comma a single dot with exactly three digits behind it is a thousands separator
    /// ("1.000" is 1000,00), otherwise a decimal point ("1.5" is 1,50). The same holds the other way round (A11).
    public static func cents(from text: String, locale: Locale, allowsNegative: Bool) -> Int64? {
        guard let amount = validatedAmount(text),
              let parsed = parse(amount, locale: locale, allowsNegative: allowsNegative, maxFractionDigits: 2, allowsGrouping: true,
                                 ignoredCharacters: []),
              parsed.integerDigits.count <= 15
        else { return nil }
        let fraction = parsed.fractionDigits.padding(toLength: 2, withPad: "0", startingAt: 0)
        guard let value = Int64(parsed.integerDigits + fraction) else { return nil }
        return parsed.isNegative ? -value : value
    }

    /// Reads a typed percentage ("6", "3,6", "26,375", "−2") as a fraction (0.06); at most three fraction digits.
    /// A dot or comma is always a decimal separator here, never a thousands separator.
    public static func fraction(fromPercent text: String, locale: Locale) -> Decimal? {
        guard let parsed = parse(text, locale: locale, allowsNegative: true, maxFractionDigits: 3, allowsGrouping: false,
                                 ignoredCharacters: ["%"]),
              parsed.integerDigits.count <= 6
        else { return nil }
        let literal = parsed.integerDigits + (parsed.fractionDigits.isEmpty ? "" : "." + parsed.fractionDigits)
        guard let percent = Decimal(string: literal, locale: posixLocale) else { return nil }
        return (parsed.isNegative ? -percent : percent) / 100
    }

    struct Parsed {
        var isNegative: Bool
        var integerDigits: String
        var fractionDigits: String
    }

    private static let spaces: Set<Character> = [" ", "\u{00A0}", "\u{202F}", "\u{2009}", "\u{2007}"]
    private static let amountPadding = CharacterSet(charactersIn: String(spaces))
    private static let minusSigns: Set<Character> = ["-", "\u{2212}", "\u{2013}"]

    private static func validatedAmount(_ text: String) -> String? {
        var amount = text.trimmingCharacters(in: amountPadding)
        let hasCurrencyPrefix = amount.first == "€"
        if hasCurrencyPrefix {
            amount = amount.dropFirst().trimmingCharacters(in: amountPadding)
        }

        let sign = amount.prefix(1).filter(minusSigns.contains)
        amount = amount.dropFirst(sign.count).trimmingCharacters(in: amountPadding)

        // Remove only one euro sign. A prefix can appear on either side of a leading minus.
        if !hasCurrencyPrefix {
            if amount.first == "€" {
                amount = amount.dropFirst().trimmingCharacters(in: amountPadding)
            } else if amount.last == "€" {
                amount = amount.dropLast().trimmingCharacters(in: amountPadding)
            }
        }

        if amount.contains(where: spaces.contains) {
            // Spaces may group the integer part. With space grouping, any dot or comma must start the fraction.
            let integerPart = amount.prefix { $0 != "." && $0 != "," }
            let fractionPart = amount.dropFirst(integerPart.count).dropFirst()
            let groups = integerPart.map { spaces.contains($0) ? " " : $0 }
            guard isGrouped(groups, separator: " "), fractionPart.allSatisfy(\.isNumber) else { return nil }
        }
        return sign + amount
    }

    static func parse(_ text: String, locale: Locale, allowsNegative: Bool, maxFractionDigits: Int, allowsGrouping: Bool,
                      ignoredCharacters: Set<Character>) -> Parsed? {
        var characters = Array(text.filter { !spaces.contains($0) && !ignoredCharacters.contains($0) })
        var isNegative = false
        if let first = characters.first, minusSigns.contains(first) {
            guard allowsNegative else { return nil }
            isNegative = true
            characters.removeFirst()
        }
        guard !characters.isEmpty, characters.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "," }) else { return nil }

        let decimalSeparator: Character = (locale.decimalSeparator ?? ".").first ?? "."
        let otherSeparator: Character = decimalSeparator == "," ? "." : ","
        let decimalCount = characters.filter { $0 == decimalSeparator }.count
        let otherCount = characters.filter { $0 == otherSeparator }.count

        var integerPart: [Character]
        var fractionPart: [Character] = []

        if decimalCount == 0 && otherCount == 0 {
            integerPart = characters
        } else if decimalCount >= 1 {
            // The locale's decimal separator must be unique and the last separator; the other one may only group digits.
            guard decimalCount == 1, let position = characters.lastIndex(of: decimalSeparator) else { return nil }
            if let lastOther = characters.lastIndex(of: otherSeparator), lastOther > position { return nil }
            integerPart = Array(characters[..<position])
            fractionPart = Array(characters[(position + 1)...])
            if otherCount > 0 {
                guard allowsGrouping, isGrouped(integerPart, separator: otherSeparator) else { return nil }
                integerPart.removeAll { $0 == otherSeparator }
            }
        } else if otherCount == 1, let position = characters.lastIndex(of: otherSeparator) {
            // Only the other separator, once: a decimal point, unless exactly three digits follow it (A11).
            let after = characters[(position + 1)...]
            if allowsGrouping && after.count == 3 {
                guard isGrouped(characters, separator: otherSeparator) else { return nil }
                integerPart = characters.filter { $0 != otherSeparator }
            } else {
                integerPart = Array(characters[..<position])
                fractionPart = Array(after)
            }
        } else {
            // Only the other separator, several times: it must group digits in threes.
            guard allowsGrouping, isGrouped(characters, separator: otherSeparator) else { return nil }
            integerPart = characters.filter { $0 != otherSeparator }
        }

        guard fractionPart.count <= maxFractionDigits, !integerPart.isEmpty || !fractionPart.isEmpty,
              !integerPart.contains(where: { !$0.isNumber }), !fractionPart.contains(where: { !$0.isNumber })
        else { return nil }
        let integerDigits = integerPart.isEmpty ? "0" : String(integerPart)
        return Parsed(isNegative: isNegative, integerDigits: integerDigits, fractionDigits: String(fractionPart))
    }

    /// True when the text is digit groups divided by `separator`: one to three digits first, then exactly three digits each.
    private static func isGrouped(_ characters: [Character], separator: Character) -> Bool {
        let groups = String(characters).split(separator: separator, omittingEmptySubsequences: false)
        guard groups.count >= 2, let first = groups.first, (1...3).contains(first.count) else { return false }
        return groups.dropFirst().allSatisfy { $0.count == 3 } && groups.allSatisfy { $0.allSatisfy { $0.isNumber } }
    }
}
