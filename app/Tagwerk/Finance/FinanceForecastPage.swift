import SwiftUI
import TagwerkFinance

struct FinanceForecastPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var addsAccount = false
    @State private var entersBalances = false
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
                    HStack(alignment: .top) {
                        Image(systemName: snapshot.forecast.warningMonth == nil ? "checkmark.circle" : "exclamationmark.triangle")
                            .foregroundStyle(snapshot.forecast.warningMonth == nil ? .greenText : .orangeText)
                            .accessibilityHidden(true)
                        WrappingTextLabel(text: FinanceText.forecastStatus(snapshot.forecast, calendar: model.calendar),
                                          identifier: "financeForecast.status")
                    }

                    Toggle("Als Tabelle zeigen", isOn: $showTable)
                        .accessibilityIdentifier("financeForecast.showTable")
                    if !showTable {
                        FinanceForecastChart(snapshot: snapshot, calendar: model.calendar)
                        legend(margin: snapshot.input.marginPercent)
                    }
                } footer: {
                    WrappingTextLabel(text: String(localized: "Die Linie folgt aus deinen Posten. Die Spanne ist eine Schätzung und kein statistisches Maß; sie wächst mit jedem Monat, weil sich eine falsche Schätzung aufsummiert."), style: .footnote)
                }

                if showTable { FinanceForecastTable(months: snapshot.forecast.months, calendar: model.calendar) }
            } else {
                Text("Erfasse einen Stand für ein liquides Konto, um die Prognose zu sehen.")
                    .foregroundStyle(.secondaryText)
                if model.accountLines.contains(where: \.countsAsLiquid) {
                    Button("Stände eintragen") { entersBalances = true }.buttonStyle(.borderedProminent)
                } else {
                    Button("Konto hinzufügen") { addsAccount = true }.buttonStyle(.borderedProminent)
                }
            }

            Section {
                ForEach(model.store.plannedItems(), id: \.id) { record in
                    plannedRow(record, model: model)
                }
                Button { sheet = PlannedSheet(recordID: nil) } label: { Label("Einmalposten hinzufügen", systemImage: "plus.circle") }
                    .accessibilityIdentifier("financeForecast.addItem")
            } header: {
                WrappingTextLabel(text: String(localized: "Geplante Einmalposten"), style: .headline)
                    .accessibilityAddTraits(.isHeader)
            }

            FinanceForecastSettingsSection(title: "Annahmen")
        }
        .navigationTitle("Prognose")
        .sheet(isPresented: $addsAccount) { FinanceAccountSheet(accountID: nil) }
        .sheet(isPresented: $entersBalances) { FinanceBalancesSheet() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AddToolbarButton(title: "Einmalposten hinzufügen", identifier: "financeForecast.addItem.toolbar") {
                    sheet = PlannedSheet(recordID: nil)
                }
            }
        }
        .sheet(item: $sheet) { FinancePlannedSheet(recordID: $0.recordID) }
    }

    private func plannedRow(_ record: FinancePlannedItemRecord, model: FinanceModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                sheet = PlannedSheet(recordID: record.id)
            } label: {
                let signedCents = record.direction == .income ? record.amountCents : -record.amountCents
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(verbatim: record.title).font(.headline).fixedSize()
                                Spacer()
                                Text(verbatim: FinanceText.amount(signedCents)).monospacedDigit().fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: record.title).font(.headline)
                                Text(verbatim: FinanceText.amount(signedCents)).monospacedDigit()
                            }
                        }
                        if let day = FinanceDay(key: record.dayKey) {
                            Text(verbatim: FinanceText.fullDate(day, calendar: model.calendar))
                                .font(.footnote).foregroundStyle(.secondaryText)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "pencil").accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            Toggle("Mitrechnen", isOn: Binding(get: { record.isIncluded }, set: { model.store.setIncluded(record.id, $0) }))
                .accessibilityIdentifier("financeForecast.include.\(record.title)")
        }
        .swipeActions {
            Button(role: .destructive) { model.store.deletePlannedItem(record.id, undo: environment.undo) } label: { Label("Löschen", systemImage: "trash") }
        }
    }

    private func legend(margin: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            legendItem(String(localized: "Gerechnet aus Posten"), symbol: "line.diagonal")
            legendItem(String(localized: "Spanne der Schätzung (±\((Decimal(margin) / 100).formatted(.percent)))"), symbol: "rectangle.fill")
            legendItem(String(localized: "Einmalposten"), symbol: "diamond.fill")
            legendItem(String(localized: "Puffer"), symbol: "minus")
        }
        .font(.footnote)
        .foregroundStyle(.secondaryText)
    }

    private func legendItem(_ text: String, symbol: String) -> some View {
        HStack(alignment: .top) {
            Image(systemName: symbol).accessibilityHidden(true)
            WrappingTextLabel(text: text, style: .footnote)
        }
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
