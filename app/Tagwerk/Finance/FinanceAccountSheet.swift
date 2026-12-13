import SwiftUI
import TagwerkCore

/// The sheet that creates an account or changes one: name, kind, whether it counts as liquid, a note and, for a new account, the
/// first balance (of today). There is no field for an IBAN or a bank.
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
    @State private var didLoad = false

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !MoneyField.isInvalid(firstBalance, allowsNegative: true)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier(AccessibilityID.Finance.accountName)
                    Picker("Art", selection: $kind) {
                        ForEach(FinanceAccountKind.allCases, id: \.self) { Text(FinanceText.kindName($0)).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier(AccessibilityID.Finance.accountKind)
                    Toggle("Zählt als liquide", isOn: Binding(get: { countsAsLiquid }, set: { countsAsLiquid = $0; liquidTouched = true }))
                        .accessibilityIdentifier(AccessibilityID.Finance.accountLiquid)
                } footer: {
                    Text("Liquide Konten sind das Geld, das du kurzfristig ausgeben kannst, etwa Girokonto und Tagesgeld.")
                        .foregroundStyle(.secondaryText)
                }

                Section {
                    TextField("Notiz", text: $note, axis: .vertical)
                        .lineLimit(1...4)
                        .accessibilityIdentifier(AccessibilityID.Finance.accountNote)
                } footer: {
                    Text("Ohne IBAN und ohne Namen der Bank: Tagwerk braucht beides nicht.").foregroundStyle(.secondaryText)
                }

                if accountID == nil {
                    Section {
                        MoneyField(title: Text("Erster Stand"), text: $firstBalance, allowsNegative: true,
                                   identifier: AccessibilityID.Finance.accountFirstBalance)
                    } footer: {
                        Text("Optional. Der Stand gilt für heute; Schulden trägst du als negativen Betrag ein.").foregroundStyle(.secondaryText)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(accountID == nil ? String(localized: "Neues Konto") : String(localized: "Konto ändern"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }.accessibilityIdentifier(AccessibilityID.Finance.accountCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { save() }
                        .disabled(!canSave)
                        .accessibilityIdentifier(AccessibilityID.Finance.accountSave)
                }
            }
            .onChange(of: kind) { _, newKind in
                if !liquidTouched { countsAsLiquid = newKind.countsAsLiquidByDefault }
            }
            .onAppear(perform: load)
        }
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
        let cents = MoneyField.cents(from: firstBalance, allowsNegative: true)
        guard environment.finance.saveAccount(id: accountID, name: name, kind: kind, countsAsLiquid: countsAsLiquid, note: note,
                                              firstBalanceCents: cents) else { return }
        dismiss()
    }
}
