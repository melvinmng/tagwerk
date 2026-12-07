import SwiftUI
import TagwerkCore

/// The row "Rat des Tages" in the head of "Planen" (WR1c, in the pattern of `WeekPlanningCard`): the title of today's card, the
/// line "Rat des Tages · Karte 7 von 30" (after the answer was shown "angesehen") and a "×" that hides the row for today.
/// Only in the day view of today; the model decides whether it shows at all.
struct AdviceRow: View {
    let model: AdviceModel

    var body: some View {
        if model.showsPlanRow, let card = model.todayCard {
            HStack(spacing: 0) {
                Button { model.open() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "lightbulb.fill").foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(card.title).font(.footnote.weight(.semibold))
                            Text(model.rowSubtitle).font(.footnote).foregroundStyle(.secondaryText)
                        }
                        // Up to three lines instead of cutting the text off.
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(model.rowSubtitle): \(card.title)"))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier(AccessibilityID.Advice.row)
                Button { model.dismissRowToday() } label: { Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondaryText)
                    .accessibilityLabel("Heute ausblenden")
                    .accessibilityIdentifier(AccessibilityID.Advice.rowDismiss)
            }
            .padding(.leading, 12)
            .padding(.vertical, 4)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}
