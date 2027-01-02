import SwiftUI
import TagwerkCore

struct FinanceAccountForm: Equatable {
    var name = ""
    var kind = FinanceAccountKind.checking
    var countsAsLiquid = true
    var note = ""
    var firstBalance = ""
    var firstBalanceDay: PlanDay?
}

/// The sheet that creates an account or changes one: name, kind, whether it counts as liquid, a note and, for a new account, the
/// first balance and its date. There is no field for an IBAN or a bank.
struct FinanceAccountSheet: View {
    /// `nil` creates a new account.
    let accountID: UUID?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var form = FinanceAccountForm()
    @State private var initialForm: FinanceAccountForm?
    /// Once the user touched the switch, a change of the kind no longer resets it.
    @State private var liquidTouched = false

    private var canSave: Bool {
        !form.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !MoneyField.isInvalid(form.firstBalance, allowsNegative: true)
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
                    TextField(form: "Name", text: $form.name)
                        .accessibilityIdentifier(AccessibilityID.Finance.accountName)
                    if let match = environment.finance.accountNameMatch(form.name, excluding: accountID) {
                        nameHint(for: match)
                            .font(.footnote)
                            .foregroundStyle(.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier(AccessibilityID.Finance.accountNameHint)
                    }
                    Picker("Art", selection: $form.kind) {
                        ForEach(FinanceAccountKind.allCases, id: \.self) { Text(FinanceText.kindName($0)).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier(AccessibilityID.Finance.accountKind)
                }
                if accountID == nil {
                    Section {
                        MoneyField(title: Text("Erster Stand"), text: $form.firstBalance, allowsNegative: true,
                                   identifier: AccessibilityID.Finance.accountFirstBalance)
                        firstBalanceDatePicker
                    } footer: {
                        WrappingTextLabel(text: String(localized: "Der erste Stand ist optional. Schulden trägst du als negativen Betrag ein."),
                                          style: .footnote, color: UIColor(Color.secondaryText))
                    }
                }

                Section {
                    Toggle("Zählt als liquide", isOn: Binding(get: { form.countsAsLiquid }, set: { form.countsAsLiquid = $0; liquidTouched = true }))
                        .accessibilityIdentifier(AccessibilityID.Finance.accountLiquid)
                } footer: {
                    WrappingTextLabel(text: String(localized: "Liquide Konten sind das Geld, das du kurzfristig ausgeben kannst, etwa Girokonto und Tagesgeld."), style: .footnote, color: UIColor(Color.secondaryText))
                }

                Section {
                    TextField(form: "Notiz", text: $form.note, axis: .vertical)
                        .lineLimit(1...4)
                        .accessibilityIdentifier(AccessibilityID.Finance.accountNote)
                } footer: {
                    WrappingTextLabel(text: String(localized: "Ohne IBAN und ohne Namen der Bank: Tagwerk braucht beides nicht."), style: .footnote, color: UIColor(Color.secondaryText))
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(FinanceDraftActions(title: accountID == nil ? Text("Neues Konto") : Text("Konto ändern"),
                                          cancelID: AccessibilityID.Finance.accountCancel,
                                          saveID: AccessibilityID.Finance.accountSave, canSave: canSave,
                                          hasChanges: initialForm != nil && form != initialForm, save: save))
            .onChange(of: form.kind) { _, newKind in
                if !liquidTouched { form.countsAsLiquid = newKind.countsAsLiquidByDefault }
            }
            .onAppear(perform: load)
        }
        .modifier(UITestAppearance())
    }

    private var firstBalanceDatePicker: some View {
        let store = environment.financeStore
        let calendar = store.calendar
        let date = Binding(
            get: { (form.firstBalanceDay ?? store.today).startDate(in: calendar) },
            set: { form.firstBalanceDay = PlanDay(date: $0, calendar: calendar) }
        )
        return DatePicker("Datum", selection: date, in: ...store.today.startDate(in: calendar), displayedComponents: .date)
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
    }

    private func load() {
        guard initialForm == nil else { return }
        let store = environment.financeStore
        if let accountID, let record = store.account(accountID) {
            form = FinanceAccountForm(name: record.name, kind: record.kind, countsAsLiquid: record.countsAsLiquid, note: record.note)
            liquidTouched = true
        } else if accountID == nil {
            form.firstBalanceDay = store.today
        }
        initialForm = form
    }

    private func save() {
        guard canSave else { return }
        let amount = form.firstBalance.trimmingCharacters(in: .whitespacesAndNewlines)
        let cents = MoneyField.cents(from: amount, allowsNegative: true)
        guard environment.finance.saveAccount(id: accountID, name: form.name, kind: form.kind,
                                              countsAsLiquid: form.countsAsLiquid, note: form.note,
                                              firstBalanceCents: cents, firstBalanceDay: form.firstBalanceDay) else { return }
        dismiss()
    }
}
