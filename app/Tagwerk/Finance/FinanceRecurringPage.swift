import SwiftUI
import TagwerkFinance

struct FinanceRecurringPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var sheet: Sheet?

    private struct Sheet: Identifiable {
        let recordID: UUID?
        let id = UUID()
    }

    var body: some View {
        let model = environment.finance
        List {
            ForEach(model.recurringGroups) { group in
                Section {
                    if group.records.isEmpty {
                        Text("Keine Posten in dieser Gruppe").foregroundStyle(.secondaryText)
                    }
                    ForEach(group.records, id: \.id) { record in
                        itemRow(record, model: model)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: group.direction.forecastTitle)
                        Text("Ø \(FinanceText.forecastAmount(group.monthlyTotal)) je Monat")
                            .accessibilityIdentifier("financeRecurring.total.\(group.direction.rawValue)")
                        if group.records.contains(where: { !$0.isPaused && $0.intervalMonths > 1 }) {
                            Text("Die Summe je Monat zählt Posten mit längerem Rhythmus anteilig. Die Prognose rechnet sie im Monat der Fälligkeit.").font(.caption).foregroundStyle(.secondaryText)
                        }
                    }
                }
            }
        }
        .navigationTitle("Wiederkehrend")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { sheet = Sheet(recordID: nil) } label: { Label("Posten hinzufügen", systemImage: "plus.circle") }
                    .accessibilityIdentifier("financeRecurring.add")
            }
        }
        .sheet(item: $sheet) { FinanceRecurringSheet(recordID: $0.recordID) }
    }

    private func itemRow(_ record: FinanceRecurringRecord, model: FinanceModel) -> some View {
        Button {
            sheet = Sheet(recordID: record.id)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: record.title).font(.headline)
                Text(verbatim: FinanceText.amount(record.amountCents)).monospacedDigit()
                let monthly = model.monthlyAmount(for: record)
                if !record.isPaused && monthly.cents != Int64(record.amountCents) {
                    Text("Ø \(FinanceText.forecastAmount(monthly)) je Monat").font(.subheadline)
                }
                Label {
                    Text(verbatim: FinanceText.rhythmLine(record, today: model.forecastDay, calendar: model.calendar))
                } icon: { Image(systemName: record.isPaused ? "pause.circle" : record.direction.symbol) }
                    .font(.footnote).foregroundStyle(.secondaryText)
            }
        }
        .accessibilityIdentifier("financeRecurring.item.\(record.title)")
        .swipeActions {
            Button(role: .destructive) { delete(record, model: model) } label: { Label("Löschen", systemImage: "trash") }
        }
    }

    private func delete(_ record: FinanceRecurringRecord, model: FinanceModel) {
        let id = record.id
        let date = record.createdAt
        let paused = record.isPaused
        let cancelTaskKey = record.cancelTaskKey
        let draft = record.editDraft
        model.store.deleteRecurring(id)
        var notice = UndoCenter.Notice(title: draft.title) {
            model.store.restoreRecurring(draft, id: id, date: date, paused: paused, cancelTaskKey: cancelTaskKey)
        }
        notice.caption = "Gelöscht"
        notice.symbol = "trash.circle.fill"
        environment.undo.show(notice)
    }
}
