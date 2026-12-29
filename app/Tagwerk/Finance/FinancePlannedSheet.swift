import SwiftUI
import TagwerkCore
import TagwerkFinance
import UIKit

struct FinancePlannedSheet: View {
    enum Mode {
        case create
        case edit(UUID)
        case template(FinancePlannedItemDraft)
    }

    let mode: Mode
    let dateWindow: FinancePlannedDateWindow?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var draft = FinancePlannedItemDraft()
    @State private var amount = ""
    @State private var date = Date.now
    @State private var loaded = false

    private var title: Text {
        switch mode {
        case .edit: Text("Einmalposten ändern")
        case .create, .template: Text("Neuer Einmalposten")
        }
    }

    private var canSave: Bool {
        loaded && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (MoneyField.cents(from: amount, allowsNegative: false) ?? 0) > 0
    }

    var body: some View {
        let model = environment.finance
        let selectedDay = PlanDay(date: date, calendar: model.calendar)
        let forecastDay = FinanceDay(year: selectedDay.year, month: selectedDay.month, day: selectedDay.day)
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Titel", text: $draft.title).accessibilityIdentifier("financePlanned.title")
                    FormChoiceRow(title: "Art", selection: $draft.direction, options: [.income, .expense]) {
                        $0 == .income ? String(localized: "Einnahme") : String(localized: "Ausgabe")
                    }
                    MoneyField(title: Text("Betrag"), text: $amount, identifier: "financePlanned.amount")
                    DatePicker("Datum", selection: $date, displayedComponents: .date)
                }
                Section {
                    Toggle("In Prognose einbeziehen", isOn: $draft.isIncluded)
                        .accessibilityIdentifier("financePlanned.include")
                    if loaded, let exclusion = dateWindow?.exclusion(for: forecastDay, isIncluded: draft.isIncluded) {
                        FinancePlannedDateNotice(exclusion: exclusion, calendar: model.calendar, identifier: "financePlanned.dateNotice")
                    }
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
                        .accessibilityIdentifier("financePlanned.note")
                }
            }
            .environment(\.calendar, model.calendar)
            .scrollDismissesKeyboard(.interactively)
            .modifier(FinanceSheetActions(title: title,
                                          cancelID: "financePlanned.cancel", saveID: "financePlanned.save",
                                          canSave: canSave, save: save))
            .onAppear {
                guard !loaded else { return }
                loaded = true
                date = model.store.today.adding(days: 1, calendar: model.calendar).startDate(in: model.calendar)
                switch mode {
                case .create:
                    return
                case .edit(let recordID):
                    guard let record = model.store.plannedItems().first(where: { $0.id == recordID }) else { return }
                    draft = record.editDraft
                    if let day = NoteDayKey.day(draft.dayKey) { date = day.startDate(in: model.calendar) }
                case .template(let template):
                    draft = template
                }
                amount = FinanceText.fieldText(draft.amountCents)
            }
        }
        .modifier(UITestAppearance())
    }

    private func save() {
        let model = environment.finance
        guard canSave, let cents = MoneyField.cents(from: amount, allowsNegative: false) else { return }
        draft.amountCents = cents
        draft.dayKey = NoteDayKey.string(PlanDay(date: date, calendar: model.calendar))
        if case .edit(let recordID) = mode {
            guard model.store.update(plannedItem: recordID, draft) else { return }
        } else {
            model.store.addPlannedItem(draft)
        }
        dismiss()
    }
}

struct FinancePlannedDateNotice: View {
    let exclusion: FinancePlannedDateWindow.Exclusion
    let calendar: Calendar
    let identifier: String

    var body: some View {
        WrappingTextLabel(text: FinanceText.plannedDateNotice(exclusion, calendar: calendar),
                          style: .footnote, color: UIColor(Color.secondaryText), identifier: identifier)
    }
}
