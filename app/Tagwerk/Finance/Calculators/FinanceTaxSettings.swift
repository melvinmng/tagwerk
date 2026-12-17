import SwiftUI
import TagwerkFinance
import TagwerkCore

extension FinanceModel {
    var capitalGainsTaxSettings: CapitalGainsTaxSettings {
        CapitalGainsTaxSettings(rate: Decimal(settings.financeTaxRateMilliPercent) / 100_000,
                                allowance: Decimal(settings.financeTaxAllowanceCents) / 100,
                                partialExemption: Decimal(settings.financeTaxPartialExemptionPercent) / 100)
    }

    var taxValuesDate: String {
        guard let day = NoteDayKey.day(settings.financeTaxValuesDayKey) else {
            return String(localized: "Startwerte, Rechtsstand 2026")
        }
        let date = day.startDate(in: calendar).formatted(.dateTime.day().month().year())
        return String(localized: "Geändert am \(date)")
    }

    func setCapitalGainsTax(rateMilliPercent: Int, allowanceCents: Int, partialExemptionPercent: Int) {
        guard (0...100_000).contains(rateMilliPercent), allowanceCents >= 0,
              [0, 15, 30].contains(partialExemptionPercent) else { return }
        guard rateMilliPercent != settings.financeTaxRateMilliPercent
                || allowanceCents != settings.financeTaxAllowanceCents
                || partialExemptionPercent != settings.financeTaxPartialExemptionPercent else { return }
        settings.financeTaxRateMilliPercent = rateMilliPercent
        settings.financeTaxAllowanceCents = allowanceCents
        settings.financeTaxPartialExemptionPercent = partialExemptionPercent
        settings.financeTaxValuesDayKey = NoteDayKey.string(store.today)
    }

    func resetCapitalGainsTax() {
        let defaults = CapitalGainsTaxSettings.germany2026
        settings.financeTaxRateMilliPercent = NSDecimalNumber(decimal: defaults.rate * 100_000).intValue
        settings.financeTaxAllowanceCents = Int(Money(rounding: defaults.allowance).cents)
        settings.financeTaxPartialExemptionPercent = NSDecimalNumber(decimal: defaults.partialExemption * 100).intValue
        settings.financeTaxValuesDayKey = ""
    }
}

struct FinanceTaxSettingsSection: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let lock = environment.financeLock
        Section {
            if lock.isConcealed {
                Button { Task { _ = await lock.unlock() } } label: {
                    Label("Entsperren, um die Werte zu sehen", systemImage: "lock")
                }
            } else {
                FinanceTaxSettingsFields()
                    .overlay { if lock.isActive, scenePhase != .active { LockCoverView() } }
            }
        } header: {
            WrappingTextLabel(text: String(localized: "Steuer"), style: .headline).accessibilityAddTraits(.isHeader)
        }
    }
}

private struct FinanceTaxSettingsFields: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var rate = ""
    @State private var allowance = ""
    @State private var exemption = 30

    var body: some View {
        let model = environment.finance
        PercentField(title: Text("Steuersatz"), text: $rate, identifier: "financeTax.rate", allowsNegative: false)
            .onChange(of: rate) { apply() }
        MoneyField(title: Text("Sparer-Pauschbetrag"), text: $allowance, identifier: "financeTax.allowance")
            .onChange(of: allowance) { apply() }
        Picker(selection: $exemption) {
            ForEach([0, 15, 30], id: \.self) { percent in
                Text(verbatim: FinanceText.ratePercent(Decimal(percent) / 100)).tag(percent)
            }
        } label: {
            WrappingTextLabel(text: String(localized: "Teilfreistellung"))
        }
        .onChange(of: exemption) { apply() }
        WrappingTextLabel(text: model.taxValuesDate, style: .subheadline)
        WrappingActionButton(title: String(localized: "Auf Startwerte zurücksetzen")) {
            model.resetCapitalGainsTax()
            load()
        }
        .onAppear(perform: load)
    }

    private func load() {
        let settings = environment.settings
        rate = (Decimal(settings.financeTaxRateMilliPercent) / 1_000).formatted(.number.grouping(.never).precision(.fractionLength(0...3)))
        allowance = FinanceText.fieldText(settings.financeTaxAllowanceCents)
        exemption = settings.financeTaxPartialExemptionPercent
    }

    private func apply() {
        guard let fraction = PercentField.fraction(from: rate), (0...1).contains(fraction),
              let cents = MoneyField.cents(from: allowance, allowsNegative: false) else { return }
        environment.finance.setCapitalGainsTax(rateMilliPercent: NSDecimalNumber(decimal: fraction * 100_000).intValue,
                                               allowanceCents: cents, partialExemptionPercent: exemption)
    }
}

struct FinanceSavingsTaxResult: View {
    @Environment(AppEnvironment.self) private var environment
    let result: SavingsPlanResult

    var body: some View {
        let model = environment.finance
        let settings = model.capitalGainsTaxSettings
        let tax = CapitalGainsTax.tax(gain: result.gain.amount, settings: settings)
        let rate = FinanceText.ratePercent(settings.rate)
        let allowance = FinanceText.calculatorMoney(Money(rounding: settings.allowance))
        let exemption = FinanceText.ratePercent(settings.partialExemption)
        let date = model.taxValuesDate
        FinanceResultAmount("Steuer (vereinfacht)", value: tax, key: "tax")
        FinanceResultAmount("Endwert nach Steuer", value: result.futureValue - tax, key: "afterTax")
        Text("Werte: \(rate), Pauschbetrag \(allowance), Teilfreistellung \(exemption) · \(date)")
            .font(.footnote).foregroundStyle(.secondaryText)
        Text("Vereinfachte Näherung: ohne Vorabpauschale, Kirchensteuer, Günstigerprüfung und Verlustverrechnung. Kann nach oben oder unten abweichen.")
            .font(.footnote).foregroundStyle(.secondaryText)
    }
}
