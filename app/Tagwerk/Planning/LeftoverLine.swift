import SwiftUI

/// "↪ Unerledigtes verschieben · 3 Aufgaben ›": the row in the capacity card of today and in the evening wrap-up. It
/// only opens the sheet; nothing changes by looking at it.
struct LeftoverLine: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Unerledigtes verschieben")
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Text(LeftoverSheetText.countLabel(count))
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        }
                        .foregroundStyle(.secondaryText)
                    }
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "arrowshape.turn.up.right").foregroundStyle(Color.accentColor)
                        WrappingTextLabel(text: LeftoverSheetText.lineTitle(count: count), style: .subheadline)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondaryText)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LeftoverSheetText.lineTitle(count: count))
        .accessibilityHint("Öffnet die Auswahl, wohin das Unerledigte soll")
    }
}
