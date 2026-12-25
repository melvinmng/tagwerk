import SwiftUI
import TagwerkCore

/// Today's advice opens directly from the plan. Dismissing it only affects the current day.
struct AdviceRow: View {
    let model: AdviceModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if model.showsPlanRow, let card = model.todayCard {
            HStack(alignment: .top, spacing: 4) {
                Button { model.open() } label: {
                    HStack(spacing: 12) {
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: "lightbulb.fill")
                                .font(.headline)
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 36, height: 36)
                                .background(Color.accentColor.opacity(0.1), in: Circle())
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.rowSubtitle).font(.caption.weight(.medium)).foregroundStyle(.secondaryText)
                            Text(card.title).font(.subheadline.weight(.semibold))
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(model.rowSubtitle): \(card.title)"))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier(AccessibilityID.Advice.row)
                Button { model.dismissRowToday() } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .touchTargetLabel()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondaryText)
                .accessibilityLabel("Heute ausblenden")
                .accessibilityIdentifier(AccessibilityID.Advice.rowDismiss)
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }
}
