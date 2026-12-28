import Foundation

/// The preview and the system share sheet use the same plain text, in the order shown on screen.
public struct ShoppingShareText: Equatable, Sendable {
    public let text: String
    public let omittedQuantity: Bool

    public init?(sections: [ShoppingSection], title: (UUID?) -> String) {
        var groups: [String] = []
        var omitted = false
        for section in sections {
            var rows: [String] = []
            for item in section.items where !item.isCompleted {
                if let quantity = item.quantity, !item.hasLongNotes, Self.isQuantity(quantity) {
                    rows.append("• \(quantity) \(item.name)")
                } else {
                    rows.append("• \(item.name)")
                    if item.quantity != nil { omitted = true }
                }
            }
            guard !rows.isEmpty else { continue }
            groups.append(([title(section.categoryID)] + rows).joined(separator: "\n"))
        }
        guard !groups.isEmpty else { return nil }
        text = groups.joined(separator: "\n\n")
        omittedQuantity = omitted
    }

    /// A reminder's first note line can be arbitrary text. Accept only a complete amount with an optional known unit.
    private static func isQuantity(_ text: String) -> Bool {
        guard text.utf8.count <= 64, !text.contains(where: \.isNewline) else { return false }
        var scanner = QuantityScanner(Array(text))
        guard scanner.scan() != nil else { return false }
        let unit = scanner.remainder.trimmingCharacters(in: .whitespaces).lowercased()
        if unit.isEmpty {
            // A long number on its own could be a PIN or phone number.
            return text.range(of: #"[0-9]{4}"#, options: .regularExpression) == nil
        }
        return ShoppingInputParser.units.contains(unit) || IngredientLine.unitInfo(for: unit) != nil || unit == "x"
    }
}
