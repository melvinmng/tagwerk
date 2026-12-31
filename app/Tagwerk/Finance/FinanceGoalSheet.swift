import SwiftUI
import TagwerkCore

struct FinanceGoalForm {
    var title = ""
    var target = ""
    var saved = ""
    var targetDate = Date.now
    var usesAccount = false
    var accountID: UUID?

    /// The title is required only for saving. Preview the amounts as soon as the inputs are complete.
    func draft(calendar: Calendar, accounts: [FinanceAccountRecord], locale: Locale = .current) -> FinanceGoalDraft? {
        guard let targetCents = MoneyField.cents(from: target, allowsNegative: false, locale: locale), targetCents > 0 else { return nil }
        let savedCents = MoneyField.cents(from: saved, allowsNegative: false, locale: locale)
        if usesAccount {
            guard accounts.contains(where: { $0.id == accountID }) else { return nil }
        } else if savedCents == nil && !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil
        }
        let day = PlanDay(date: targetDate, calendar: calendar)
        return FinanceGoalDraft(title: title, targetCents: targetCents, targetDayKey: NoteDayKey.string(day),
                                savedCents: savedCents ?? 0, accountID: usesAccount ? accountID : nil)
    }
}

struct FinanceGoalFormValues: Equatable {
    let title: String
    let target: String
    let saved: String
    let targetDay: PlanDay
    let usesAccount: Bool
    let accountID: UUID?

    init(_ form: FinanceGoalForm, calendar: Calendar) {
        title = form.title
        target = form.target
        saved = form.saved
        targetDay = PlanDay(date: form.targetDate, calendar: calendar)
        usesAccount = form.usesAccount
        accountID = form.usesAccount ? form.accountID : nil
    }
}

struct FinanceGoalSheet: View {
    let recordID: UUID?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var form = FinanceGoalForm()
    @State private var initialValues: FinanceGoalFormValues?

    var body: some View {
        let model = environment.finance
        let allAccounts = model.store.accounts(includingArchived: true)
        let accounts = allAccounts.filter { !$0.isArchived || $0.id == form.accountID }
        let values = FinanceGoalFormValues(form, calendar: model.calendar)
        let draft = initialValues != nil ? form.draft(calendar: model.calendar, accounts: accounts) : nil
        let canSave = draft != nil && !form.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Titel", text: $form.title).accessibilityIdentifier("financeGoal.title")
                    MoneyField(title: Text("Zielbetrag"), text: $form.target, identifier: "financeGoal.target")
                    DatePicker("Zieltag", selection: $form.targetDate, displayedComponents: .date)
                }
                Section {
                    if !accounts.isEmpty || form.usesAccount {
                        Toggle("Stand eines Kontos zählt", isOn: $form.usesAccount)
                    }
                    if form.usesAccount {
                        Picker("Konto", selection: $form.accountID) {
                            Text("Konto auswählen").tag(nil as UUID?)
                            ForEach(accounts, id: \.id) { account in
                                if account.isArchived {
                                    Text("\(account.name) · archiviert").tag(Optional(account.id))
                                } else {
                                    Text(verbatim: account.name).tag(Optional(account.id))
                                }
                            }
                        }
                    } else {
                        MoneyField(title: Text("Bisher gespart"), text: $form.saved, identifier: "financeGoal.saved")
                    }
                    if accounts.isEmpty {
                        Text("Noch kein aktives Konto zum Verknüpfen. Du kannst den Betrag manuell eintragen.")
                            .font(.footnote).foregroundStyle(.secondaryText)
                    }
                }
                if let draft, let tracked = model.trackedGoal(draft, recordID: recordID) {
                    Section("Vorschau") {
                        Text("\(FinanceText.forecastAmount(tracked.remaining)) fehlen noch")
                            .monospacedDigit()
                            .accessibilityIdentifier("financeGoal.remaining")
                        if let rate = tracked.requiredMonthlyRate {
                            Text("\(FinanceText.forecastAmount(rate)) je Monat nötig")
                                .monospacedDigit()
                                .accessibilityIdentifier("financeGoal.rate")
                        }
                    }
                }
            }
            .environment(\.calendar, model.calendar)
            .scrollDismissesKeyboard(.interactively)
            .modifier(FinanceDraftActions(title: recordID == nil ? Text("Neues Sparziel") : Text("Sparziel ändern"),
                                          cancelID: "financeGoal.cancel", saveID: "financeGoal.save", canSave: canSave,
                                          hasChanges: initialValues != nil && values != initialValues) {
                if canSave, let draft { save(draft) }
            })
            .onAppear {
                guard initialValues == nil else { return }
                defer { initialValues = FinanceGoalFormValues(form, calendar: model.calendar) }
                form.targetDate = model.store.today.startDate(in: model.calendar)
                guard let record = model.store.goals().first(where: { $0.id == recordID }) else { return }
                form.title = record.title
                form.target = FinanceText.fieldText(record.targetCents)
                form.saved = FinanceText.fieldText(record.savedCents)
                if let day = NoteDayKey.day(record.targetDayKey) { form.targetDate = day.startDate(in: model.calendar) }
                form.accountID = record.accountID
                form.usesAccount = allAccounts.contains { $0.id == record.accountID }
            }
        }
        .modifier(UITestAppearance())
    }

    private func save(_ draft: FinanceGoalDraft) {
        let model = environment.finance
        if let recordID {
            guard model.store.update(goal: recordID, draft) else { return }
        } else {
            model.store.addGoal(draft)
        }
        dismiss()
    }
}
