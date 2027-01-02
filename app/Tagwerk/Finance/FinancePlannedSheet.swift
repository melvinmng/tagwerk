import Observation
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
    @State private var initialValues: FinancePlannedFormValues?
    @State private var submission = FinancePlannedSubmission()
    @State private var showsDiscardConfirmation = false

    private var formValues: FinancePlannedFormValues {
        FinancePlannedFormValues(draft: draft, amount: amount, date: date, calendar: environment.finance.calendar)
    }

    private var hasChanges: Bool {
        guard let initialValues else { return false }
        return formValues != initialValues
    }

    private var title: Text {
        switch mode {
        case .edit: Text("Einmalposten ändern")
        case .create, .template: Text("Neuer Einmalposten")
        }
    }

    private var canSave: Bool {
        initialValues != nil && submission.canSubmit && formValues.saveDraft != nil
    }

    var body: some View {
        let model = environment.finance
        let selectedDay = formValues.day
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
                    if initialValues != nil, let exclusion = dateWindow?.exclusion(for: forecastDay, isIncluded: draft.isIncluded) {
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
                                          canSave: canSave, save: save, cancel: cancel))
            .onAppear {
                guard initialValues == nil else { return }
                // Capture all prefilled fields, including the default date on early returns.
                defer { initialValues = formValues }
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
        .interactiveDismissDisabled(hasChanges)
        .alert("Ungesicherte Änderungen verwerfen?", isPresented: $showsDiscardConfirmation) {
            Button("Verwerfen", role: .destructive) { dismiss() }
            Button("Weiter bearbeiten", role: .cancel) {}
        }
        .alert("Der Einmalposten konnte nicht gesichert werden.", isPresented: $submission.showsError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Deine Eingaben bleiben erhalten. Tippe erneut auf „Sichern“.")
        }
        .modifier(UITestAppearance())
    }

    private func cancel() {
        if hasChanges {
            showsDiscardConfirmation = true
        } else {
            dismiss()
        }
    }

    private func save() {
        guard initialValues != nil else { return }
        if submission.save(formValues, mode: mode, store: environment.finance.store) {
            dismiss()
        }
    }
}

@MainActor
@Observable
final class FinancePlannedSubmission {
    private var savingOrSaved = false
    var showsError = false
    var canSubmit: Bool { !savingOrSaved && !showsError }

    func save(_ values: FinancePlannedFormValues, mode: FinancePlannedSheet.Mode, store: FinanceStore) -> Bool {
        guard canSubmit, let draft = values.saveDraft else { return false }
        // Keep the gate closed through dismissal, including queued taps after a successful save.
        savingOrSaved = true
        let saved: Bool
        switch mode {
        case .edit(let id):
            saved = store.update(plannedItem: id, draft)
        case .create, .template:
            saved = store.addPlannedItem(draft) != nil
        }
        if !saved {
            showsError = true
            savingOrSaved = false
        }
        return saved
    }
}

/// Amount and date are edited outside the draft. Preserve even incomplete input and compare only the visible calendar day.
struct FinancePlannedFormValues: Equatable {
    private let draft: FinancePlannedItemDraft
    private let amount: String
    let day: PlanDay

    var saveDraft: FinancePlannedItemDraft? {
        guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let cents = MoneyField.cents(from: amount, allowsNegative: false), cents > 0 else { return nil }
        var result = draft
        result.amountCents = cents
        result.dayKey = NoteDayKey.string(day)
        return result
    }

    init(draft: FinancePlannedItemDraft, amount: String, date: Date, calendar: Calendar) {
        self.draft = draft
        self.amount = amount
        day = PlanDay(date: date, calendar: calendar)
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
