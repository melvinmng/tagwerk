import SwiftUI
import TagwerkFinance

struct FinanceForecastPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var addsAccount = false
    @State private var entersBalances = false
    @State private var showTable = false
    @State private var showsOnlyCountedItems = false
    @State private var sheet: PlannedSheet?

    private struct PlannedSheet: Identifiable {
        let mode: FinancePlannedSheet.Mode
        let id = UUID()
    }

    var body: some View {
        let model = environment.finance
        let snapshot = model.forecastSnapshot
        let plannedDateWindow = snapshot?.plannedDateWindow
        let filteredForecast = showsOnlyCountedItems ? snapshot?.forecast : nil
        let plannedItems = model.plannedItems(in: filteredForecast)
        List {
            if let snapshot {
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
                    WrappingTextLabel.footnote("Die Prognose beruht auf deinen Posten. Die Spanne ist eine Schätzung, kein statistisches Maß. Sie wächst, weil sich Abweichungen von Monat zu Monat summieren.")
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
                if snapshot != nil {
                    Toggle("Nur Posten in der Prognose", isOn: $showsOnlyCountedItems)
                        .accessibilityIdentifier("financeForecast.onlyCountedItems")
                }
                if filteredForecast != nil && plannedItems.isEmpty {
                    Text("Keine Einmalposten in der Prognose.")
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("financeForecast.noCountedItems")
                }
                ForEach(plannedItems, id: \.id) { record in
                    plannedRow(record, model: model, dateWindow: plannedDateWindow)
                        .groupedListRow()
                }
                Button { sheet = PlannedSheet(mode: .create) } label: { Label("Einmalposten hinzufügen", systemImage: "plus.circle") }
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
                    sheet = PlannedSheet(mode: .create)
                }
            }
        }
        .sheet(item: $sheet) { FinancePlannedSheet(mode: $0.mode, dateWindow: plannedDateWindow) }
    }

    private func plannedRow(_ record: FinancePlannedItemRecord, model: FinanceModel, dateWindow: FinancePlannedDateWindow?) -> some View {
        let day = FinanceDay(key: record.dayKey)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                sheet = PlannedSheet(mode: .edit(record.id))
            } label: {
                let signedCents = record.direction == .income ? record.amountCents : -record.amountCents
                VStack(alignment: .leading, spacing: 4) {
                    FinanceEntryHeading(title: record.title, amount: FinanceText.amount(signedCents))
                    if let day {
                        WrappingTextLabel(text: FinanceText.fullDate(day, calendar: model.calendar),
                                          style: .subheadline, compact: true)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("financeForecast.edit.\(record.title)")
            Toggle("Mitrechnen", isOn: Binding(get: { record.isIncluded }, set: { model.store.setIncluded(record.id, $0) }))
                .accessibilityIdentifier("financeForecast.include.\(record.title)")
            if let day, let exclusion = dateWindow?.exclusion(for: day, isIncluded: record.isIncluded) {
                FinancePlannedDateNotice(exclusion: exclusion, calendar: model.calendar,
                                         identifier: "financeForecast.dateNotice.\(record.title)")
            }
        }
        .swipeActions {
            Button(role: .destructive) { model.store.deletePlannedItem(record.id, undo: environment.undo) } label: { Label("Löschen", systemImage: "trash") }
        }
        .contextMenu {
            Button("Als Vorlage verwenden", systemImage: "plus.square.on.square") {
                sheet = PlannedSheet(mode: .template(record.editDraft))
            }
        }
    }

    private func legend(margin: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let percent = (Decimal(margin) / 100).formatted(.percent)
            ChartLegendEntry(String(localized: "Gerechnet aus Posten"), mark: .line, style: .footnote)
            ChartLegendEntry(String(localized: "Spanne der Schätzung (±\(percent))"), mark: .band, style: .footnote)
            ChartLegendEntry(String(localized: "Einmalposten"), mark: .diamond, style: .footnote)
            ChartLegendEntry(String(localized: "Puffer"), mark: .dashedLine, style: .footnote)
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
                amount("Mitte (≈ geschätzt)", month.middle)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Spanne der Schätzung").font(.subheadline).foregroundStyle(.secondaryText)
                    let lower = FinanceText.forecastAmount(month.lower)
                    let upper = FinanceText.forecastAmount(month.upper)
                    WrappingTextLabel(text: String(localized: "\(lower) bis \(upper)"), digitWeight: .medium)
                }
                .accessibilityElement(children: .combine)
            } header: {
                Text(verbatim: FinanceText.monthName(month.month, calendar: calendar))
                    .accessibilityIdentifier("financeForecast.month.\(index + 1)")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    private func amount(_ label: LocalizedStringKey, _ amount: Money) -> some View {
        AdaptiveValueRow {
            Text(label).foregroundStyle(.secondaryText)
        } value: {
            WrappingTextLabel(text: FinanceText.forecastAmount(amount), compact: true, digitWeight: .regular)
        }
        .accessibilityElement(children: .combine)
    }
}
