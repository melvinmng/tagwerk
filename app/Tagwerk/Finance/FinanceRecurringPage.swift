import SwiftUI
import TagwerkFinance

struct FinanceRecurringPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var query = ""
    @State private var sheet: Sheet?
    @State private var newlyAddedID: UUID?

    private struct Sheet: Identifiable {
        let recordID: UUID?
        let id = UUID()
    }

    struct CancellationDeadline: Identifiable {
        let recordID: UUID
        let title: String
        let day: FinanceDay

        var id: String { "financeRecurring.cancellationDeadline.\(recordID)" }

        static func upcoming(for records: [FinanceRecurringRecord], today: FinanceDay) -> [Self] {
            let deadlines: [Self] = records.compactMap { record in
                guard let key = record.cancelByDayKey, let day = FinanceDay(key: key),
                      (0...30).contains(today.days(to: day)) else { return nil }
                return Self(recordID: record.id, title: record.title, day: day)
            }
            // Swift's stable sort preserves the recurring list order for equal deadlines.
            return deadlines.sorted { $0.day < $1.day }
        }
    }

    struct SearchResults {
        struct Group: Identifiable {
            let source: FinanceRecurringGroup
            let records: [FinanceRecurringRecord]
            let matchingMonthlyTotal: Money?

            var id: FinanceItemDirection { source.id }
        }

        let search: String
        let groups: [Group]
        let deadlines: [CancellationDeadline]

        init(groups: [FinanceRecurringGroup], query: String, today: FinanceDay) {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            search = term
            self.groups = groups.compactMap { group in
                guard !term.isEmpty else { return Group(source: group, records: group.records, matchingMonthlyTotal: nil) }
                let matches = group.records.filter { $0.title.localizedStandardContains(term) }
                guard !matches.isEmpty else { return nil }
                let subtotal = FinanceRecurringGroup.monthlyEquivalent(matches, today: today)
                return Group(source: group, records: matches, matchingMonthlyTotal: Money(rounding: subtotal))
            }
            deadlines = CancellationDeadline.upcoming(for: self.groups.flatMap(\.records), today: today)
        }
    }

    var body: some View {
        ScrollViewReader { reader in
            recurringList
                .sheet(item: $sheet, onDismiss: {
                    guard let id = newlyAddedID else { return }
                    newlyAddedID = nil
                    withAnimation { reader.scrollTo(id, anchor: .center) }
                }) { selection in
                    FinanceRecurringSheet(recordID: selection.recordID) { id in
                        query = ""
                        newlyAddedID = id
                    }
                }
        }
    }

    private var recurringList: some View {
        let model = environment.finance
        let today = model.forecastDay
        let results = SearchResults(groups: model.recurringGroups, query: query, today: today)
        return List {
            if !results.deadlines.isEmpty {
                Section {
                    ForEach(results.deadlines) { deadline in
                        cancellationDeadlineRow(deadline, calendar: model.calendar)
                    }
                } header: {
                    Text("Kündigungsfristen in den nächsten 30 Tagen")
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            ForEach(results.groups) { group in
                Section {
                    if group.records.isEmpty {
                        Text("Keine Posten in dieser Gruppe").foregroundStyle(.secondaryText)
                    }
                    ForEach(group.records, id: \.id) { record in
                        itemRow(record, model: model, today: today).id(record.id)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 4) {
                        AdaptiveValueRow {
                            Text(verbatim: group.source.direction.forecastTitle)
                                .font(.headline)
                                .foregroundStyle(Color.primary)
                        } value: {
                            monthlyTotal(group.source.monthlyTotal, searching: !results.search.isEmpty)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondaryText)
                                .accessibilityIdentifier("financeRecurring.total.\(group.source.direction.rawValue)")
                        }
                        if let subtotal = group.matchingMonthlyTotal {
                            Text("Treffer: Ø \(FinanceText.forecastAmount(subtotal)) je Monat")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("financeRecurring.matches.\(group.id.rawValue)")
                        }
                        if group.source.records.contains(where: { !$0.isPaused && $0.intervalMonths > 1 && $0.endDay(before: today) == nil }) {
                            Text("Die Summe je Monat zählt Posten mit längerem Rhythmus anteilig. Die Prognose rechnet sie im Monat der Fälligkeit.").font(.caption).foregroundStyle(.secondaryText)
                        }
                    }
                }
            }
        }
        .overlay {
            if results.groups.isEmpty && !results.search.isEmpty {
                ContentUnavailableView.search(text: results.search)
            }
        }
        .adaptiveListSearch(text: $query, prompt: Text("Nach Namen suchen"))
        .navigationTitle("Wiederkehrend")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AddToolbarButton(title: "Posten hinzufügen", identifier: "financeRecurring.add") {
                    sheet = Sheet(recordID: nil)
                }
            }
        }
    }

    private func monthlyTotal(_ total: Money, searching: Bool) -> Text {
        let amount = FinanceText.forecastAmount(total)
        return searching ? Text("Gesamte Gruppe: Ø \(amount) je Monat") : Text("Ø \(amount) je Monat")
    }

    private func cancellationDeadlineRow(_ deadline: CancellationDeadline, calendar: Calendar) -> some View {
        let date = FinanceText.fullDate(deadline.day, calendar: calendar)
        let deadlineText = Text("Kündbar bis \(date)")
        return Button {
            sheet = Sheet(recordID: deadline.recordID)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: deadline.title)
                deadlineText.font(.subheadline).foregroundStyle(.secondaryText)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: deadline.title))
        .accessibilityValue(deadlineText)
        .accessibilityIdentifier(deadline.id)
    }

    private func itemRow(_ record: FinanceRecurringRecord, model: FinanceModel, today: FinanceDay) -> some View {
        Button {
            sheet = Sheet(recordID: record.id)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                FinanceEntryHeading(title: record.title, amount: FinanceText.amount(record.amountCents))
                if let monthlyLine = FinanceText.recurringMonthlyLine(model.monthlyAmount(for: record), for: record, today: today) {
                    Text(verbatim: monthlyLine).font(.subheadline)
                }
                Label {
                    Text(verbatim: FinanceText.rhythmLine(record, today: today, calendar: model.calendar))
                } icon: {
                    Image(systemName: record.isPaused && record.endDay(before: today) == nil ? "pause.circle" : record.direction.symbol)
                }
                .font(.footnote).foregroundStyle(.secondaryText)
            }
        }
        .buttonStyle(.plain)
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
        environment.undo.showDeletion(draft.title) {
            model.store.restoreRecurring(draft, id: id, date: date, paused: paused, cancelTaskKey: cancelTaskKey)
        }
    }
}
