import SwiftUI
import TagwerkCore

struct FinanceRecurringSheet: View {
    let recordID: UUID?
    let onAdded: (UUID) -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var draft = FinanceRecurringDraft()
    @State private var amount = ""
    @State private var adjustment = ""
    @State private var anchor = Date.now
    @State private var endDate = FinanceRecurringEndDate()
    @State private var cancellation = Date.now
    @State private var hasCancellation = false
    @State private var paused = false
    @State private var cadence = 1
    @State private var loaded = false

    private var validAmount: Int? {
        guard let cents = MoneyField.cents(from: amount, allowsNegative: false), cents > 0 else { return nil }
        return cents
    }

    private var adjustmentBasisPoints: Int? {
        let text = adjustment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let fraction = PercentField.fraction(from: text), (-1...1).contains(fraction) else { return nil }
        let scaled = NSDecimalNumber(decimal: fraction * 10_000)
        let points = scaled.intValue
        return scaled == NSDecimalNumber(value: points) ? points : nil
    }

    private var canSave: Bool {
        loaded && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && validAmount != nil
            && !endDate.precedesFirstDueDay(day(anchor))
            && (adjustment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || adjustmentBasisPoints != nil)
    }

    private var endDay: PlanDay {
        endDate.selection(today: environment.finance.store.today, firstDueDay: day(anchor))
    }

    private var endDateSelection: Binding<Date> {
        Binding {
            endDay.startDate(in: environment.finance.calendar)
        } set: { date in
            let selectedDay = day(date)
            if selectedDay != endDay { endDate.chosenDay = selectedDay }
        }
    }

    var body: some View {
        let model = environment.finance
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Titel", text: $draft.title).accessibilityIdentifier("financeRecurring.title")
                    FormChoiceRow(title: "Art", selection: $draft.direction, options: FinanceItemDirection.allCases) {
                        $0.forecastTitle
                    }
                    MoneyField(title: Text("Betrag"), text: $amount, identifier: "financeRecurring.amount")
                    FormChoiceRow(title: "Kategorie", selection: $draft.category, options: FinanceCategory.allCases) {
                        $0.title
                    }
                    if draft.direction == .saving {
                        let goals = model.store.goals()
                        FormChoiceRow(title: "Für Sparziel", selection: $draft.goalID,
                                      options: [nil] + goals.map { Optional($0.id) }) { id in
                            goals.first { $0.id == id }?.title ?? String(localized: "Kein Sparziel")
                        }
                    }
                }
                Section {
                    FormChoiceRow(title: "Rhythmus", selection: $cadence, options: [1, 3, 6, 12, 0]) { months in
                        switch months {
                        case 1: String(localized: "Monatlich")
                        case 3: String(localized: "Alle 3 Monate")
                        case 6: String(localized: "Alle 6 Monate")
                        case 12: String(localized: "Jährlich")
                        default: String(localized: "Anderer Rhythmus")
                        }
                    }
                    if cadence == 0 {
                        ValueStepper("Intervall", value: $draft.intervalMonths, in: 1...24) { String(localized: "Alle \($0) Monate") }
                    }
                    DatePicker("Fällig am", selection: $anchor, displayedComponents: .date)
                    Toggle("Enddatum", isOn: $endDate.isEnabled)
                    if endDate.isEnabled {
                        DatePicker("Endet am", selection: endDateSelection, displayedComponents: .date)
                        if endDate.precedesFirstDueDay(day(anchor)) {
                            Text("Das Enddatum muss am oder nach dem ersten Fälligkeitstag liegen.")
                                .foregroundStyle(.redText)
                        }
                    }
                    Toggle("Kündigungsfrist", isOn: $hasCancellation)
                        .accessibilityIdentifier("financeRecurring.cancellationToggle")
                    if hasCancellation {
                        DatePicker("Kündbar bis", selection: $cancellation, displayedComponents: .date)
                    }
                    PercentField(title: Text("Jährliche Anpassung"), text: $adjustment,
                                 identifier: "financeRecurring.adjustment", allowsNegative: true)
                    if !adjustment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       !PercentField.isInvalid(adjustment), adjustmentBasisPoints == nil {
                        Text("Gib eine Anpassung von −100 % bis 100 % mit bis zu zwei Nachkommastellen ein.")
                            .foregroundStyle(.redText)
                    }
                }
                Section {
                    Toggle("Pausieren", isOn: $paused)
                    TextField(form: "Notiz", text: $draft.note, axis: .vertical)
                }
                if loaded, let recordID, let record = model.store.recurring().first(where: { $0.id == recordID }) {
                    FinanceCancellationTaskAction(record: record,
                                                  fields: .init(title: draft.title, cancelByDayKey: cancelByDayKey))
                }
            }
            .environment(\.calendar, model.calendar)
            .scrollDismissesKeyboard(.interactively)
            .modifier(FinanceSheetActions(title: recordID == nil ? Text("Neuer Posten") : Text("Posten ändern"),
                                          cancelID: "financeRecurring.cancel", saveID: "financeRecurring.save",
                                          canSave: canSave, save: save))
            .onAppear(perform: load)
        }
        .modifier(UITestAppearance())
    }

    private func day(_ date: Date) -> PlanDay { PlanDay(date: date, calendar: environment.finance.calendar) }

    private var cancelByDayKey: String? {
        hasCancellation ? NoteDayKey.string(day(cancellation)) : nil
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let model = environment.finance
        let today = model.store.today.startDate(in: model.calendar)
        anchor = today
        cancellation = today
        guard let record = model.store.recurring().first(where: { $0.id == recordID }) else { return }
        draft = record.editDraft
        amount = FinanceText.fieldText(record.amountCents)
        paused = record.isPaused
        cadence = [1, 3, 6, 12].contains(record.intervalMonths) ? record.intervalMonths : 0
        if let day = NoteDayKey.day(record.anchorDayKey) { anchor = day.startDate(in: model.calendar) }
        endDate = FinanceRecurringEndDate(savedDay: record.endDayKey.flatMap(NoteDayKey.day))
        if let key = record.cancelByDayKey, let day = NoteDayKey.day(key) {
            cancellation = day.startDate(in: model.calendar)
            hasCancellation = true
        }
        if let points = record.adjustBasisPointsPerYear {
            adjustment = (Decimal(points) / 100).formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
        }
    }

    private func save() {
        let store = environment.financeStore
        guard canSave, let cents = validAmount else { return }
        draft.amountCents = cents
        if cadence != 0 { draft.intervalMonths = cadence }
        draft.anchorDayKey = NoteDayKey.string(day(anchor))
        draft.endDayKey = endDate.isEnabled ? NoteDayKey.string(endDay) : nil
        draft.cancelByDayKey = cancelByDayKey
        draft.adjustBasisPointsPerYear = adjustmentBasisPoints
        if let recordID {
            guard store.update(recurring: recordID, draft) else { return }
            store.setPaused(recordID, paused)
        } else {
            let item = store.addRecurring(draft)
            if paused { store.setPaused(item.id, true) }
            onAdded(item.id)
        }
        dismiss()
    }
}

/// Keeps the automatic suggestion separate from an end day chosen or saved for the item.
struct FinanceRecurringEndDate {
    var isEnabled: Bool
    var chosenDay: PlanDay?

    init(savedDay: PlanDay? = nil) {
        isEnabled = savedDay != nil
        chosenDay = savedDay
    }

    func selection(today: PlanDay, firstDueDay: PlanDay) -> PlanDay {
        chosenDay ?? max(today, firstDueDay)
    }

    func precedesFirstDueDay(_ firstDueDay: PlanDay) -> Bool {
        guard isEnabled, let chosenDay else { return false }
        return chosenDay < firstDueDay
    }
}
