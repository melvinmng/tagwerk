import Foundation
import SwiftData

/// Canonical unsigned decimal strings keep storage and addition independent of machine word size.
enum CounterNumber {
    static func positive(_ input: String) -> String? {
        guard input.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let digits = input.drop(while: { $0 == "0" })
        return digits.isEmpty ? nil : String(digits)
    }

    static func add(_ lhs: String, _ rhs: String) -> String {
        var left = lhs.utf8.reversed().makeIterator()
        var right = rhs.utf8.reversed().makeIterator()
        var carry: UInt8 = 0
        var digits: [UInt8] = []
        while true {
            let a = left.next(), b = right.next()
            if a == nil && b == nil { break }
            let sum = ((a ?? 48) - 48) + ((b ?? 48) - 48) + carry
            digits.append(48 + sum % 10)
            carry = sum / 10
        }
        if carry > 0 { digits.append(49) }
        return String(decoding: digits.reversed(), as: UTF8.self)
    }

    static func grouped(_ value: String) -> String {
        let separator = Locale.current.groupingSeparator ?? " "
        var output = ""
        let count = value.utf8.count
        for (index, digit) in value.enumerated() {
            if index > 0 && (count - index).isMultiple(of: 3) { output += separator }
            output.append(digit)
        }
        return output
    }
}

@Model
final class CounterRecord {
    var id: UUID
    var owner: UUID
    var kind: String
    var label: String
    var amount: String
    var created: Date
    var day: String
    var time: String
    var corrected: Bool

    init(_ row: CounterRow) {
        id = row.id
        owner = row.owner
        kind = row.kind.rawValue
        label = row.label
        amount = row.amount
        created = row.created
        day = row.day
        time = row.time
        corrected = row.corrected
    }
}

struct CounterRow: BackupEntity, Identifiable {
    enum Kind: String, Codable { case counter, tap, reset, snapshot }
    static let modelName = "CounterRecord"
    var id: UUID
    var owner: UUID
    var kind: Kind
    var label: String
    var amount: String
    var created: Date
    var day: String
    var time: String
    var corrected = false

    static func format(_ date: Date, _ pattern: String = "yyyy-MM-dd") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    init(_ kind: Kind, owner: UUID? = nil, label: String = "", amount: String = "1", now: Date = .now) {
        let key = UUID()
        id = key
        self.owner = owner ?? key
        self.kind = kind
        self.label = label
        self.amount = amount
        created = now
        day = Self.format(now)
        time = Self.format(now, "HH:mm:ss")
    }

    init(_ record: CounterRecord) {
        id = record.id
        owner = record.owner
        kind = Kind(rawValue: record.kind) ?? .counter
        label = record.label
        amount = record.amount
        created = record.created
        day = record.day
        time = record.time
        corrected = record.corrected
    }

    func makeRecord() -> CounterRecord { CounterRecord(self) }

    static func validate(_ rows: [Self]) throws {
        let owners = Set(rows.filter { $0.kind == .counter }.map(\.id))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        guard Set(rows.map(\.id)).count == rows.count else { throw CloudFailure.invalidData }
        for row in rows {
            let stamp = row.day + " " + row.time
            guard owners.contains(row.owner), (row.kind == .counter) == (row.id == row.owner),
                  let date = formatter.date(from: stamp), formatter.string(from: date) == stamp,
                  row.created.timeIntervalSinceReferenceDate.isFinite,
                  row.kind != .counter && row.kind != .snapshot || !row.label.isEmpty,
                  CounterNumber.positive(row.amount) == row.amount ||
                    (row.amount == "0" && (row.kind == .snapshot || row.kind == .reset))
            else { throw CloudFailure.invalidData }
        }
    }

    static func active(_ events: [Self]) -> [Self] {
        Array(events.reversed().prefix { $0.kind != .reset }.filter { $0.kind == .tap })
    }

    static func sum(_ steps: [Self]) -> String {
        steps.reduce("0") { CounterNumber.add($0, $1.amount) }
    }

    static func csv(name: String, steps: [Self]) -> String {
        func quote(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let safe = "=+-@".contains(name.trimmingCharacters(in: .whitespacesAndNewlines).first ?? " ") ? "'" + name : name
        let header = [String(localized: "Zähler"), String(localized: "Datum"), String(localized: "Uhrzeit"),
                      String(localized: "Schrittweite"), String(localized: "Korrigiert")]
        let lines = steps.map { [safe, $0.day, $0.time, $0.amount, $0.corrected ? "1" : "0"] }
        return "\u{feff}" + ([header] + lines).map { $0.map(quote).joined(separator: ";") }.joined(separator: "\r\n")
    }
}

/// Runs of stored civil dates preserve the event order even after backdating a correction.
struct CounterHistoryGroup: Identifiable {
    let id: UUID
    let day: String
    private(set) var rows: [CounterRow]

    static func newestFirst(_ chronologicalEvents: [CounterRow]) -> [Self] {
        var groups: [Self] = []
        for row in chronologicalEvents.reversed() {
            if groups.last?.day == row.day {
                groups[groups.count - 1].rows.append(row)
            } else {
                groups.append(Self(id: row.id, day: row.day, rows: [row]))
            }
        }
        return groups
    }

    func title(locale: Locale) -> String {
        // Use the same fixed zone for reading and formatting the stored civil date.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone.gmt
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: day) else { return day }
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("yMMMMd")
        return formatter.string(from: date)
    }
}
