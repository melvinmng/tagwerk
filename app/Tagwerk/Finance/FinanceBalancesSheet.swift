import SwiftUI
import TagwerkCore

/// "Stände eintragen": records balances on the selected day. Empty fields use the latest balance on or before that day.
struct FinanceBalancesSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var showsDiscardConfirmation = false
    @State private var date: Date?
    @State private var texts: [UUID: String] = [:]
    @State private var lines: [FinanceModel.BalanceEntryLine] = []

    private struct PreviewKey: Equatable {
        let day: PlanDay
        let revision: Int
        let isConcealed: Bool
    }

    private var canSave: Bool {
        !texts.values.contains { MoneyField.isInvalid($0, allowsNegative: true) }
    }

    var body: some View {
        let model = environment.finance
        let today = model.store.today
        let todayDate = today.startDate(in: model.calendar)
        let chosen = PlanDay(date: date ?? todayDate, calendar: model.calendar)
        let selection = Binding(get: { date ?? todayDate }, set: { date = $0 })
        let isConcealed = model.lock.isConcealed
        let visibleLines = isConcealed ? [] : lines
        NavigationStack {
            Form {
                Section {
                    DatePicker("Datum", selection: selection, in: ...todayDate, displayedComponents: .date)
                        .environment(\.calendar, model.calendar)
                        .accessibilityIdentifier(AccessibilityID.Finance.balancesDate)
                }

                Section {
                    let entered = visibleLines.count { MoneyField.cents(from: texts[$0.id] ?? "", allowsNegative: true) != nil }
                    Label("\(entered) von \(visibleLines.count) Konten eingetragen", systemImage: "banknote")
                        .font(.headline).listRowBackground(Color.blue.opacity(0.12))
                    ForEach(visibleLines) { line in
                        let text = texts[line.id] ?? ""
                        VStack(alignment: .leading, spacing: 4) {
                            MoneyField(title: Text(verbatim: line.name), text: binding(for: line.id), allowsNegative: true,
                                       prompt: String(localized: "Betrag"), showsCurrencyWithPrompt: false,
                                       identifier: AccessibilityID.Finance.balancesField(line.name))
                            if let newValue = MoneyField.cents(from: text, allowsNegative: true) {
                                preview(line, cents: newValue, chosen: chosen)
                            } else if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                carryForwardPreview(line.carried, chosen: chosen, calendar: model.calendar)
                                    .font(.caption).foregroundStyle(.secondaryText)
                            }
                        }
                    }
                } footer: {
                    Text("Leere Felder übernehmen den letzten Stand bis zum gewählten Datum. Schulden werden als negativer Betrag geführt.")
                        .foregroundStyle(.secondaryText)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(FinanceSheetActions(title: Text("Stände eintragen"),
                                          cancelID: AccessibilityID.Finance.balancesCancel,
                                          saveID: AccessibilityID.Finance.balancesSave, canSave: !isConcealed && canSave,
                                          save: { save(chosen) }, cancel: cancel))
            .onChange(of: PreviewKey(day: chosen, revision: model.store.revision, isConcealed: isConcealed), initial: true) { _, key in
                lines = model.balanceEntryLines(on: key.day)
            }
        }
        .interactiveDismissDisabled(needsDiscardConfirmation)
        .alert("Ungesicherte Änderungen verwerfen?", isPresented: $showsDiscardConfirmation) {
            Button("Verwerfen", role: .destructive) { dismiss() }
            Button("Weiter bearbeiten", role: .cancel) {}
        }
        .modifier(UITestAppearance())
    }

    @ViewBuilder private func preview(_ line: FinanceModel.BalanceEntryLine, cents: Int, chosen: PlanDay) -> some View {
        let model = environment.finance
        let date = chosen.startDate(in: model.calendar).formatted(date: .abbreviated, time: .omitted)
        VStack(alignment: .leading, spacing: 4) {
            if let previous = line.carried, previous.day == chosen {
                Text("Ersetzt am \(date) · \(FinanceText.amount(previous.cents)) → \(FinanceText.amount(cents))")
            } else if chosen < model.store.today {
                Text("Nachtrag am \(date) · \(FinanceText.amount(cents))")
            } else {
                Text("Neuer Stand am \(date) · \(FinanceText.amount(cents))")
            }
            if let latest = line.latest, let latestDay = latest.day {
                if latestDay > chosen {
                    let later = latestDay.startDate(in: model.calendar).formatted(date: .abbreviated, time: .omitted)
                    Text("Stand vom \(later) bleibt \(FinanceText.amount(latest.cents)).").foregroundStyle(.secondaryText)
                } else if latestDay < chosen {
                    Text("zuletzt \(FinanceText.amount(latest.cents)) am \(FinanceText.shortDate(latestDay, calendar: model.calendar))")
                        .foregroundStyle(.secondaryText)
                }
            }
        }
        .font(.subheadline).monospacedDigit()
    }

    private func binding(for id: UUID) -> Binding<String> {
        Binding(get: { texts[id] ?? "" }, set: { texts[id] = $0 })
    }

    @ViewBuilder private func carryForwardPreview(_ source: FinanceModel.BalanceEntryValue?, chosen: PlanDay,
                                                  calendar: Calendar) -> some View {
        if let source {
            let amount = FinanceText.amount(source.cents)
            let date = source.day.map {
                $0.startDate(in: calendar).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted,
                                                                     calendar: calendar, timeZone: calendar.timeZone))
            } ?? String(localized: "Datum unbekannt")
            if source.day == chosen {
                Text("Bereits erfasst · \(amount) am \(date)")
            } else {
                Text("Übernimmt \(amount) vom \(date)")
            }
        } else {
            Text("Kein Stand bis zu diesem Datum. Kein Eintrag.")
        }
    }

    private var needsDiscardConfirmation: Bool {
        !environment.finance.lock.isConcealed && Self.hasEntries(in: texts)
    }

    /// Even a partial or invalid amount is user input. Carry-forward previews never enter the text fields.
    nonisolated static func hasEntries(in texts: [UUID: String]) -> Bool {
        texts.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func cancel() {
        if needsDiscardConfirmation {
            showsDiscardConfirmation = true
        } else {
            dismiss()
        }
    }

    private func save(_ chosen: PlanDay) {
        let model = environment.finance
        guard !model.lock.isConcealed, model.recordBalances(day: chosen, texts: texts) else { return }
        dismiss()
    }
}
