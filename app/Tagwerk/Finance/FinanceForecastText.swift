import Foundation
import TagwerkCore
import TagwerkFinance

extension FinanceItemDirection {
    var forecastTitle: String {
        switch self {
        case .income: String(localized: "Einnahmen")
        case .expense: String(localized: "Fixkosten")
        case .saving: String(localized: "Sparen")
        }
    }

    var symbol: String {
        switch self {
        case .income: "arrow.down.circle"
        case .expense: "arrow.up.circle"
        case .saving: "banknote"
        }
    }
}

extension FinanceCategory {
    var title: String {
        switch self {
        case .housing: String(localized: "Wohnen")
        case .mobility: String(localized: "Mobilität")
        case .insurance: String(localized: "Versicherung")
        case .subscription: String(localized: "Abonnement")
        case .income: String(localized: "Einnahmen")
        case .saving: String(localized: "Sparen")
        case .other: String(localized: "Sonstiges")
        }
    }
}

extension FinanceRecurringRecord {
    func endDay(before day: FinanceDay) -> FinanceDay? {
        guard let end = endDayKey.flatMap(FinanceDay.init(key:)), end < day else { return nil }
        return end
    }
}

extension FinanceText {
    static func forecastAmount(_ value: Money, estimate: Bool = false) -> String {
        amount(Int(value.cents), wholeEuros: estimate)
    }

    static func monthName(_ month: FinanceMonth, calendar: Calendar, abbreviated: Bool = false) -> String {
        let start = PlanDay(year: month.year, month: month.month, day: 1).startDate(in: calendar)
        if abbreviated { return start.formatted(.dateTime.month(.abbreviated)) }
        return start.formatted(.dateTime.month(.wide).year())
    }

    static func fullDate(_ day: FinanceDay, calendar: Calendar) -> String {
        let start = PlanDay(year: day.year, month: day.month, day: day.day).startDate(in: calendar)
        return start.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).day().month(.wide).year())
    }

    static func goalSource(_ source: FinanceModel.GoalSource, calendar: Calendar) -> String {
        switch source {
        case .manual:
            return String(localized: "Manuell erfasst")
        case .unavailable:
            return String(localized: "Verknüpftes Konto nicht verfügbar")
        case .account(let name, let balanceDay, let archived):
            let account = archived ? String(localized: "\(name) · archiviert") : name
            guard let balanceDay else {
                return account + " · " + String(localized: "Noch kein Stand")
            }
            let day = FinanceDay(year: balanceDay.year, month: balanceDay.month, day: balanceDay.day)
            return account + " · " + String(localized: "Stand vom \(fullDate(day, calendar: calendar))")
        }
    }

    static func plannedDateNotice(_ exclusion: FinancePlannedDateWindow.Exclusion, calendar: Calendar) -> String {
        switch exclusion {
        case .assumedBooked:
            String(localized: "Die Prognose nimmt an, dass dieser Posten bereits gebucht ist, weil sein Datum heute oder früher liegt.")
        case .afterForecast(let lastDay):
            String(localized: "Die Prognose reicht bis \(fullDate(lastDay, calendar: calendar)). Dieser Posten liegt danach.")
        }
    }

    static func forecastStatus(_ forecast: Forecast, calendar: Calendar) -> String {
        guard let warning = forecast.warningMonth else { return String(localized: "Puffer hält in allen 12 Monaten.") }
        return String(localized: "Im \(monthName(warning, calendar: calendar)) kann der Puffer unterschritten werden (≈ geschätzt).")
    }

    static func forecastSummary(_ snapshot: FinanceForecastSnapshot, calendar: Calendar) -> String {
        let start = forecastAmount(snapshot.input.liquidStart)
        let status = forecastStatus(snapshot.forecast, calendar: calendar)
        guard let last = snapshot.forecast.months.last,
              let lowest = snapshot.forecast.months.min(by: { $0.middle < $1.middle }) else { return status }
        let end = forecastAmount(last.middle, estimate: true)
        let low = forecastAmount(lowest.middle, estimate: true)
        let month = monthName(lowest.month, calendar: calendar)
        return String(localized: "Start \(start). Ende etwa \(end). Tiefster Monat \(month) mit etwa \(low). \(status)")
    }

    static func recurringMonthlyLine(_ monthly: Money, for record: FinanceRecurringRecord, today: FinanceDay) -> String? {
        guard !record.isPaused, record.endDay(before: today) == nil, monthly.cents != Int64(record.amountCents) else { return nil }
        return String(localized: "Ø \(forecastAmount(monthly)) je Monat")
    }

    static func rhythmLine(_ record: FinanceRecurringRecord, today: FinanceDay, calendar: Calendar) -> String {
        if let end = record.endDay(before: today) {
            return String(localized: "Beendet am \(fullDate(end, calendar: calendar))")
        }
        guard let item = record.forecastItem else { return String(localized: "Fälligkeit fehlt") }
        var pieces: [String] = []
        if item.intervalMonths == 1 {
            pieces.append(String(localized: "monatlich am \(item.anchor.day)."))
        } else {
            pieces.append(String(localized: "alle \(item.intervalMonths) Monate"))
        }
        if item.isPaused {
            pieces.append(String(localized: "pausiert"))
        } else if let next = FinanceRecurrence.next(of: item, after: today) {
            let day = PlanDay(year: next.day.year, month: next.day.month, day: next.day.day)
            let date = day.startDate(in: calendar)
                .formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated).year())
            pieces.append(String(localized: "fällig \(date)"))
        }
        if item.end == today {
            pieces.append(String(localized: "Endet heute"))
        }
        if let adjustment = item.adjustBasisPointsPerYear, adjustment != 0 {
            let formatted = (Decimal(adjustment) / 10_000).formatted(.percent.precision(.fractionLength(0...2)))
            let rate = adjustment > 0 ? "+" + formatted : formatted
            pieces.append(String(localized: "\(rate) je Jahr"))
        }
        if let cancelBy = record.cancelByDayKey.flatMap(FinanceDay.init(key:)) {
            pieces.append(String(localized: "kündbar bis \(fullDate(cancelBy, calendar: calendar))"))
        }
        return pieces.joined(separator: " · ")
    }
}
