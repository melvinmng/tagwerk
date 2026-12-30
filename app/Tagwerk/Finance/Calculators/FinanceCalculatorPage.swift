import SwiftUI
import TagwerkFinance

struct FinanceCalculatorPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var draft: FinanceCalculatorDraft
    @State private var showsSave = false
    @State private var showsSaveError = false
    @State private var savedTitle = ""
    @State private var currentSavedID: UUID?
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
        let calculated = (try? current.get()).flatMap { try? $0.calculate() }
        ScrollViewReader { reader in
            Form {
                if showsUnreadableNotice {
                    Label("Diese gespeicherte Rechnung kann nicht geladen werden. Die Felder wurden neu geöffnet.",
                          systemImage: "exclamationmark.triangle")
                }
                Section { inputFields } header: { Text("Annahmen").foregroundStyle(Color.primary) }
                Section { results(current, calculated: calculated) } header: {
                    Text("Ergebnis").foregroundStyle(Color.primary)
                }
                .id("calculatorDetails")
                if case .success(let parameters) = current {
                    Section { FinanceFormulaSection(parameters: parameters) }
                }
                Section {
                    WrappingTextLabel(text: String(localized: "Rechenbeispiel zu deinen Annahmen, keine Anlage-, Steuer- oder Rechtsberatung."),
                                      style: .footnote)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    withAnimation { reader.scrollTo("calculatorDetails", anchor: .top) }
                } label: {
                    HStack {
                        summary(current, calculated: calculated)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down").font(.caption.bold()).accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("financeCalculator.summary")
                .background(Color(uiColor: .secondarySystemGroupedBackground))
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
            if currentSavedID != nil {
                Button("Änderungen sichern") { saveChanges() }
                    .disabled(!canSaveTitle)
                Button("Als Kopie sichern") { saveAsNew() }
                    .disabled(!canSaveTitle)
                Button("Abbrechen", role: .cancel) {}
            } else {
                Button("Abbrechen", role: .cancel) {}
                Button("Sichern") { saveAsNew() }
                    .disabled(!canSaveTitle)
            }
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
            FormChoiceRow(title: "Zahlungszeitpunkt", selection: $draft.timing,
                          options: [PaymentTiming.endOfMonth, .startOfMonth]) { timing in
                timing == .endOfMonth ? String(localized: "Monatsende") : String(localized: "Monatsanfang")
            }
            .accessibilityIdentifier("financeCalculator.timing")
            percent(.yearlyIncrease)
            percent(.yearlyCosts, allowsNegative: false)
            percent(.inflation)
            WrappingToggle("Steuer beim Verkauf am Ende abziehen", isOn: $draft.deductTax)
                .accessibilityIdentifier("financeCalculator.deductTax")
        case .savingsGoal:
            FormChoiceRow(title: "Gesucht", selection: $draft.seeksGoalDuration, options: [false, true]) { seeksDuration in
                seeksDuration ? String(localized: "Laufzeit") : String(localized: "Monatsrate")
            }
            money(.target)
            money(.start)
            if draft.seeksGoalDuration { money(.monthlyRate) } else { integer(.months) }
            percent(.yearlyReturn)
            percent(.yearlyCosts, allowsNegative: false)
        case .loan:
            money(.principal)
            percent(.yearlyRate)
            FormChoiceRow(title: "Berechnungsart", selection: $draft.usesInitialRepayment, options: [false, true]) { usesRepayment in
                usesRepayment ? String(localized: "Anfängliche Tilgung") : String(localized: "Laufzeit")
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
                .accessibilityIdentifier("financeCalculator.annualPayments")
            if draft.usesAnnualPayments, let years = Int(draft.fields[.years, default: ""]), (1...40).contains(years) {
                CashFlowSeriesEditor(years: years, surplus: draft.fields[.surplus] ?? "",
                                     residual: draft.fields[.residual] ?? "", annualPayments: $draft.annualPayments)
            }
        case .purchasingPower:
            money(.amount)
            percent(.inflation)
            integer(.years)
        }
    }

    @ViewBuilder private func summary(_ input: Result<FinanceCalculatorParameters, FinanceCalculatorInputIssue>,
                                      calculated: FinanceCalculatorResult?) -> some View {
        if let calculated {
            switch calculated {
            case .savingsPlan(let plan):
                summaryValue("Endwert", value: FinanceText.calculatorMoney(plan.futureValue))
            case .requiredRate(.reachedWithoutRates), .requiredMonths(.some(0)):
                Text("Ziel ohne weitere Raten erreicht.")
            case .requiredRate(.rate(let rate)):
                summaryValue("Nötige Monatsrate", value: FinanceText.calculatorMoney(rate))
            case .requiredMonths(.some(let months)):
                summaryValue("Nötige Dauer", value: FinanceText.duration(months))
            case .requiredMonths(.none):
                Text("Ziel in 600 Monaten nicht erreicht")
            case .loan(let loan):
                summaryValue("Monatsrate", value: FinanceText.calculatorMoney(loan.monthlyPayment))
            case .investment(let investment):
                summaryValue("Kapitalwert", value: FinanceText.calculatorMoney(investment.netPresentValue))
            case .purchasingPower(let value, _):
                summaryValue("Kaufkraft in heutigen Euro", value: FinanceText.calculatorMoney(value))
            }
        } else if case .failure(let issue) = input {
            Text("Eingaben prüfen")
                .accessibilityHint(FinanceText.calculatorIssue(issue, kind: kind))
        } else {
            Text("Prüfe die Beträge, Prozentsätze und die Laufzeit.")
        }
    }

    private func summaryValue(_ title: LocalizedStringKey, value: String) -> some View {
        AdaptiveValueRow {
            Text(title).foregroundStyle(.secondaryText)
        } value: {
            Text(verbatim: value).foregroundStyle(.primary)
        }
    }

    @ViewBuilder private func results(_ result: Result<FinanceCalculatorParameters, FinanceCalculatorInputIssue>,
                                      calculated: FinanceCalculatorResult?) -> some View {
        switch result {
        case .failure(let issue):
            WrappingTextLabel(text: FinanceText.calculatorIssue(issue, kind: kind), identifier: "financeCalculator.inputIssue")
        case .success(let parameters):
            if let calculated {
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
            LabeledContent("Reale Rendite") {
                Text(verbatim: FinanceText.ratePercent(result.realReturn)).foregroundStyle(.secondaryText)
            }
            if case .savingsPlan(_, true) = parameters {
                FinanceSavingsTaxResult(result: result)
            }
        case .requiredRate(.reachedWithoutRates), .requiredMonths(.some(0)):
            Text("Ziel ohne weitere Raten erreicht.")
        case .requiredRate(.rate(let rate)):
            FinanceResultAmount("Nötige Monatsrate", value: rate, key: "requiredRate")
        case .requiredMonths(.some(let months)):
            LabeledContent("Nötige Dauer") {
                Text(verbatim: FinanceText.duration(months)).foregroundStyle(.secondaryText)
            }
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
                Button {
                    environment.pluginPath.append(.finance(.loanSchedule(result.rows)))
                } label: {
                    if result.rows.count == 1 { Text("Tilgungsplan öffnen · 1 Monat") }
                    else { Text("Tilgungsplan öffnen · \(result.rows.count) Monate") }
                }
                .accessibilityIdentifier("financeCalculator.loanSchedule")
                if let first = result.rows.first { FinanceLoanMonthRow(row: first) }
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
                LabeledContent("Interner Zinsfuß") {
                    Text(verbatim: FinanceText.ratePercent(rate)).foregroundStyle(.secondaryText)
                }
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
        AdaptiveValueRow {
            WrappingTextLabel(text: field.title).accessibilityHidden(true)
        } value: {
            TextField("", text: binding(field), prompt: Text(verbatim: "0"))
                .keyboardType(.numberPad)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 80, maxWidth: 132, minHeight: 44)
                .keyboardDoneButton()
                .accessibilityLabel(field.title)
                .accessibilityIdentifier("financeCalculator.field.\(field.rawValue)")
        }
    }

    private func binding(_ field: FinanceCalculatorField) -> Binding<String> {
        Binding(get: { draft.fields[field, default: ""] }, set: { draft.fields[field] = $0 })
    }

    private var canSaveTitle: Bool {
        !savedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
        currentSavedID = record.id
    }

    private func encodedParameters() -> (title: String, data: Data)? {
        let title = savedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, case .success(let parameters) = evaluation, let data = try? JSONEncoder().encode(parameters) else {
            showsSaveError = true
            return nil
        }
        return (title, data)
    }

    private func saveChanges() {
        guard let payload = encodedParameters() else { return }
        if let id = currentSavedID,
           environment.financeStore.updateCalculation(id, title: payload.title, parameters: payload.data,
                                                      version: FinanceCalculatorParameters.version) {
            savedTitle = payload.title
            return
        }
        let record = environment.financeStore.saveCalculation(kind: kind, title: payload.title, parameters: payload.data,
                                                              version: FinanceCalculatorParameters.version)
        currentSavedID = record.id
        savedTitle = record.title
    }

    private func saveAsNew() {
        guard let payload = encodedParameters() else { return }
        let record = environment.financeStore.saveCalculation(kind: kind, title: payload.title, parameters: payload.data,
                                                              version: FinanceCalculatorParameters.version)
        currentSavedID = record.id
        savedTitle = record.title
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
        AdaptiveValueRow {
            Text(title).fixedSize(horizontal: false, vertical: true)
        } value: {
            WrappingTextLabel(text: FinanceText.calculatorMoney(value), identifier: "financeCalculator.result.\(key)",
                              compact: true, digitWeight: .medium, spokenText: FinanceText.spokenAmount(Int(value.cents)))
        }
    }
}

struct CashFlowSeriesEditor: View {
    let years: Int
    let surplus: String
    let residual: String
    @Binding var annualPayments: [Int: String]
    @State private var added: Set<Int> = []
    @State private var showsAll = false

    private func amount(_ value: String) -> Int? {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : MoneyField.cents(from: value, allowsNegative: true)
    }

    private func placeholder(_ year: Int) -> String {
        guard let base = amount(surplus), let extra = amount(year == years ? residual : "") else { return "–" }
        let total = base.addingReportingOverflow(extra)
        return total.overflow ? "–" : FinanceText.fieldText(total.partialValue)
    }

    var body: some View {
        let all = Array(1...years)
        let active = all.filter { added.contains($0) || !(annualPayments[$0] ?? "").isEmpty }
        let available = all.filter { !active.contains($0) }
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveValueRow {
                Text("Jahresüberschuss")
            } value: {
                Text(verbatim: amount(surplus).map { FinanceText.amount($0) } ?? "–").monospacedDigit()
            }
            AdaptiveValueRow {
                Text("Restwert")
            } value: {
                Text(verbatim: amount(residual).map { FinanceText.amount($0) } ?? "–").monospacedDigit()
            }
            Text("Leere Felder übernehmen den Jahresüberschuss und im letzten Jahr den Restwert.")
                .font(.footnote).foregroundStyle(.secondaryText)
        }
        if !showsAll && !available.isEmpty {
            Menu("Abweichendes Jahr hinzufügen") {
                ForEach(available, id: \.self) { year in
                    Button("Jahr \(year)") { added.insert(year) }
                }
            }
        }
        Button { showsAll.toggle() } label: {
            if showsAll { Label("Nur Abweichungen", systemImage: "chevron.up") }
            else { Label("Alle Jahre anzeigen", systemImage: "chevron.down") }
        }
        ForEach(showsAll ? all : active, id: \.self) { year in
            VStack(alignment: .leading, spacing: 5) {
                MoneyField(title: Text("Jahr \(year)"), text: Binding(get: { annualPayments[year, default: ""] },
                                                                     set: { added.insert(year); annualPayments[year] = $0 }),
                           allowsNegative: true, prompt: placeholder(year), identifier: "financeCalculator.cashFlow.\(year)")
                if year == years {
                    Text("Ein eigener Betrag ersetzt auch den Restwert.").font(.footnote).foregroundStyle(.secondaryText)
                }
                if active.contains(year) {
                    Button("Annahme verwenden") {
                        annualPayments.removeValue(forKey: year)
                        added.remove(year)
                    }.buttonStyle(.borderless)
                }
            }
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
                Text("Jahr \(year.year)").foregroundStyle(.secondaryText)
            }
        }
        .navigationTitle("Tilgungsplan")
        .navigationBarTitleDisplayMode(.inline)
    }
}
