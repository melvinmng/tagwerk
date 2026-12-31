import Foundation
import TagwerkCore
import TagwerkFinance

extension FinanceItemDirection {
    var forecastDirection: FinanceDirection {
        switch self {
        case .income: .income
        case .expense: .expense
        case .saving: .saving
        }
    }
}

extension FinanceRecurringRecord {
    var forecastItem: TagwerkFinance.RecurringItem? {
        guard let anchor = FinanceDay(key: anchorDayKey) else { return nil }
        return TagwerkFinance.RecurringItem(id: id, direction: direction.forecastDirection, amount: Money(cents: Int64(amountCents)),
                             intervalMonths: intervalMonths, anchor: anchor, end: endDayKey.flatMap(FinanceDay.init(key:)),
                             adjustBasisPointsPerYear: adjustBasisPointsPerYear, isPaused: isPaused)
    }

    var editDraft: FinanceRecurringDraft {
        FinanceRecurringDraft(title: title, direction: direction, amountCents: amountCents,
                              intervalMonths: intervalMonths, anchorDayKey: anchorDayKey, endDayKey: endDayKey,
                              adjustBasisPointsPerYear: adjustBasisPointsPerYear, category: category,
                              cancelByDayKey: cancelByDayKey, goalID: goalID, note: note)
    }
}

extension FinancePlannedItemRecord {
    var forecastItem: PlannedItem? {
        guard let day = FinanceDay(key: dayKey) else { return nil }
        return PlannedItem(id: id, direction: direction.forecastDirection, amount: Money(cents: Int64(amountCents)),
                           day: day, isIncluded: isIncluded)
    }

    var editDraft: FinancePlannedItemDraft {
        FinancePlannedItemDraft(title: title, direction: direction, amountCents: amountCents, dayKey: dayKey,
                                isIncluded: isIncluded, note: note)
    }
}

extension FinanceGoalRecord {
    var editDraft: FinanceGoalDraft {
        FinanceGoalDraft(title: title, targetCents: targetCents, targetDayKey: targetDayKey, savedCents: savedCents, accountID: accountID)
    }
}

struct FinanceForecastSnapshot {
    let input: ForecastInput
    let forecast: Forecast
    let freeUntilMonthEnd: FreeUntilMonthEnd

    init(input: ForecastInput) {
        self.input = input
        forecast = CashflowForecast.forecast(input)
        freeUntilMonthEnd = CashflowForecast.freeUntilMonthEnd(input)
    }

    var plannedDateWindow: FinancePlannedDateWindow? {
        guard let lastMonth = forecast.months.last?.month else { return nil }
        return FinancePlannedDateWindow(today: input.today, lastDay: lastMonth.lastDay)
    }
}

struct FinancePlannedDateWindow {
    enum Exclusion: Equatable {
        case assumedBooked
        case afterForecast(lastDay: FinanceDay)
    }

    let today: FinanceDay
    let lastDay: FinanceDay

    func exclusion(for day: FinanceDay, isIncluded: Bool) -> Exclusion? {
        guard isIncluded else { return nil }
        if day <= today { return .assumedBooked }
        if day > lastDay { return .afterForecast(lastDay: lastDay) }
        return nil
    }
}

struct FinanceRecurringGroup: Identifiable {
    let direction: FinanceItemDirection
    let records: [FinanceRecurringRecord]
    let monthlyTotal: Money

    var id: FinanceItemDirection { direction }

    static func monthlyEquivalent(_ records: [FinanceRecurringRecord], today: FinanceDay) -> Decimal {
        records.compactMap(\.forecastItem).reduce(0) { total, item in
            guard !item.isPaused, item.end.map({ $0 >= today }) ?? true else { return total }
            return total + FinanceRecurrence.monthlyEquivalent(of: item, on: today)
        }
    }
}

struct FinanceTrackedGoal {
    let saved: Money
    let remaining: Money
    let assignedPerMonth: Money
    let status: SavingsGoalStatus

    let progress: Decimal

    var requiredMonthlyRate: Money? {
        !status.isReached && status.remainingMonths > 0 ? status.requiredPerMonth : nil
    }
}

extension FinanceModel {
    var forecastDay: FinanceDay {
        let day = store.today
        return FinanceDay(year: day.year, month: day.month, day: day.day)
    }

    var forecastSnapshot: FinanceForecastSnapshot? {
        let key = ForecastKey(overview: overviewKey, variable: settings.financeVariableSpendingCents,
                              margin: settings.financeVariableMarginPercent, buffer: settings.financeBufferCents)
        return forecastCache.value(for: key, cacheable: !lock.isConcealed) {
            let balances = accountLines.filter(\.countsAsLiquid).compactMap(\.balanceCents)
            guard !balances.isEmpty else { return nil }
            let start = balances.reduce(Decimal.zero) { $0 + Decimal($1) / 100 }
            return FinanceForecastSnapshot(input: ForecastInput(
                today: forecastDay,
                liquidStart: Money(rounding: start),
                recurring: store.recurring().compactMap(\.forecastItem),
                planned: store.plannedItems().compactMap(\.forecastItem),
                variablePerMonth: Money(cents: Int64(max(0, key.variable))),
                marginPercent: min(max(key.margin, 5), 50),
                buffer: Money(cents: Int64(max(0, key.buffer)))
            ))
        }
    }

    func plannedItems(in forecast: Forecast?) -> [FinancePlannedItemRecord] {
        let records = store.plannedItems()
        guard let forecast else { return records }
        let countedIDs = Set(forecast.months.flatMap(\.plannedItemIDs))
        return records.filter { countedIDs.contains($0.id) }
    }

    var recurringGroups: [FinanceRecurringGroup] {
        let records = store.recurring()
        let today = forecastDay
        return FinanceItemDirection.allCases.map { direction in
            let members = records.filter { $0.direction == direction }
            let monthlyTotal = FinanceRecurringGroup.monthlyEquivalent(members, today: today)
            return FinanceRecurringGroup(direction: direction, records: members, monthlyTotal: Money(rounding: monthlyTotal))
        }
    }

    enum GoalSource: Equatable {
        case manual
        case account(name: String, balanceDay: PlanDay?, archived: Bool)
        case unavailable
    }

    func goalSource(_ goal: FinanceGoalRecord) -> GoalSource {
        guard let id = goal.accountID else { return .manual }
        if let account = accountLines.first(where: { $0.id == id }) {
            return .account(name: account.name, balanceDay: account.balanceDay, archived: false)
        }
        if let account = archivedAccountLines.first(where: { $0.id == id }) {
            return .account(name: account.name, balanceDay: account.balanceDay, archived: true)
        }
        return .unavailable
    }

    func trackedGoal(_ goal: FinanceGoalRecord) -> FinanceTrackedGoal? {
        trackedGoal(goal.editDraft, recordID: goal.id)
    }

    func trackedGoal(_ goal: FinanceGoalDraft, recordID: UUID?) -> FinanceTrackedGoal? {
        guard let targetDay = FinanceDay(key: goal.targetDayKey), goal.targetCents > 0 else { return nil }
        let savedCents: Int
        if let accountID = goal.accountID {
            savedCents = max(0, store.latestBalance(of: accountID)?.amountCents ?? 0)
        } else {
            savedCents = max(0, goal.savedCents)
        }
        let saved = Money(cents: Int64(savedCents))
        let target = Money(cents: Int64(goal.targetCents))
        let today = forecastDay
        let assignedPerMonth = recordID.map { id in
            let assigned = store.recurring().filter { $0.direction == .saving && $0.goalID == id }
            return FinanceRecurringGroup.monthlyEquivalent(assigned, today: today)
        } ?? Decimal.zero
        let status = SavingsGoal.status(target: target, saved: saved, today: today, targetDay: targetDay, assignedPerMonth: assignedPerMonth)
        return FinanceTrackedGoal(saved: saved, remaining: max(.zero, target - saved),
                                  assignedPerMonth: Money(rounding: assignedPerMonth), status: status,
                                  progress: min(1, saved.amount / target.amount))
    }

    /// The latest complete day and the closest earlier complete day that is at least 21 days away.
    var variableSpendingSuggestion: Money? {
        let accounts = liquidAccounts
        guard !accounts.isEmpty else { return nil }
        var totalsByDay: [FinanceDay: (cents: Decimal, accountCount: Int)] = [:]
        let today = forecastDay
        for account in accounts {
            var countedDays = Set<FinanceDay>()
            for balance in store.balances(of: account.id) {
                guard let day = FinanceDay(key: balance.dayKey), day <= today, countedDays.insert(day).inserted else { continue }
                let previous = totalsByDay[day, default: (0, 0)]
                totalsByDay[day] = (previous.cents + Decimal(balance.amountCents), previous.accountCount + 1)
            }
        }
        let completeDays = totalsByDay.filter { $0.value.accountCount == accounts.count }.keys.sorted(by: >)
        guard let end = completeDays.first, let start = completeDays.dropFirst().first(where: {
            $0.days(to: end) >= VariableSpendingEstimate.minimumDays
        }), let first = totalsByDay[start], let last = totalsByDay[end] else { return nil }
        return VariableSpendingEstimate.perMonth(liquidAt: Money(rounding: first.cents / 100), on: start,
                                                 liquidAt: Money(rounding: last.cents / 100), on: end,
                                                 recurring: store.recurring().compactMap(\.forecastItem),
                                                 planned: store.plannedItems().compactMap(\.forecastItem))
    }

    func adoptVariableSpendingSuggestion() {
        guard let suggestion = variableSpendingSuggestion, let cents = Int(exactly: suggestion.cents) else { return }
        settings.financeVariableSpendingCents = cents
    }

    private var liquidAccounts: [FinanceAccountRecord] { store.accounts().filter(\.countsAsLiquid) }

    func monthlyAmount(for record: FinanceRecurringRecord) -> Money {
        Money(rounding: FinanceRecurringGroup.monthlyEquivalent([record], today: forecastDay))
    }
}
