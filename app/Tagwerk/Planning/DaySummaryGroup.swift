import SwiftUI
import TagwerkCore

/// A compact preview with its expansion control at the top, so the timeline stays within reach on busy days.
struct DaySummaryGroup<Rows: View>: View {
    let identifier: String
    let title: LocalizedStringKey
    let icon: String
    let day: PlanDay
    let count: Int
    let previewCount: Int
    @ViewBuilder let rows: (Int) -> Rows
    @State private var expandedDay: PlanDay?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var expanded: Bool { expandedDay == day }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if count > previewCount {
                Button {
                    expandedDay = expanded ? nil : day
                } label: {
                    let stacked = typeSize >= .xxLarge
                    let layout = stacked
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        heading
                        if !stacked { Spacer(minLength: 0) }
                        HStack(spacing: 4) {
                            if expanded { Text("Weniger") } else { Text("Alle anzeigen") }
                            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
                        }
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(identifier)
                .accessibilityValue(expanded ? Text("Aufgeklappt") : Text("Eingeklappt"))
            } else {
                heading.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            }
            rows(expanded ? count : previewCount)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, count > previewCount ? 8 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var heading: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(.secondaryText).accessibilityHidden(true)
            Text(title).foregroundStyle(.primary)
            Text(count.formatted()).monospacedDigit().foregroundStyle(.secondaryText)
        }
        .font(.subheadline.weight(.semibold))
    }
}
