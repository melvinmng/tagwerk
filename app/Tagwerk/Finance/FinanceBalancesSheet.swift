import SwiftUI
import TagwerkCore

/// "Stände eintragen": records balances on the selected day. Empty fields use the latest balance on or before that day.
struct FinanceBalancesSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var showsDiscardConfirmation = false
    @State private var date: Date?
    @State private var texts: [UUID: String] = [:]
    @State private var snapshot: (key: PreviewKey, lines: [FinanceModel.BalanceEntryLine])?

    private struct PreviewKey: Equatable {
        let day: PlanDay
        let revision: Int
        let isConcealed: Bool
    }

    var body: some View {
        let model = environment.finance
        let today = model.store.today
        let todayDate = today.startDate(in: model.calendar)
        let chosen = PlanDay(date: date ?? todayDate, calendar: model.calendar)
        let selection = Binding(get: { date ?? todayDate }, set: { date = $0 })
        let key = PreviewKey(day: chosen, revision: model.store.revision, isConcealed: model.lock.isConcealed)
        let lines: [FinanceModel.BalanceEntryLine] = if let snapshot, snapshot.key == key { snapshot.lines } else { [] }
        let summary = FinanceBalancePreview(lines: lines, texts: texts, isConcealed: key.isConcealed)
        NavigationStack {
            Form {
                Section {
                    DatePicker("Datum", selection: selection, in: ...todayDate, displayedComponents: .date)
                        .environment(\.calendar, model.calendar)
                        .accessibilityIdentifier(AccessibilityID.Finance.balancesDate)
                }

                if let summary {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            totalRow(summary.total, chosen: chosen, calendar: model.calendar)
                            Text("\(summary.entered.count) von \(lines.count) Konten eingetragen")
                                .font(.subheadline).foregroundStyle(.secondaryText)
                        }
                        .listRowBackground(Color.blue.opacity(0.12))
                        ForEach(lines) { line in
                            balanceField(line, entered: summary.entered[line.id], chosen: chosen)
                        }
                    } footer: {
                        Text("Leere Felder übernehmen den letzten Stand bis zum gewählten Datum. Schulden werden als negativer Betrag geführt.")
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(FinanceSheetActions(title: Text("Stände eintragen"),
                                          cancelID: AccessibilityID.Finance.balancesCancel,
                                          saveID: AccessibilityID.Finance.balancesSave, canSave: summary?.canSave == true,
                                          save: { save(chosen) }, cancel: cancel))
            .onChange(of: key, initial: true) { _, key in
                guard !key.isConcealed else {
                    snapshot = nil
                    return
                }
                let active = model.balanceEntryLines(on: key.day)
                // A removed account must not leave an invisible invalid field in the draft.
                if !active.isEmpty, !texts.isEmpty {
                    let ids = Set(active.map(\.id))
                    texts = texts.filter { ids.contains($0.key) }
                }
                snapshot = (key, active)
            }
        }
        .interactiveDismissDisabled(needsDiscardConfirmation)
        .alert("Ungesicherte Änderungen verwerfen?", isPresented: $showsDiscardConfirmation) {
            Button("Verwerfen", role: .destructive) { dismiss() }
            Button("Weiter bearbeiten", role: .cancel) {}
        }
        .modifier(UITestAppearance())
    }

    private func balanceDate(_ day: PlanDay, calendar: Calendar) -> String {
        day.startDate(in: calendar).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted,
                                                              calendar: calendar, timeZone: calendar.timeZone))
    }

    @ViewBuilder private func totalRow(_ total: FinanceBalancePreview.Total, chosen: PlanDay, calendar: Calendar) -> some View {
        switch total {
        case let .amount(cents, missing):
            let date = balanceDate(chosen, calendar: calendar)
            AdaptiveValueRow {
                VStack(alignment: .leading, spacing: 3) {
                    if missing == 0 {
                        Text("Summe am \(date)").font(.headline)
                    } else {
                        Text("Teilsumme am \(date)").font(.headline)
                        Text("Konten ohne Stand: \(missing)").font(.subheadline)
                    }
                }
            } value: {
                FinanceHeadlineAmount(cents: cents, identifier: AccessibilityID.Finance.balancesTotal, prominent: false)
            }
        case .noBalances:
            Text("Keine Kontostände für diesen Tag").font(.headline)
        case .invalid:
            Label("Eingaben prüfen", systemImage: "exclamationmark.triangle")
        case .overflow:
            Label("Summe außerhalb des gültigen Bereichs", systemImage: "exclamationmark.triangle")
        }
    }

    private func balanceField(_ line: FinanceModel.BalanceEntryLine, entered: Int?, chosen: PlanDay) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            MoneyField(title: Text(verbatim: line.name), text: binding(for: line.id), allowsNegative: true,
                       prompt: String(localized: "Betrag"), showsCurrencyWithPrompt: false,
                       identifier: AccessibilityID.Finance.balancesField(line.name))
            if let entered {
                preview(line, cents: entered, chosen: chosen)
            } else if (texts[line.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                carryForwardPreview(line.carried, chosen: chosen, calendar: environment.finance.calendar)
                    .font(.caption).foregroundStyle(.secondaryText)
            }
        }
    }

    @ViewBuilder private func preview(_ line: FinanceModel.BalanceEntryLine, cents: Int, chosen: PlanDay) -> some View {
        let model = environment.finance
        let date = balanceDate(chosen, calendar: model.calendar)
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
                    let later = balanceDate(latestDay, calendar: model.calendar)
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
            let date = source.day.map { balanceDate($0, calendar: calendar) } ?? String(localized: "Datum unbekannt")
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
