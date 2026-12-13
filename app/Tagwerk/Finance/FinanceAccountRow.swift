import SwiftUI
import TagwerkCore

/// One account on the overview: name, a line that says what kind of money it is and when the balance was written, and the balance.
/// A tap opens the history. VoiceOver reads one sentence ("Studienkredit, Schulden, minus 3.200,00 Euro, Stand vom 10. Dezember");
/// with a large text the amount moves below the name and is never shortened.
struct FinanceAccountRow: View {
    let line: FinanceModel.AccountLine
    let calendar: Calendar
    let onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let detail = FinanceText.accountDetail(kind: line.kind, countsAsLiquid: line.countsAsLiquid, balanceDay: line.balanceDay,
                                               calendar: calendar)
        let spoken = FinanceText.accountSpoken(name: line.name, kind: line.kind, balance: line.balanceCents,
                                               balanceDay: line.balanceDay, calendar: calendar)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        Button(action: onOpen) {
            HStack(spacing: 8) {
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: line.name).font(.body)
                        Text(detail).font(.caption).foregroundStyle(.secondaryText)
                    }
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                    if let cents = line.balanceCents {
                        Text(FinanceText.amount(cents)).font(.body.monospacedDigit())
                    }
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(AccessibilityID.Finance.accountRow(line.name))
    }
}
