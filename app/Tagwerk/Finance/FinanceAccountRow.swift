import SwiftUI
import TagwerkCore

/// Fit a complete figure first. Even a very long amount can use more than one line.
struct FinanceHeadlineAmount: View {
    let cents: Int

    var body: some View {
        let amount = Text(verbatim: FinanceText.amount(cents)).accessibilityLabel(FinanceText.spokenAmount(cents))
        ViewThatFits(in: .horizontal) {
            amount.font(.largeTitle.bold().monospacedDigit()).fixedSize()
            amount.font(.title2.bold().monospacedDigit()).fixedSize()
            amount.font(.headline.monospacedDigit()).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Keep the entire amount on one line beside the title when possible. The pencil belongs to
/// the edit action, never to the independent inclusion switch underneath a planned item.
struct FinanceEntryHeading: View {
    let title: String
    let amount: String

    var body: some View {
        let name = Text(verbatim: title).font(.headline)
        let value = Text(verbatim: amount).font(.body.monospacedDigit().weight(.medium))
        let edit = Image(systemName: "pencil").font(.subheadline)
            .foregroundStyle(.secondaryText).accessibilityHidden(true)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                name.fixedSize()
                Spacer(minLength: 0)
                value.fixedSize()
                edit
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    name.fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    edit
                }
                value.fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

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
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        Button(action: onOpen) {
            HStack(spacing: 8) {
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: line.name).font(.body)
                        Text(detail).font(.caption).foregroundStyle(.secondaryText)
                    }
                    if typeSize < .xxLarge { Spacer(minLength: 0) }
                    if let cents = line.balanceCents {
                        Text(FinanceText.amount(cents)).font(.body.monospacedDigit())
                            .layoutPriority(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(AccessibilityID.Finance.accountRow(line.name))
    }
}
