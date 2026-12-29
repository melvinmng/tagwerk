import SwiftUI
import TagwerkFinance

struct FinanceForecastOverviewHead: View {
    let model: FinanceModel
    let snapshot: FinanceForecastSnapshot
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let free = snapshot.freeUntilMonthEnd
        let upcoming = upcomingIncome()
        VStack(alignment: .leading, spacing: 8) {
            Text("Frei bis Monatsende").font(.subheadline).foregroundStyle(.secondaryText)
            FinanceHeadlineAmount(cents: Int(free.free.cents), identifier: "financeForecast.freeUntilMonthEnd")
            VStack(alignment: .leading, spacing: 4) {
                breakdown("Abzug für fällige Posten", value: FinanceText.forecastAmount(free.due))
                breakdown("Puffer", value: FinanceText.forecastAmount(free.buffer))
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            if !upcoming.isEmpty {
                Text("Erwartete Einnahmen")
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, 4)
                ForEach(upcoming.indices, id: \.self) { index in
                    let entry = upcoming[index]
                    VStack(alignment: .leading, spacing: 2) {
                        AdaptiveValueRow {
                            WrappingTextLabel(text: entry.title, style: .subheadline, bold: true)
                        } value: {
                            WrappingTextLabel(text: entry.amount, style: .subheadline, compact: true, digitWeight: .medium)
                        }
                        WrappingTextLabel(text: entry.date, style: .footnote, color: UIColor(Color.secondaryText))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let last = snapshot.forecast.months.last {
                let stack = typeSize >= .xxLarge
                let layout = stack ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    WrappingTextLabel(text: String(localized: "Schätzung in 12 Monaten: \(FinanceText.forecastAmount(last.middle, estimate: true))"),
                                      style: .subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    FinanceForecastSparkline(forecast: snapshot.forecast)
                        .frame(width: stack ? nil : 96)
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 4)
    }

    private func breakdown(_ title: LocalizedStringResource, value: String) -> some View {
        AdaptiveValueRow {
            WrappingTextLabel(text: String(localized: title), style: .subheadline, color: UIColor(Color.secondaryText))
        } value: {
            WrappingTextLabel(text: value, style: .subheadline, compact: true, digitWeight: .regular)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func upcomingIncome() -> [(title: String, amount: String, date: String)] {
        let names = model.store.recurring().reduce(into: [UUID: String]()) { $0[$1.id] = $1.title }
        let plannedNames = model.store.plannedItems().reduce(into: [UUID: String]()) { $0[$1.id] = $1.title }
        return snapshot.freeUntilMonthEnd.expectedIncome.map { entry in
            let title = names[entry.itemID] ?? plannedNames[entry.itemID] ?? String(localized: "Einnahme")
            let amount = FinanceText.forecastAmount(entry.amount)
            let date = FinanceText.fullDate(entry.day, calendar: model.calendar)
            return (title, amount, date)
        }
    }
}

struct FinanceGoalOverview {
    enum Detail: Equatable {
        case reached
        case due
        case monthly(Int64)
    }

    let title: String
    let detail: Detail

    @MainActor static func select(from goals: [FinanceGoalRecord], model: FinanceModel) -> FinanceGoalOverview? {
        let selected = goals.first { goal in
            guard let tracked = model.trackedGoal(goal) else { return false }
            return !tracked.status.isReached
        } ?? goals.first
        guard let goal = selected, let tracked = model.trackedGoal(goal) else { return nil }
        let detail: Detail
        if tracked.status.isReached {
            detail = .reached
        } else if tracked.status.isDue {
            detail = .due
        } else {
            detail = .monthly(tracked.status.requiredPerMonth.cents)
        }
        return FinanceGoalOverview(title: goal.title, detail: detail)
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
                if let goal = FinanceGoalOverview.select(from: model.store.goals(), model: model) {
                    switch goal.detail {
                    case .reached:
                        Text("\(goal.title): \(String(localized: "Erreicht"))")
                    case .due:
                        Text("\(goal.title): \(String(localized: "Fällig"))")
                    case .monthly(let cents):
                        Text("\(goal.title): \(FinanceText.forecastAmount(Money(cents: cents))) je Monat nötig")
                    }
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
