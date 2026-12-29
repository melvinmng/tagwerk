import SwiftUI
import TagwerkCore

/// The sheet that creates an account or changes one: name, kind, whether it counts as liquid, a note and, for a new account, the
/// first balance and its date. There is no field for an IBAN or a bank.
struct FinanceAccountSheet: View {
    /// `nil` creates a new account.
    let accountID: UUID?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind = FinanceAccountKind.checking
    @State private var countsAsLiquid = true
    /// Once the user touched the switch, a change of the kind no longer resets it.
    @State private var liquidTouched = false
    @State private var note = ""
    @State private var firstBalance = ""
    @State private var firstBalanceDay: PlanDay?
    @State private var didLoad = false

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !MoneyField.isInvalid(firstBalance, allowsNegative: true)
    }

    private func nameHint(for match: FinanceModel.AccountNameMatch) -> Text {
        switch match {
        case .active: Text("Ein aktives Konto hat bereits diesen Namen. Du kannst trotzdem speichern.")
        case .archived: Text("Ein archiviertes Konto hat bereits diesen Namen. Du kannst trotzdem speichern.")
        case .both: Text("Aktive und archivierte Konten haben bereits diesen Namen. Du kannst trotzdem speichern.")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Name", text: $name)
                        .accessibilityIdentifier(AccessibilityID.Finance.accountName)
                    if let match = environment.finance.accountNameMatch(name, excluding: accountID) {
                        nameHint(for: match)
                            .font(.footnote)
                            .foregroundStyle(.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier(AccessibilityID.Finance.accountNameHint)
                    }
                    Picker("Art", selection: $kind) {
                        ForEach(FinanceAccountKind.allCases, id: \.self) { Text(FinanceText.kindName($0)).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier(AccessibilityID.Finance.accountKind)
                }
                if accountID == nil {
                    Section {
                        MoneyField(title: Text("Erster Stand"), text: $firstBalance, allowsNegative: true,
                                   identifier: AccessibilityID.Finance.accountFirstBalance)
                        firstBalanceDatePicker
                    } footer: {
                        WrappingTextLabel(text: String(localized: "Der erste Stand ist optional. Schulden trägst du als negativen Betrag ein."),
                                          style: .footnote, color: UIColor(Color.secondaryText))
                    }
                }

                Section {
                    Toggle("Zählt als liquide", isOn: Binding(get: { countsAsLiquid }, set: { countsAsLiquid = $0; liquidTouched = true }))
                        .accessibilityIdentifier(AccessibilityID.Finance.accountLiquid)
                } footer: {
                    WrappingTextLabel(text: String(localized: "Liquide Konten sind das Geld, das du kurzfristig ausgeben kannst, etwa Girokonto und Tagesgeld."), style: .footnote, color: UIColor(Color.secondaryText))
                }

                Section {
                    TextField(form: "Notiz", text: $note, axis: .vertical)
                        .lineLimit(1...4)
                        .accessibilityIdentifier(AccessibilityID.Finance.accountNote)
                } footer: {
                    WrappingTextLabel(text: String(localized: "Ohne IBAN und ohne Namen der Bank: Tagwerk braucht beides nicht."), style: .footnote, color: UIColor(Color.secondaryText))
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(FinanceSheetActions(title: accountID == nil ? Text("Neues Konto") : Text("Konto ändern"),
                                          cancelID: AccessibilityID.Finance.accountCancel,
                                          saveID: AccessibilityID.Finance.accountSave, canSave: canSave, save: save))
            .onChange(of: kind) { _, newKind in
                if !liquidTouched { countsAsLiquid = newKind.countsAsLiquidByDefault }
            }
            .onAppear(perform: load)
        }
        .modifier(UITestAppearance())
    }

    private var firstBalanceDatePicker: some View {
        let store = environment.financeStore
        let calendar = store.calendar
        let date = Binding(
            get: { (firstBalanceDay ?? store.today).startDate(in: calendar) },
            set: { firstBalanceDay = PlanDay(date: $0, calendar: calendar) }
        )
        return DatePicker("Datum", selection: date, in: ...store.today.startDate(in: calendar), displayedComponents: .date)
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        guard let accountID, let record = environment.financeStore.account(accountID) else { return }
        name = record.name
        kind = record.kind
        countsAsLiquid = record.countsAsLiquid
        liquidTouched = true
        note = record.note
    }

    private func save() {
        guard canSave else { return }
        let amount = firstBalance.trimmingCharacters(in: .whitespacesAndNewlines)
        let cents = MoneyField.cents(from: amount, allowsNegative: true)
        guard environment.finance.saveAccount(id: accountID, name: name, kind: kind, countsAsLiquid: countsAsLiquid, note: note,
                                              firstBalanceCents: cents, firstBalanceDay: firstBalanceDay) else { return }
        dismiss()
    }
}
