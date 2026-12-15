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
                        Text("\(FinanceText.forecastAmount(group.monthlyTotal)) je Monat")
                            .accessibilityIdentifier("financeRecurring.total.\(group.direction.rawValue)")
                    }
                }
            }
            Section {
                Button { sheet = Sheet(recordID: nil) } label: { Label("Posten hinzufügen", systemImage: "plus.circle") }
                    .accessibilityIdentifier("financeRecurring.add")
            } footer: {
                Text("Die Summe je Monat zählt Posten mit längerem Rhythmus anteilig. Die Prognose rechnet sie im Monat der Fälligkeit.")
            }
        }
        .navigationTitle("Wiederkehrend")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet) { FinanceRecurringSheet(recordID: $0.recordID) }
    }

    private func itemRow(_ record: FinanceRecurringRecord, model: FinanceModel) -> some View {
        Button {
            sheet = Sheet(recordID: record.id)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: record.title).font(.headline)
                Text(verbatim: FinanceText.amount(record.amountCents)).monospacedDigit()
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
