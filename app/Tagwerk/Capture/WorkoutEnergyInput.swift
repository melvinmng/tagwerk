import Foundation
import TagwerkCore

enum WorkoutEnergyInput: Equatable {
    case empty
    case amount(Double)
    case invalid
    case outOfRange

    init(_ raw: String, locale: Locale) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            self = .empty
            return
        }
        // A correctly grouped number follows the locale. Otherwise either single separator can be a decimal mark.
        let ungrouped: String
        if locale.decimalSeparator == ",", text.wholeMatch(of: #/[+-]?[1-9][0-9]{0,2}(?:\.[0-9]{3})+(?:,[0-9]+)?/#) != nil {
            ungrouped = text.replacingOccurrences(of: ".", with: "")
        } else if locale.decimalSeparator != ",", text.wholeMatch(of: #/[+-]?[1-9][0-9]{0,2}(?:,[0-9]{3})+(?:\.[0-9]+)?/#) != nil {
            ungrouped = text.replacingOccurrences(of: ",", with: "")
        } else {
            ungrouped = text
        }
        let normalized = ungrouped.replacingOccurrences(of: ",", with: ".")
        // Scientific notation also round-trips existing small or large values.
        guard normalized.wholeMatch(of: #/[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?/#) != nil else {
            self = .invalid
            return
        }
        guard let value = Double(normalized) else {
            self = .outOfRange
            return
        }
        guard value > 0 else {
            self = .invalid
            return
        }
        self = WorkoutEnergy.roundedKilocalories(value) == nil ? .outOfRange : .amount(value)
    }

    var error: String? {
        switch self {
        case .empty, .amount: nil
        case .invalid: String(localized: "Gib eine Zahl größer als 0 ein oder lass das Feld leer.")
        case .outOfRange: String(localized: "Der Kalorienwert ist zu groß. Gib einen kleineren Wert ein oder lass das Feld leer.")
        }
    }

    var kilocalories: Double? {
        guard case .amount(let value) = self else { return nil }
        return value
    }

    static func editingText(_ value: Double?, locale: Locale) -> String {
        guard let value else { return "" }
        let text = String(value)
        let compactText = text.hasSuffix(".0") ? String(text.dropLast(2)) : text
        let separator = locale.decimalSeparator == "," ? "," : "."
        return compactText.replacingOccurrences(of: ".", with: separator)
    }
}
