import SwiftUI
import TagwerkFinance

/// A field for a percentage ("3,6"). It reads the text through `MoneyEntry.fraction`; a text that is not a percentage gets a line
/// of text below the field, not only a colour.
struct PercentField: View {
    let title: Text
    @Binding var text: String
    var identifier: String
    var locale: Locale = .current
    var allowsNegative = false

    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The typed percentage as a fraction ("6" is 0.06); `nil` for an empty or an unreadable text.
    nonisolated static func fraction(from text: String, locale: Locale = .current) -> Decimal? {
        MoneyEntry.fraction(fromPercent: text, locale: locale)
    }

    /// The field holds text that is not a percentage; an empty field and a lone sign are not invalid.
    nonisolated static func isInvalid(_ text: String, locale: Locale = .current) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed == "\u{2212}" || trimmed == "-" { return false }
        return fraction(from: trimmed, locale: locale) == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if typeSize >= .xxLarge {
                VStack(alignment: .leading, spacing: 4) {
                    title
                    field
                }
            } else {
                HStack {
                    title
                    Spacer(minLength: 8)
                    field
                }
            }
            if Self.isInvalid(text, locale: locale) || (!allowsNegative && (Self.fraction(from: text, locale: locale) ?? 0) < 0) {
                Label("Kein gültiger Prozentsatz", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.redText)
                    .accessibilityIdentifier(identifier + ".error")
            }
        }
        .toolbar {
            if isFocused, allowsNegative {
                ToolbarItemGroup(placement: .keyboard) {
                    Button {
                        let amount = text.trimmingCharacters(in: .whitespaces)
                        if amount.hasPrefix("−") || amount.hasPrefix("-") {
                            text = String(amount.dropFirst())
                        } else {
                            text = "−" + amount
                        }
                    } label: { Text(verbatim: "±").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Vorzeichen wechseln")
                    Spacer()
                }
            }
        }
    }

    private var field: some View {
        HStack(spacing: 4) {
            TextField(text: $text, prompt: Text(verbatim: "0").foregroundStyle(.secondaryText)) { title }
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(minHeight: 44)
                .focused($isFocused)
                .keyboardDoneButton(focus: $isFocused)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
            Text(verbatim: "%").foregroundStyle(.secondaryText).accessibilityHidden(true)
        }
    }
}
