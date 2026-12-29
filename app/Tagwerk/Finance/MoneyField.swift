import SwiftUI
import TagwerkFinance

/// A field for an amount in euros. It reads the typed text through `MoneyEntry` (never through `Double`), names the reason below the
/// field when the text is not an amount, and shows the amount in a fixed form when the field loses the focus. The decimal pad has
/// no minus, so a field that allows a negative amount gets a button "±" above the keyboard.
struct MoneyField: View {
    /// The label; an account name goes in as `Text(verbatim:)`, so it is never looked up in the catalog.
    let title: Text
    @Binding var text: String
    var allowsNegative = false
    /// What an empty field shows; "0,00" without a value.
    var prompt: String?
    var showsCurrencyWithPrompt = true
    var identifier: String
    var locale: Locale = .current

    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The typed amount in cents; `nil` for an empty or an unreadable text.
    nonisolated static func cents(from text: String, allowsNegative: Bool, locale: Locale = .current) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return MoneyEntry.cents(from: trimmed, locale: locale, allowsNegative: allowsNegative).flatMap { Int(exactly: $0) }
    }

    /// An empty field is optional. Every nonempty value must parse as a complete amount before it can be saved.
    nonisolated static func isInvalid(_ text: String, allowsNegative: Bool, locale: Locale = .current) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }
        return cents(from: trimmed, allowsNegative: allowsNegative, locale: locale) == nil
    }

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isTypingNegativeAmount = isFocused && allowsNegative && (trimmed == "\u{2212}" || trimmed == "-")
        let showsError = !isTypingNegativeAmount && Self.isInvalid(trimmed, allowsNegative: allowsNegative, locale: locale)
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
            if showsError {
                Label("Kein gültiger Betrag", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.redText)
                    .accessibilityIdentifier(identifier + ".error")
            }
        }
        .onChange(of: isFocused) { _, focused in
            // Leaving the field writes the amount in its fixed form ("1234,5" becomes "1234,50").
            if !focused, let cents = Self.cents(from: text, allowsNegative: allowsNegative, locale: locale) {
                text = FinanceText.fieldText(cents, locale: locale)
            }
        }
        .toolbar {
            if isFocused, allowsNegative {
                ToolbarItemGroup(placement: .keyboard) {
                    Button { text = Self.togglingSign(of: text, locale: locale) } label: {
                        Text(verbatim: "±").frame(minWidth: 44, minHeight: 44)
                    }
                        .accessibilityLabel("Vorzeichen wechseln")
                        .accessibilityIdentifier(AccessibilityID.Finance.moneySign)
                    Spacer()
                }
            }
        }
    }

    private var field: some View {
        HStack(spacing: 4) {
            TextField(text: $text, prompt: Text(verbatim: prompt ?? "0,00").foregroundStyle(.secondaryText)) { title }
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(minHeight: 44)
                .focused($isFocused)
                .keyboardDoneButton(focus: $isFocused)
                .accessibilityIdentifier(identifier)
            if showsCurrencyWithPrompt || isFocused || !text.isEmpty {
                Text(verbatim: "€").foregroundStyle(.secondaryText).accessibilityHidden(true)
            }
        }
    }

    /// Keep a pasted currency prefix and grouping intact. Never turn malformed input into a valid amount.
    nonisolated static func togglingSign(of text: String, locale: Locale = .current) -> String {
        var amount = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let signs: Set<Character> = ["-", "−", "–"]
        if amount.count == 1, let first = amount.first, signs.contains(first) { return "" }
        guard !isInvalid(amount, allowsNegative: true, locale: locale) else { return text }
        let number = amount.first == "€" ? amount.dropFirst().drop(while: \.isWhitespace) : amount[...]
        guard let first = number.first, signs.contains(first) else { return "−" + amount }
        amount.remove(at: number.startIndex)
        return amount.trimmingCharacters(in: .whitespaces)
    }
}
