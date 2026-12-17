import SwiftUI
import TagwerkFinance

struct FinanceFormulaSection: View {
    let parameters: FinanceCalculatorParameters

    var body: some View {
        DisclosureGroup("So wird gerechnet") {
            explanation
                .font(.footnote)
                .foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("financeCalculator.formula")
    }

    private var explanation: Text {
        switch parameters {
        case .savingsPlan(let input, _):
            let start = euros(input.start)
            let monthly = euros(input.monthlyRate)
            let growth = FinanceText.ratePercent(input.yearlyReturn)
            let costs = FinanceText.ratePercent(input.yearlyCosts)
            let months = input.years * 12
            return Text("Auf \(start) Startkapital und \(monthly) Monatsrate wirken \(growth) Rendite und \(costs) Kosten pro Jahr über \(months) Monate. Der jährliche Wachstumsfaktor ist (1 + Rendite) × (1 − Kosten). Je nach Zahlungszeitpunkt wächst jede Rate ab Monatsanfang oder Monatsende. Kaufkraft = Endwert ÷ (1 + Inflation) hoch Laufzeit.")
        case .savingsGoal(let input):
            let target = euros(input.targetAmount)
            let start = euros(input.start)
            let growth = FinanceText.ratePercent(input.yearlyReturn)
            let costs = FinanceText.ratePercent(input.yearlyCosts)
            return Text("Ziel \(target), Startkapital \(start), Rendite \(growth), Kosten \(costs) je Jahr. Tagwerk verzinst Startkapital und Monatsraten nach Kosten. Es löst nach der Rate oder nach der Zahl voller Monate bis zum Ziel auf.")
        case .loan(let input):
            let principal = euros(input.principal)
            let yearly = FinanceText.ratePercent(input.yearlyRate)
            return Text("Bei \(principal) Darlehen und \(yearly) Sollzins je Jahr gilt: Monatszins = Sollzins ÷ 12. Zinsen = Restschuld × Monatszins. Tilgung = Rate − Zinsen. Sondertilgung senkt die Restschuld zusätzlich. Tagwerk rundet den Monatszins auf Cent und passt die letzte Rate an.")
        case .investment(let input):
            let purchase = euros(input.purchase)
            let discount = FinanceText.ratePercent(input.discountRate)
            let years = input.years
            return Text("Kapitalwert = Summe der auf heute abgezinsten Zahlungen. Bei \(purchase) Anschaffung wird jede Zahlung über \(years) Jahre durch (1 + \(discount)) hoch Zahlungsjahr geteilt. Der interne Zinsfuß setzt den Kapitalwert auf null. Die Amortisation misst, wann die Summe erstmals null erreicht.")
        case .purchasingPower(let input):
            let amount = euros(input.amount)
            let inflation = FinanceText.ratePercent(input.inflation)
            return Text("Kaufkraft = \(amount) ÷ (1 + \(inflation)) hoch \(input.years). Für den nötigen künftigen Betrag multipliziert Tagwerk mit demselben Faktor.")
        }
    }

    private func euros(_ amount: Decimal) -> String { FinanceText.calculatorMoney(Money(rounding: amount)) }
}
