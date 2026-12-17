import SwiftUI

/// "↪ Unerledigtes verschieben · 3 Aufgaben ›": the row in the capacity card of today and in the evening wrap-up. It
/// only opens the sheet; nothing changes by looking at it.
struct LeftoverLine: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "arrowshape.turn.up.right").foregroundStyle(Color.accentColor)
                // Wraps instead of being cut at accessibility text sizes.
                WrappingTextLabel(text: LeftoverSheetText.lineTitle(count: count), style: .subheadline)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondaryText)
            }
            // At least the 44 pt of a touch target (the audit measured 18 pt).
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LeftoverSheetText.lineTitle(count: count))
        .accessibilityHint("Öffnet die Auswahl, wohin das Unerledigte soll")
    }
}
