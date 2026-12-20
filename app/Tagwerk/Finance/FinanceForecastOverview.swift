import SwiftUI
import TagwerkFinance

struct FinanceForecastOverviewHead: View {
    let model: FinanceModel
    let snapshot: FinanceForecastSnapshot

    var body: some View {
        let free = snapshot.freeUntilMonthEnd
        let upcoming = upcomingIncome()
        VStack(alignment: .leading, spacing: 8) {
            Text("Frei bis Monatsende").font(.subheadline).foregroundStyle(.secondaryText)
            Text(verbatim: FinanceText.forecastAmount(free.free))
                .font(.largeTitle.bold().monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(FinanceText.spokenAmount(Int(free.free.cents)))
                .accessibilityIdentifier("financeForecast.freeUntilMonthEnd")
            Text("nach fälligen Posten (\(FinanceText.forecastAmount(free.due))) und Puffer (\(FinanceText.forecastAmount(free.buffer)))")
                .font(.footnote).foregroundStyle(.secondaryText)
            if !upcoming.isEmpty {
                Text("Noch erwartet: \(upcoming)")
                    .font(.footnote).foregroundStyle(.secondaryText)
            }
            if let last = snapshot.forecast.months.last {
                Text("In 12 Monaten etwa \(FinanceText.forecastAmount(last.middle, estimate: true)) ≈ geschätzt")
                    .font(.subheadline)
                FinanceForecastSparkline(forecast: snapshot.forecast)
            }
        }
        .padding(.vertical, 4)
    }

    private func upcomingIncome() -> String {
        let names = model.store.recurring().reduce(into: [UUID: String]()) { $0[$1.id] = $1.title }
        let plannedNames = model.store.plannedItems().reduce(into: [UUID: String]()) { $0[$1.id] = $1.title }
        return snapshot.freeUntilMonthEnd.expectedIncome.map { entry in
            let title = names[entry.itemID] ?? plannedNames[entry.itemID] ?? String(localized: "Einnahme")
            let amount = FinanceText.forecastAmount(entry.amount)
            let date = FinanceText.fullDate(entry.day, calendar: model.calendar)
            return String(localized: "\(title) \(amount) am \(date)")
        }.joined(separator: " · ")
    }
}

struct FinanceForecastOverviewLinks: View {
    @Environment(AppEnvironment.self) private var environment
    let snapshot: FinanceForecastSnapshot?

    var body: some View {
        let model = environment.finance
        let recurring = model.store.recurring()
        let fixedCosts = model.recurringGroups.first { $0.direction == .expense }?.monthlyTotal ?? .zero
        Section {
            link("Wiederkehrend", icon: "repeat", page: .recurring, key: "recurring") {
                if recurring.count == 1 {
                    Text("1 Posten · \(FinanceText.forecastAmount(fixedCosts)) Fixkosten je Monat")
                } else {
                    Text("\(recurring.count) Posten · \(FinanceText.forecastAmount(fixedCosts)) Fixkosten je Monat")
                }
            }
            link("Prognose", icon: "chart.xyaxis.line", page: .forecast, key: "forecast") {
                if let snapshot {
                    Text(verbatim: FinanceText.forecastStatus(snapshot.forecast, calendar: model.calendar))
                } else {
                    Text("Noch kein liquider Kontostand")
                }
            }
            link("Sparziele", icon: "target", page: .goals, key: "goals") {
                if let goal = model.store.goals().first, let tracked = model.trackedGoal(goal) {
                    Text("\(goal.title): \(FinanceText.forecastAmount(tracked.status.requiredPerMonth)) je Monat nötig")
                }
            }
        }
    }

    private func link<Detail: View>(_ title: LocalizedStringKey, icon: String, page: FinancePage, key: String,
                                    @ViewBuilder detail: () -> Detail) -> some View {
        Button {
            environment.pluginPath.append(.finance(page))
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    detail().font(.footnote).foregroundStyle(.secondaryText)
                }
            } icon: { Image(systemName: icon) }
        }
        .accessibilityIdentifier("finance.\(key)")
    }
}
