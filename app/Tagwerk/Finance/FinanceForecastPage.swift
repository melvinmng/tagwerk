import SwiftUI
import TagwerkFinance

struct FinanceForecastPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showTable = false
    @State private var sheet: PlannedSheet?

    private struct PlannedSheet: Identifiable {
        let recordID: UUID?
        let id = UUID()
    }

    var body: some View {
        let model = environment.finance
        List {
            if let snapshot = model.forecastSnapshot {
                Section {
                    Label {
                        Text(verbatim: FinanceText.forecastStatus(snapshot.forecast, calendar: model.calendar))
                    } icon: {
                        Image(systemName: snapshot.forecast.warningMonth == nil ? "checkmark.circle" : "exclamationmark.triangle")
                    }
                    .foregroundStyle(snapshot.forecast.warningMonth == nil ? .greenText : .orangeText)
                    .accessibilityIdentifier("financeForecast.status")

                    Toggle("Als Tabelle zeigen", isOn: $showTable)
                        .accessibilityIdentifier("financeForecast.showTable")
                    if !showTable {
                        FinanceForecastChart(snapshot: snapshot, calendar: model.calendar)
                        legend(margin: snapshot.input.marginPercent)
                    }
                } footer: {
                    Text("Die Linie folgt aus deinen Posten. Die Spanne ist eine Schätzung und kein statistisches Maß; sie wächst mit jedem Monat, weil sich eine falsche Schätzung aufsummiert.")
                }

                if showTable { FinanceForecastTable(months: snapshot.forecast.months, calendar: model.calendar) }
            } else {
                Text("Erfasse einen Stand für ein liquides Konto, um die Prognose zu sehen.")
                    .foregroundStyle(.secondaryText)
            }

            Section("Geplante Einmalposten") {
                ForEach(model.store.plannedItems(), id: \.id) { record in
                    plannedRow(record, model: model)
                }
                Button { sheet = PlannedSheet(recordID: nil) } label: { Label("Einmalposten hinzufügen", systemImage: "plus.circle") }
                    .accessibilityIdentifier("financeForecast.addItem")
            }

            FinanceForecastSettingsSection(title: "Annahmen")
        }
        .navigationTitle("Prognose")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet) { FinancePlannedSheet(recordID: $0.recordID) }
    }

    private func plannedRow(_ record: FinancePlannedItemRecord, model: FinanceModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                sheet = PlannedSheet(recordID: record.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: record.title)
                    if let day = FinanceDay(key: record.dayKey) {
                        Text(verbatim: FinanceText.fullDate(day, calendar: model.calendar))
                            .font(.footnote).foregroundStyle(.secondaryText)
                    }
                    let signedCents = record.direction == .income ? record.amountCents : -record.amountCents
                    Text(verbatim: FinanceText.amount(signedCents)).monospacedDigit()
                }
            }
            .buttonStyle(.borderless)
            Toggle("Mitrechnen", isOn: Binding(get: { record.isIncluded }, set: { model.store.setIncluded(record.id, $0) }))
                .accessibilityIdentifier("financeForecast.include.\(record.title)")
        }
        .swipeActions {
            Button(role: .destructive) { model.store.deletePlannedItem(record.id) } label: { Label("Löschen", systemImage: "trash") }
        }
    }

    private func legend(margin: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Gerechnet aus Posten", systemImage: "line.diagonal")
            Label("Spanne der Schätzung (±\((Decimal(margin) / 100).formatted(.percent)))", systemImage: "rectangle.fill")
            Label("Einmalposten", systemImage: "diamond.fill")
            Label("Puffer", systemImage: "minus")
        }
        .font(.footnote)
        .foregroundStyle(.secondaryText)
    }
}

struct FinanceForecastTable: View {
    let months: [ForecastMonth]
    let calendar: Calendar

    var body: some View {
        ForEach(months.indices, id: \.self) { index in
            let month = months[index]
            Section {
                amount("Einnahmen", month.income)
                amount("Ausgaben", month.expenses)
                amount("Sparen", month.savings)
                amount("Einmalposten", month.plannedNet)
                amount("Variable Ausgaben (≈ geschätzt)", month.variable)
                LabeledContent("Mitte (≈ geschätzt)", value: FinanceText.forecastAmount(month.middle))
                LabeledContent {
                    Text("\(FinanceText.forecastAmount(month.lower)) bis \(FinanceText.forecastAmount(month.upper))")
                } label: { Text("Spanne der Schätzung") }
            } header: {
                Text(verbatim: FinanceText.monthName(month.month, calendar: calendar))
                    .accessibilityIdentifier("financeForecast.month.\(index + 1)")
            }
        }
    }

    private func amount(_ label: LocalizedStringKey, _ amount: Money) -> some View {
        LabeledContent { Text(verbatim: FinanceText.forecastAmount(amount)) } label: { Text(label) }
    }
}
