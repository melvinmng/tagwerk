import Foundation

/// All numeric values in version 1 are integers. Check their original digits before
/// JSONDecoder can convert a fractional token to a rounded floating-point value.
struct RecallJSON {
    let data: Data
    let memberCount: Int

    init(_ input: Data, fractionalKeys: Set<String> = []) throws {
        var stringStart = input.startIndex
        var fractionalName = false
        var allowFraction = false
        var count = 0
        var inString = false
        var escaped = false
        var afterComma = false
        var numberStart: Int?
        var needsConversion = false
        var output = Data()
        var copiedThrough = input.startIndex

        func finishNumber(at end: Int) throws {
            if let start = numberStart, needsConversion, !allowFraction {
                let integer = try Self.integerDigits(input[start..<end])
                output.append(input[copiedThrough..<start])
                output.append(contentsOf: integer.utf8)
                copiedThrough = end
            }
            numberStart = nil
            allowFraction = false
            needsConversion = false
        }

        for (offset, byte) in input.enumerated() {
            if byte == 0 { throw RecallExchangeError.invalidJSON }
            if inString {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 {
                    inString = false
                    if !fractionalKeys.isEmpty {
                        let range = stringStart..<(input.startIndex + offset)
                        fractionalName = fractionalKeys.contains(String(decoding: input[range], as: UTF8.self))
                    }
                }
                continue
            }
            switch byte {
            case 48...57:
                if numberStart == nil { numberStart = input.startIndex + offset }
            case 46, 69, 101:
                if numberStart != nil { needsConversion = true }
            case 43, 45: break // Keep a leading minus in the original data and exponent signs in the token.
            default:
                if numberStart != nil { try finishNumber(at: input.startIndex + offset) }
                switch byte {
                case 9, 10, 13, 32: continue
                case 34:
                    stringStart = input.startIndex + offset + 1
                    inString = true
                    allowFraction = false
                case 58:
                    count += 1
                    allowFraction = fractionalName
                    fractionalName = false
                case 91, 123, 44: allowFraction = false
                case 93, 125:
                    if afterComma { throw RecallExchangeError.invalidJSON }
                default: break
                }
            }
            afterComma = byte == 44
        }
        try finishNumber(at: input.endIndex)
        if copiedThrough == input.startIndex {
            data = input
        } else {
            output.append(input[copiedThrough...])
            data = output
        }
        memberCount = count
    }

    private static func integerDigits(_ token: Data) throws -> String {
        let text = String(decoding: token, as: UTF8.self)
        guard let match = text.wholeMatch(of: #/(0|[1-9][0-9]*)(?:\.([0-9]+))?(?:[eE]([+-]?[0-9]+))?/#) else {
            throw RecallExchangeError.invalidJSON
        }
        let (_, whole, fraction, exponent) = match.output
        let decimals = fraction ?? ""
        let digits = (whole + decimals).utf8.drop(while: { $0 == 48 })
        if digits.isEmpty { return "0" }
        guard let shift = Int(exponent ?? "0") else { throw RecallExchangeError.invalidJSON }

        // Move the decimal point without expanding an untrusted exponent. Only
        // zeroes may follow it, and the remaining magnitude must fit an Int.
        let (width, overflow) = (digits.count - decimals.utf8.count).addingReportingOverflow(shift)
        guard !overflow, (1...String(Int.max).utf8.count).contains(width),
              digits.dropFirst(width).allSatisfy({ $0 == 48 }) else { throw RecallExchangeError.invalidJSON }
        return String(decoding: digits.prefix(width), as: UTF8.self)
            + String(repeating: "0", count: max(0, width - digits.count))
    }
}

/// A generic Decoder does not expose the original token. Cross-check Int with
/// Decimal for models decoded directly or nested in other Codable values.
struct RecallInteger: Decodable {
    let value: Int

    init(from decoder: Decoder) throws {
        let field = try decoder.singleValueContainer()
        value = try field.decode(Int.self)
        do {
            guard try field.decode(Decimal.self) == Decimal(value) else {
                throw DecodingError.dataCorruptedError(in: field, debugDescription: "Expected an integer.")
            }
        } catch DecodingError.typeMismatch {
            // Property lists encode Decimal as a dictionary, unlike Int.
        }
    }
}

struct RecallDay: Decodable {
    let year: RecallInteger
    let month: RecallInteger
    let day: RecallInteger

    var value: PlanDay { PlanDay(year: year.value, month: month.value, day: day.value) }
}
