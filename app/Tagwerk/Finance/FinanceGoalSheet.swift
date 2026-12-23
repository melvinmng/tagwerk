import SwiftUI
import TagwerkCore

struct FinanceGoalSheet: View {
    let recordID: UUID?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var draft = FinanceGoalDraft()
    @State private var target = ""
    @State private var saved = ""
    @State private var targetDate = Date.now
    @State private var usesAccount = false
    @State private var loaded = false

    private var canSave: Bool {
        loaded && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (MoneyField.cents(from: target, allowsNegative: false) ?? 0) > 0
            && (usesAccount ? draft.accountID != nil : !MoneyField.isInvalid(saved, allowsNegative: false))
    }

    var body: some View {
        let model = environment.finance
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Titel", text: $draft.title).accessibilityIdentifier("financeGoal.title")
                    MoneyField(title: Text("Zielbetrag"), text: $target, identifier: "financeGoal.target")
                    DatePicker("Zieltag", selection: $targetDate, displayedComponents: .date)
                }
                Section {
                    let accounts = model.store.accounts()
                    let linked = draft.accountID.flatMap { id in
                        model.store.accounts(includingArchived: true).first { $0.id == id && $0.isArchived }
                    }
                    if !accounts.isEmpty || linked != nil {
                        Toggle("Stand eines Kontos zählt", isOn: $usesAccount)
                    }
                    if usesAccount && (!accounts.isEmpty || linked != nil) {
                        Picker("Konto", selection: $draft.accountID) {
                            Text("Konto auswählen").tag(nil as UUID?)
                            if let linked {
                                Text("\(linked.name) · archiviert").tag(Optional(linked.id))
                            }
                            ForEach(accounts, id: \.id) { account in
                                Text(verbatim: account.name).tag(Optional(account.id))
                            }
                        }
                    } else {
                        MoneyField(title: Text("Bisher gespart"), text: $saved, identifier: "financeGoal.saved")
                    }
                    if accounts.isEmpty && linked == nil {
                        Text("Noch kein aktives Konto zum Verknüpfen. Du kannst den Betrag manuell eintragen.")
                            .font(.footnote).foregroundStyle(.secondaryText)
                    }
                }
            }
            .environment(\.calendar, model.calendar)
            .scrollDismissesKeyboard(.interactively)
            .modifier(FinanceSheetActions(title: recordID == nil ? Text("Neues Sparziel") : Text("Sparziel ändern"),
                                          cancelID: "financeGoal.cancel", saveID: "financeGoal.save", canSave: canSave, save: save))
            .onAppear {
                guard !loaded else { return }
                loaded = true
                targetDate = model.store.today.startDate(in: model.calendar)
                guard let record = model.store.goals().first(where: { $0.id == recordID }) else { return }
                draft = record.editDraft
                target = FinanceText.fieldText(record.targetCents)
                saved = FinanceText.fieldText(record.savedCents)
                if let day = NoteDayKey.day(record.targetDayKey) { targetDate = day.startDate(in: model.calendar) }
                usesAccount = model.store.accounts(includingArchived: true).contains { $0.id == draft.accountID }
            }
        }
        .modifier(UITestAppearance())
    }

    private func save() {
        let model = environment.finance
        guard canSave, let cents = MoneyField.cents(from: target, allowsNegative: false) else { return }
        draft.targetCents = cents
        draft.savedCents = MoneyField.cents(from: saved, allowsNegative: false) ?? 0
        draft.targetDayKey = NoteDayKey.string(PlanDay(date: targetDate, calendar: model.calendar))
        if !usesAccount { draft.accountID = nil }
        if let recordID {
            guard model.store.update(goal: recordID, draft) else { return }
        } else {
            model.store.addGoal(draft)
        }
        dismiss()
    }
}
