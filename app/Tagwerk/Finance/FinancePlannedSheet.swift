import SwiftUI
import TagwerkCore

struct FinancePlannedSheet: View {
    let recordID: UUID?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var draft = FinancePlannedItemDraft()
    @State private var amount = ""
    @State private var date = Date.now
    @State private var loaded = false

    private var canSave: Bool {
        loaded && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (MoneyField.cents(from: amount, allowsNegative: false) ?? 0) > 0
    }

    var body: some View {
        let model = environment.finance
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Titel", text: $draft.title).accessibilityIdentifier("financePlanned.title")
                    Picker("Art", selection: $draft.direction) {
                        Text("Einnahme").tag(FinanceItemDirection.income)
                        Text("Ausgabe").tag(FinanceItemDirection.expense)
                    }
                    MoneyField(title: Text("Betrag"), text: $amount, identifier: "financePlanned.amount")
                    DatePicker("Datum", selection: $date, displayedComponents: .date)
                }
                Section {
                    Toggle("In Prognose einbeziehen", isOn: $draft.isIncluded)
                    if !draft.isIncluded {
                        Text("Nicht berücksichtigt").foregroundStyle(.secondaryText)
                    } else if let cents = MoneyField.cents(from: amount, allowsNegative: false), cents > 0 {
                        let sign = draft.direction == .expense ? "−" : "+"
                        AdaptiveValueRow {
                            Text(date, style: .date)
                        } value: {
                            Text(verbatim: sign + FinanceText.amount(cents)).bold().monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("financePlanned.summary")
                        .listRowBackground(Color.accentColor.opacity(0.10))
                    }
                }
                Section {
                    TextField(form: "Notiz", text: $draft.note, axis: .vertical)
                }
            }
            .environment(\.calendar, model.calendar)
            .scrollDismissesKeyboard(.interactively)
            .modifier(FinanceSheetActions(title: recordID == nil ? Text("Neuer Einmalposten") : Text("Einmalposten ändern"),
                                          cancelID: "financePlanned.cancel", saveID: "financePlanned.save",
                                          canSave: canSave, save: save))
            .onAppear {
                guard !loaded else { return }
                loaded = true
                date = model.store.today.adding(days: 1, calendar: model.calendar).startDate(in: model.calendar)
                guard let record = model.store.plannedItems().first(where: { $0.id == recordID }) else { return }
                draft = record.editDraft
                amount = FinanceText.fieldText(record.amountCents)
                if let day = NoteDayKey.day(record.dayKey) { date = day.startDate(in: model.calendar) }
            }
        }
        .modifier(UITestAppearance())
    }

    private func save() {
        let model = environment.finance
        guard canSave, let cents = MoneyField.cents(from: amount, allowsNegative: false) else { return }
        draft.amountCents = cents
        draft.dayKey = NoteDayKey.string(PlanDay(date: date, calendar: model.calendar))
        if let recordID {
            guard model.store.update(plannedItem: recordID, draft) else { return }
        } else {
            model.store.addPlannedItem(draft)
        }
        dismiss()
    }
}
