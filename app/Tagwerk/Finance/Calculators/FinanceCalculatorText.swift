import Foundation
import TagwerkFinance

extension FinanceCalculationKind {
    var title: String {
        switch self {
        case .savingsPlan: String(localized: "Sparplan")
        case .savingsGoal: String(localized: "Sparziel")
        case .loan: String(localized: "Darlehen")
        case .investment: String(localized: "Investition")
        case .purchasingPower: String(localized: "Kaufkraft")
        }
    }

    var symbol: String {
        switch self {
        case .savingsPlan: "chart.line.uptrend.xyaxis"
        case .savingsGoal: "target"
        case .loan: "building.columns"
        case .investment: "chart.bar.xaxis"
        case .purchasingPower: "cart"
        }
    }
}

extension FinanceCalculatorField {
    var title: String {
        switch self {
        case .start: String(localized: "Startkapital")
        case .monthlyRate: String(localized: "Monatsrate")
        case .target: String(localized: "Zielbetrag")
        case .principal: String(localized: "Darlehensbetrag")
        case .purchase: String(localized: "Anschaffung")
        case .surplus: String(localized: "Jahresüberschuss")
        case .residual: String(localized: "Restwert")
        case .amount: String(localized: "Betrag")
        case .years: String(localized: "Laufzeit in Jahren")
        case .months: String(localized: "Laufzeit in Monaten")
        case .horizon: String(localized: "Zinsbindung in Monaten")
        case .extraAmount: String(localized: "Sondertilgung je Jahr")
        case .extraMonth: String(localized: "Monat der Sondertilgung")
        case .yearlyReturn: String(localized: "Rendite je Jahr")
        case .yearlyCosts: String(localized: "Laufende Kosten je Jahr")
        case .yearlyIncrease: String(localized: "Erhöhung der Rate je Jahr")
        case .inflation: String(localized: "Inflation je Jahr")
        case .yearlyRate: String(localized: "Sollzins je Jahr")
        case .initialRepayment: String(localized: "Anfängliche Tilgung")
        case .discountRate: String(localized: "Kalkulationszins")
        }
    }
}

extension FinanceText {
    static func ratePercent(_ fraction: Decimal) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0...3)))
    }

    static func duration(_ months: Int) -> String {
        let years = months / 12
        let remainingMonths = months % 12
        return years == 0 ? String(localized: "\(remainingMonths) Mon.") : String(localized: "\(years) J. \(remainingMonths) Mon.")
    }

    static func calculatorIssue(_ issue: FinanceCalculatorInputIssue, kind: FinanceCalculationKind) -> String {
        switch issue {
        case .annualPayment(let year):
            return String(localized: "Jahr \(year): Gib einen Betrag zwischen −100 Mio. € und 100 Mio. € ein.")
        case .field(let field, .amountOutOfRange):
            switch field {
            case .start, .monthlyRate, .residual, .extraAmount:
                return String(localized: "\(field.title): Gib einen Betrag zwischen 0 € und 100 Mio. € ein.")
            case .surplus:
                return String(localized: "\(field.title): Gib einen Betrag zwischen −100 Mio. € und 100 Mio. € ein.")
            default:
                return String(localized: "\(field.title): Gib einen Betrag zwischen 0,01 € und 100 Mio. € ein.")
            }
        case .field(let field, .termOutOfRange):
            let limit = switch field {
            case .extraMonth: 12
            case .years: kind == .investment ? 40 : 50
            default: 600
            }
            return String(localized: "\(field.title): Gib eine ganze Zahl zwischen 1 und \(limit) ein.")
        case .field(let field, .rateOutOfRange):
            if field == .yearlyCosts || field == .initialRepayment {
                return String(localized: "\(field.title): Gib einen Prozentsatz zwischen 0 % und 30 % ein.")
            }
            return String(localized: "\(field.title): Gib einen Prozentsatz zwischen −10 % und 30 % ein.")
        default:
            return String(localized: "Prüfe die Beträge, Prozentsätze und die Laufzeit.")
        }
    }

    static func calculatorMoney(_ value: Money) -> String { amount(Int(value.cents)) }
}

struct FinanceLoanYear: Identifiable {
    let year: Int
    let months: [LoanRow]

    var id: Int { year }
    var interest: Money { months.reduce(.zero) { $0 + $1.interest } }
    var principal: Money { months.reduce(.zero) { $0 + $1.principal + $1.extra } }

    static func grouped(_ rows: [LoanRow]) -> [Self] {
        let groups = Dictionary(grouping: rows) { ($0.month - 1) / 12 + 1 }
        return groups.keys.sorted().map { year in
            FinanceLoanYear(year: year, months: groups[year, default: []].sorted { $0.month < $1.month })
        }
    }
}
