import SwiftUI
import TagwerkCore

/// The card "Nährwerte" in "Erfassen" (decision NU2b): one bar row per nutrient. Protein, carbohydrates and fat are always shown;
/// the further nutrients fold out with "Mehr" / "Weniger", and the state is remembered per device.
struct NutrientCardView: View {
    let rows: [NutrientRow]
    @AppStorage("tagwerk.nutrientCardExpanded") private var expanded = true

    private var hasFurtherRows: Bool { rows.contains { !$0.kind.isMacro } }
    private var shownRows: [NutrientRow] { expanded ? rows : rows.filter { $0.kind.isMacro } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveValueRow {
                Text("Nährwerte").font(.headline)
            } value: {
                if hasFurtherRows {
                    Button {
                        withAnimation(.snappy) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Text(expanded ? String(localized: "Weniger") : String(localized: "Mehr"))
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .font(.subheadline)
                        .minimumTapTarget()
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("nutrientCard.toggle")
                }
            }
            ForEach(shownRows) { row in
                bar(row)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nutrientCard")
    }

    private func bar(_ row: NutrientRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            NutrientAmountLabel(title: row.title, value: row.valueText, isOverLimit: row.isOverLimit)
                .font(.subheadline)
            if let progress = row.progress {
                ProgressView(value: min(1, max(0, progress))).tint(row.isOverLimit ? .orange : Self.tint(row.kind))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: row.title))
        .accessibilityValue(Text(verbatim: row.spokenValue + (row.isOverLimit ? ", " + String(localized: "Obergrenze überschritten") : "")))
    }

    private static func tint(_ kind: NutrientRow.Kind) -> Color {
        switch kind {
        case .protein: .pink
        case .carbohydrates: .blue
        case .fat: .yellow
        case .further(let nutrient):
            switch nutrient {
            case .fiber: .green
            case .sugar: .purple
            case .saturatedFat: .brown
            case .salt: .gray
            }
        }
    }
}

/// Keep the measurement, goal and unit together when the name needs more room.
struct NutrientAmountLabel: View {
    let title: String
    let value: String
    var isOverLimit = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(verbatim: title).fixedSize()
                Spacer(minLength: 12)
                amount.fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                amount
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var amount: some View {
        Text(verbatim: value).monospacedDigit()
            .foregroundStyle(isOverLimit ? Color.orangeText : Color.secondaryText)
    }
}
