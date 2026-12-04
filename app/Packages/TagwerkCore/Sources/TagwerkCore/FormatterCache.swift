import Foundation
import Synchronization

/// Thread-safe cache of `NumberFormatter` and `DateFormatter` instances so hot paths avoid allocating formatters repeatedly.
enum FormatterCache {
    private struct NumberKey: Hashable {
        var localeIdentifier: String
        var style: NumberFormatter.Style
        var usesGroupingSeparator: Bool
        var minimumFractionDigits: Int
        var maximumFractionDigits: Int
        var roundingMode: NumberFormatter.RoundingMode
    }

    private struct DateKey: Hashable {
        var pattern: String
        var localeIdentifier: String
        var timeZoneIdentifier: String
        var isLenient: Bool
    }

    private static let numberFormatters = Mutex<[NumberKey: NumberFormatter]>([:])
    private static let dateFormatters = Mutex<[DateKey: DateFormatter]>([:])

    static func format(
        _ value: Double,
        locale: Locale,
        style: NumberFormatter.Style = .decimal,
        usesGroupingSeparator: Bool = true,
        minimumFractionDigits: Int = 0,
        maximumFractionDigits: Int = 0,
        roundingMode: NumberFormatter.RoundingMode = .halfEven
    ) -> String? {
        let key = NumberKey(
            localeIdentifier: locale.identifier,
            style: style,
            usesGroupingSeparator: usesGroupingSeparator,
            minimumFractionDigits: minimumFractionDigits,
            maximumFractionDigits: maximumFractionDigits,
            roundingMode: roundingMode
        )
        return numberFormatters.withLock { cache in
            let formatter = numberFormatter(for: key, locale: locale, in: &cache)
            return formatter.string(from: NSNumber(value: value))
        }
    }

    static func format(
        _ value: Int,
        locale: Locale,
        style: NumberFormatter.Style = .decimal,
        usesGroupingSeparator: Bool = true
    ) -> String? {
        let key = NumberKey(
            localeIdentifier: locale.identifier,
            style: style,
            usesGroupingSeparator: usesGroupingSeparator,
            minimumFractionDigits: 0,
            maximumFractionDigits: 0,
            roundingMode: .halfEven
        )
        return numberFormatters.withLock { cache in
            let formatter = numberFormatter(for: key, locale: locale, in: &cache)
            return formatter.string(from: NSNumber(value: value))
        }
    }

    static func format(
        _ value: Decimal,
        locale: Locale,
        style: NumberFormatter.Style = .decimal,
        usesGroupingSeparator: Bool = false,
        minimumFractionDigits: Int = 0,
        maximumFractionDigits: Int = 1,
        roundingMode: NumberFormatter.RoundingMode = .halfUp
    ) -> String? {
        let key = NumberKey(
            localeIdentifier: locale.identifier,
            style: style,
            usesGroupingSeparator: usesGroupingSeparator,
            minimumFractionDigits: minimumFractionDigits,
            maximumFractionDigits: maximumFractionDigits,
            roundingMode: roundingMode
        )
        return numberFormatters.withLock { cache in
            let formatter = numberFormatter(for: key, locale: locale, in: &cache)
            return formatter.string(from: NSDecimalNumber(decimal: value))
        }
    }

    static func parseDate(
        _ text: String,
        pattern: String,
        localeIdentifier: String,
        timeZone: TimeZone,
        isLenient: Bool = false
    ) -> Date? {
        let key = DateKey(
            pattern: pattern,
            localeIdentifier: localeIdentifier,
            timeZoneIdentifier: timeZone.identifier,
            isLenient: isLenient
        )
        return dateFormatters.withLock { cache in
            let formatter = dateFormatter(for: key, timeZone: timeZone, in: &cache)
            return formatter.date(from: text)
        }
    }

    static func formatDate(
        _ date: Date,
        pattern: String,
        locale: Locale,
        timeZone: TimeZone
    ) -> String {
        let key = DateKey(
            pattern: pattern,
            localeIdentifier: locale.identifier,
            timeZoneIdentifier: timeZone.identifier,
            isLenient: true
        )
        return dateFormatters.withLock { cache in
            let formatter = dateFormatter(for: key, locale: locale, timeZone: timeZone, in: &cache)
            return formatter.string(from: date)
        }
    }

    private static func numberFormatter(
        for key: NumberKey,
        locale: Locale,
        in cache: inout [NumberKey: NumberFormatter]
    ) -> NumberFormatter {
        if let existing = cache[key] { return existing }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = key.style
        formatter.usesGroupingSeparator = key.usesGroupingSeparator
        formatter.minimumFractionDigits = key.minimumFractionDigits
        formatter.maximumFractionDigits = key.maximumFractionDigits
        formatter.roundingMode = key.roundingMode
        if cache.count >= 64 { cache.removeAll() }
        cache[key] = formatter
        return formatter
    }

    private static func dateFormatter(
        for key: DateKey,
        locale: Locale? = nil,
        timeZone: TimeZone,
        in cache: inout [DateKey: DateFormatter]
    ) -> DateFormatter {
        if let existing = cache[key] { return existing }
        let formatter = DateFormatter()
        formatter.locale = locale ?? Locale(identifier: key.localeIdentifier)
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.isLenient = key.isLenient
        formatter.dateFormat = key.pattern
        if cache.count >= 64 { cache.removeAll() }
        cache[key] = formatter
        return formatter
    }
}
