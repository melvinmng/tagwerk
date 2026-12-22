import SwiftUI
import TagwerkCore

/// "Stände eintragen": one balance for every account on one day. An empty field keeps the account at its last balance. "Sichern" is
/// blocked while a field holds text that is not an amount; the field names the reason.
struct FinanceBalancesSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var day = Date.now
    @State private var texts: [UUID: String] = [:]
    @State private var didLoad = false

    private var lines: [FinanceModel.AccountLine] { environment.finance.accountLines }

    private var canSave: Bool {
        !texts.values.contains { MoneyField.isInvalid($0, allowsNegative: true) }
    }

    var body: some View {
        let model = environment.finance
        NavigationStack {
            Form {
                Section {
                    DatePicker("Datum", selection: $day, in: ...model.store.today.startDate(in: model.calendar), displayedComponents: .date)
                        .environment(\.calendar, model.calendar)
                        .accessibilityIdentifier(AccessibilityID.Finance.balancesDate)
                }

                Section {
                    let entered = texts.values.filter { MoneyField.cents(from: $0, allowsNegative: true) != nil }.count
                    Label("\(entered) von \(lines.count) Konten eingetragen", systemImage: "banknote")
                        .font(.headline).listRowBackground(Color.blue.opacity(0.12))
                    ForEach(lines) { line in
                        VStack(alignment: .leading, spacing: 4) {
                            MoneyField(title: Text(verbatim: line.name), text: binding(for: line.id), allowsNegative: true,
                                       prompt: String(localized: "unverändert"),
                                       identifier: AccessibilityID.Finance.balancesField(line.name))
                            if let newValue = MoneyField.cents(from: texts[line.id] ?? "", allowsNegative: true) {
                                HStack {
                                    if let previous = line.balanceCents {
                                        Text(FinanceText.amount(previous))
                                        Image(systemName: "arrow.right")
                                    }
                                    Text(FinanceText.amount(newValue)).bold()
                                }.monospacedDigit().foregroundStyle(.blue)
                            }
                            Text(lastBalance(line, calendar: model.calendar))
                                .font(.caption).foregroundStyle(.secondaryText)
                        }
                    }
                } footer: {
                    Text("Leere Felder bleiben beim letzten Stand. Schulden werden als negativer Betrag geführt.")
                        .foregroundStyle(.secondaryText)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(FinanceSheetActions(title: Text("Stände eintragen"),
                                          cancelID: AccessibilityID.Finance.balancesCancel,
                                          saveID: AccessibilityID.Finance.balancesSave, canSave: canSave, save: save))
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                day = model.store.today.startDate(in: model.calendar)
            }
        }
        .modifier(UITestAppearance())
    }

    private func binding(for id: UUID) -> Binding<String> {
        Binding(get: { texts[id] ?? "" }, set: { texts[id] = $0 })
    }

    /// "zuletzt 2.340,18 € am 10. Dez." or "noch kein Stand".
    private func lastBalance(_ line: FinanceModel.AccountLine, calendar: Calendar) -> String {
        guard let cents = line.balanceCents, let balanceDay = line.balanceDay else { return String(localized: "noch kein Stand") }
        return String(localized: "zuletzt \(FinanceText.amount(cents)) am \(FinanceText.shortDate(balanceDay, calendar: calendar))")
    }

    private func save() {
        let model = environment.finance
        let chosen = PlanDay(date: day, calendar: model.calendar)
        guard model.recordBalances(day: chosen, texts: texts) else { return }
        dismiss()
    }
}
