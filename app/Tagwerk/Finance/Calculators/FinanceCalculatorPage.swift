import SwiftUI
import TagwerkFinance

struct FinanceCalculatorPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var draft: FinanceCalculatorDraft
    @State private var showsSave = false
    @State private var showsSaveError = false
    @State private var savedTitle = ""
    @State private var loaded = false
    @State private var showsUnreadableNotice = false

    let kind: FinanceCalculationKind
    let saved: UUID?

    init(kind: FinanceCalculationKind, saved: UUID?) {
        self.kind = kind
        self.saved = saved
        _draft = State(initialValue: FinanceCalculatorDraft(kind: kind))
    }

    private var evaluation: Result<FinanceCalculatorParameters, FinanceCalculatorInputIssue> {
        do { return .success(try draft.parameters()) }
        catch { return .failure(error) }
    }

    var body: some View {
        let current = evaluation
        Form {
            if showsUnreadableNotice {
                Label("Diese gespeicherte Rechnung kann nicht geladen werden. Die Felder wurden neu geöffnet.",
                      systemImage: "exclamationmark.triangle")
            }
            Section { inputFields } header: { Text("Annahmen").foregroundStyle(Color.primary) }
            Section { results(current) } header: { Text("Ergebnis").foregroundStyle(Color.primary) }
            if case .success(let parameters) = current {
                Section { FinanceFormulaSection(parameters: parameters) }
            }
            Section {
                WrappingTextLabel(text: String(localized: "Rechenbeispiel zu deinen Annahmen, keine Anlage-, Steuer- oder Rechtsberatung."),
                                  style: .footnote)
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            if case .success = current {
                ToolbarItem(placement: .primaryAction) {
                    Button("Sichern") { showsSave = true }
                        .accessibilityIdentifier("financeCalculator.save")
                }
            }
        }
        .alert("Rechnung sichern", isPresented: $showsSave) {
            TextField("Titel", text: $savedTitle)
            Button("Abbrechen", role: .cancel) {}
            Button("Sichern") { save() }
                .disabled(savedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("Die Rechnung konnte nicht gesichert werden.", isPresented: $showsSaveError) {
            Button("OK", role: .cancel) {}
        }
        .onAppear(perform: load)
    }

    @ViewBuilder private var inputFields: some View {
        switch kind {
        case .savingsPlan:
            money(.start)
            money(.monthlyRate)
            integer(.years)
            percent(.yearlyReturn)
            Picker("Zahlungszeitpunkt", selection: $draft.timing) {
                Text("Monatsende").tag(PaymentTiming.endOfMonth)
                Text("Monatsanfang").tag(PaymentTiming.startOfMonth)
            }
            .accessibilityIdentifier("financeCalculator.timing")
            percent(.yearlyIncrease)
            percent(.yearlyCosts, allowsNegative: false)
            percent(.inflation)
            Toggle("Steuer beim Verkauf am Ende abziehen", isOn: $draft.deductTax)
                .accessibilityIdentifier("financeCalculator.deductTax")
        case .savingsGoal:
            Picker("Gesucht", selection: $draft.seeksGoalDuration) {
                Text("Rate gesucht").tag(false)
                Text("Dauer gesucht").tag(true)
            }
            money(.target)
            money(.start)
            if draft.seeksGoalDuration { money(.monthlyRate) } else { integer(.months) }
            percent(.yearlyReturn)
            percent(.yearlyCosts, allowsNegative: false)
        case .loan:
            money(.principal)
            percent(.yearlyRate)
            Picker("Berechnungsart", selection: $draft.usesInitialRepayment) {
                Text("Laufzeit").tag(false)
                Text("Anfängliche Tilgung").tag(true)
            }
            if draft.usesInitialRepayment { percent(.initialRepayment, allowsNegative: false) } else { integer(.months) }
            integer(.horizon)
            money(.extraAmount)
            if (MoneyField.cents(from: draft.fields[.extraAmount, default: ""], allowsNegative: false) ?? 0) > 0 {
                integer(.extraMonth)
            }
        case .investment:
            money(.purchase)
            money(.surplus, allowsNegative: true)
            integer(.years)
            money(.residual)
            percent(.discountRate)
            Toggle("Je Jahr eintragen", isOn: $draft.usesAnnualPayments)
            if draft.usesAnnualPayments, let years = Int(draft.fields[.years, default: ""]), (1...40).contains(years) {
                CashFlowSeriesEditor(years: years, annualPayments: $draft.annualPayments)
            }
        case .purchasingPower:
            money(.amount)
            percent(.inflation)
            integer(.years)
        }
    }

    @ViewBuilder private func results(_ result: Result<FinanceCalculatorParameters, FinanceCalculatorInputIssue>) -> some View {
        switch result {
        case .failure(let issue):
            WrappingTextLabel(text: FinanceText.calculatorIssue(issue, kind: kind), identifier: "financeCalculator.inputIssue")
        case .success(let parameters):
            if let calculated = try? parameters.calculate() {
                resultValues(calculated, parameters: parameters)
            } else {
                Text("Prüfe die Beträge, Prozentsätze und die Laufzeit.")
            }
        }
    }

    @ViewBuilder private func resultValues(_ result: FinanceCalculatorResult, parameters: FinanceCalculatorParameters) -> some View {
        switch result {
        case .savingsPlan(let result):
            FinanceResultAmount("Endwert", value: result.futureValue, key: "futureValue")
            FinanceResultAmount("Einzahlungen", value: result.deposits, key: "deposits")
            FinanceResultAmount("Ertrag", value: result.gain, key: "gain")
            FinanceResultAmount("Kaufkraft von heute", value: result.realFutureValue, key: "realValue")
            LabeledContent("Reale Rendite", value: FinanceText.ratePercent(result.realReturn))
            if case .savingsPlan(_, true) = parameters {
                FinanceSavingsTaxResult(result: result)
            }
        case .requiredRate(.reachedWithoutRates), .requiredMonths(.some(0)):
            Text("Ziel ohne weitere Raten erreicht.")
        case .requiredRate(.rate(let rate)):
            FinanceResultAmount("Nötige Monatsrate", value: rate, key: "requiredRate")
        case .requiredMonths(.some(let months)):
            LabeledContent("Nötige Dauer", value: FinanceText.duration(months))
        case .requiredMonths(.none):
            Text("Das Ziel wird mit diesen Annahmen innerhalb von 600 Monaten nicht erreicht.")
        case .loan(let result):
            loanResults(result, parameters: parameters)
        case .investment(let result):
            investmentResults(result, parameters: parameters)
        case .purchasingPower(let value, let needed):
            FinanceResultAmount("Kaufkraft in heutigen Euro", value: value, key: "purchasingPower")
            FinanceResultAmount("Nötiger Betrag in der Zukunft", value: needed, key: "neededAmount")
        }
    }

    @ViewBuilder private func loanResults(_ result: LoanResult, parameters: FinanceCalculatorParameters) -> some View {
        FinanceResultAmount("Monatsrate", value: result.monthlyPayment, key: "loanRate")
        FinanceResultAmount("Zinsen insgesamt", value: result.totalInterest, key: "loanInterest")
        if let balance = result.balanceAtHorizon, let interest = result.interestUntilHorizon, case .loan(let input) = parameters {
            FinanceResultAmount("Restschuld nach der Zinsbindung", value: balance, key: "loanBalance")
            FinanceResultAmount("Zinsen bis dahin", value: interest, key: "loanHorizonInterest")
            FinanceResultAmount("Getilgt bis dahin", value: Money(rounding: input.principal) - balance, key: "loanRepaid")
        }
        if result.neverPaidOff {
            Text("Die Rate deckt die Zinsen nicht. Das Darlehen wird nie getilgt.")
        } else if let months = result.monthsToPayOff {
            Text("Schuldenfrei bei gleichem Zins nach \(FinanceText.duration(months)).")
        } else {
            Text("Bei gleichem Zins bleibt nach 600 Monaten eine Restschuld.")
        }
        if !result.rows.isEmpty {
            DisclosureGroup("Tilgungsplan") {
                ForEach(result.rows.prefix(12), id: \.month) { FinanceLoanMonthRow(row: $0) }
                Button("Alle Monate") {
                    environment.pluginPath.append(.finance(.loanSchedule(result.rows)))
                }
                .accessibilityIdentifier("financeCalculator.loanSchedule")
            }
        }
    }

    @ViewBuilder private func investmentResults(_ result: InvestmentResult, parameters: FinanceCalculatorParameters) -> some View {
        FinanceResultAmount("Kapitalwert", value: result.netPresentValue, key: "netPresentValue")
        if case .investment(let input) = parameters {
            let alternative = FinanceText.ratePercent(input.discountRate)
            if result.netPresentValue > .zero {
                Text("Besser als die Alternative mit \(alternative).")
            } else if result.netPresentValue < .zero {
                Text("Schlechter als die Alternative mit \(alternative).")
            } else {
                Text("Gleichwertig mit der Alternative mit \(alternative).")
            }
            if let rate = result.internalRate {
                LabeledContent("Interner Zinsfuß", value: FinanceText.ratePercent(rate))
            } else {
                let signs = input.input.cashFlows.filter { $0 != 0 }.map { $0 > 0 }
                let changes = zip(signs, signs.dropFirst()).filter { $0.0 != $0.1 }.count
                if changes > 1 {
                    Text("Interner Zinsfuß nicht eindeutig (mehrere Vorzeichenwechsel).")
                } else {
                    Text("Kein interner Zinsfuß im berechneten Bereich.")
                }
            }
        }
        payback("Statische Amortisation", years: result.paybackYears)
        payback("Dynamische Amortisation", years: result.discountedPaybackYears)
    }

    private func payback(_ label: LocalizedStringKey, years: Decimal?) -> some View {
        LabeledContent {
            if let years {
                Text("\(years.formatted(.number.precision(.fractionLength(2)))) Jahre")
            } else {
                Text("In der Laufzeit nicht erreicht.")
            }
        } label: { Text(label) }
    }

    private func money(_ field: FinanceCalculatorField, allowsNegative: Bool = false) -> some View {
        MoneyField(title: Text(verbatim: field.title), text: binding(field), allowsNegative: allowsNegative,
                   identifier: "financeCalculator.field.\(field.rawValue)")
    }

    private func percent(_ field: FinanceCalculatorField, allowsNegative: Bool = true) -> some View {
        PercentField(title: Text(verbatim: field.title), text: binding(field), identifier: "financeCalculator.field.\(field.rawValue)",
                     allowsNegative: allowsNegative)
    }

    private func integer(_ field: FinanceCalculatorField) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            WrappingTextLabel(text: field.title, style: .subheadline)
                .accessibilityHidden(true)
            TextField("", text: binding(field))
                .keyboardType(.numberPad)
                .keyboardDoneButton()
                .accessibilityLabel(field.title)
                .accessibilityIdentifier("financeCalculator.field.\(field.rawValue)")
        }
    }

    private func binding(_ field: FinanceCalculatorField) -> Binding<String> {
        Binding(get: { draft.fields[field, default: ""] }, set: { draft.fields[field] = $0 })
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let saved else { return }
        guard let record = environment.financeStore.calculations().first(where: { $0.id == saved }),
              let parameters = FinanceCalculatorParameters.decode(record.parameters, version: record.parametersVersion, kind: kind) else {
            showsUnreadableNotice = true
            return
        }
        draft = FinanceCalculatorDraft(parameters: parameters)
        savedTitle = record.title
    }

    private func save() {
        let title = savedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, case .success(let parameters) = evaluation, let data = try? JSONEncoder().encode(parameters) else {
            showsSaveError = true
            return
        }
        environment.financeStore.saveCalculation(kind: kind, title: title, parameters: data, version: FinanceCalculatorParameters.version)
    }
}

struct FinanceResultAmount: View {
    let title: LocalizedStringKey
    let value: Money
    let key: String

    init(_ title: LocalizedStringKey, value: Money, key: String) {
        self.title = title
        self.value = value
        self.key = key
    }

    var body: some View {
        LabeledContent {
            Text(verbatim: FinanceText.calculatorMoney(value))
                .monospacedDigit()
                .accessibilityLabel(FinanceText.spokenAmount(Int(value.cents)))
                .accessibilityIdentifier("financeCalculator.result.\(key)")
        } label: { Text(title) }
    }
}

struct CashFlowSeriesEditor: View {
    let years: Int
    @Binding var annualPayments: [Int: String]

    var body: some View {
        Text("Leere Felder übernehmen den Jahresüberschuss und im letzten Jahr den Restwert.")
            .font(.footnote).foregroundStyle(.secondaryText)
        ForEach(1...years, id: \.self) { year in
            MoneyField(title: Text("Jahr \(year)"), text: Binding(get: { annualPayments[year, default: ""] },
                                                                 set: { annualPayments[year] = $0 }),
                       allowsNegative: true, prompt: String(localized: "wie angenommen"),
                       identifier: "financeCalculator.cashFlow.\(year)")
        }
    }
}

struct FinanceLoanMonthRow: View {
    let row: LoanRow

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Monat \(row.month)").font(.headline)
            FinanceResultAmount("Rate", value: row.payment, key: "payment.\(row.month)")
            FinanceResultAmount("Zinsen", value: row.interest, key: "interest.\(row.month)")
            FinanceResultAmount("Tilgung", value: row.principal, key: "principal.\(row.month)")
            if row.extra != .zero { FinanceResultAmount("Sondertilgung", value: row.extra, key: "extra.\(row.month)") }
            FinanceResultAmount("Restschuld", value: row.balance, key: "balance.\(row.month)")
        }
    }
}

struct LoanScheduleView: View {
    let rows: [LoanRow]

    var body: some View {
        List(FinanceLoanYear.grouped(rows)) { year in
            Section {
                FinanceResultAmount("Zinsen im Jahr", value: year.interest, key: "yearInterest.\(year.year)")
                FinanceResultAmount("Getilgt im Jahr", value: year.principal, key: "yearPrincipal.\(year.year)")
                ForEach(year.months, id: \.month) { FinanceLoanMonthRow(row: $0) }
            } header: {
                Text("Jahr \(year.year)")
            }
        }
        .navigationTitle("Tilgungsplan")
        .navigationBarTitleDisplayMode(.inline)
    }
}
