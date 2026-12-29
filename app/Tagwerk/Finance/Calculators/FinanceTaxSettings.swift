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

    func applyCapitalGainsTax(_ draft: FinanceTaxSettingsDraft, locale: Locale = .current) {
        guard let values = draft.values(locale: locale) else { return }
        setCapitalGainsTax(rateMilliPercent: values.rateMilliPercent, allowanceCents: values.allowanceCents,
                           partialExemptionPercent: values.exemption)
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
                FinanceTaxSettingsFields(settings: environment.settings)
                    .overlay { if lock.isActive, scenePhase != .active { LockCoverView() } }
            }
        } header: {
            WrappingTextLabel(text: String(localized: "Steuer"), style: .headline).accessibilityAddTraits(.isHeader)
        }
    }
}

struct FinanceTaxSettingsDraft: Equatable {
    var rate: String
    var allowance: String
    var exemption: Int

    init(rate: String, allowance: String, exemption: Int) {
        self.rate = rate
        self.allowance = allowance
        self.exemption = exemption
    }

    init(settings: AppSettings) {
        rate = (Decimal(settings.financeTaxRateMilliPercent) / 1_000).formatted(.number.grouping(.never).precision(.fractionLength(0...3)))
        allowance = FinanceText.fieldText(settings.financeTaxAllowanceCents)
        exemption = settings.financeTaxPartialExemptionPercent
    }

    func values(locale: Locale = .current) -> (rateMilliPercent: Int, allowanceCents: Int, exemption: Int)? {
        let rateText = rate.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowanceText = allowance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let fraction = rateText.isEmpty ? 0 : PercentField.fraction(from: rateText, locale: locale),
              (0...1).contains(fraction),
              let cents = allowanceText.isEmpty ? 0 : MoneyField.cents(from: allowanceText, allowsNegative: false, locale: locale),
              [0, 15, 30].contains(exemption) else { return nil }
        return (NSDecimalNumber(decimal: fraction * 100_000).intValue, cents, exemption)
    }
}

private struct FinanceTaxSettingsFields: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var draft: FinanceTaxSettingsDraft

    init(settings: AppSettings) {
        _draft = State(initialValue: FinanceTaxSettingsDraft(settings: settings))
    }

    var body: some View {
        let model = environment.finance
        PercentField(title: Text("Steuersatz"), text: $draft.rate, identifier: "financeTax.rate", allowsNegative: false)
        MoneyField(title: Text("Sparer-Pauschbetrag"), text: $draft.allowance, identifier: "financeTax.allowance")
        Picker(selection: $draft.exemption) {
            ForEach([0, 15, 30], id: \.self) { percent in
                Text(verbatim: FinanceText.ratePercent(Decimal(percent) / 100)).tag(percent)
            }
        } label: {
            WrappingTextLabel(text: String(localized: "Teilfreistellung"))
        }
        WrappingTextLabel(text: model.taxValuesDate, style: .subheadline)
        WrappingActionButton(title: String(localized: "Auf Startwerte zurücksetzen")) {
            model.resetCapitalGainsTax()
            draft = FinanceTaxSettingsDraft(settings: environment.settings)
        }
        .onChange(of: draft) { apply() }
    }

    private func apply() {
        environment.finance.applyCapitalGainsTax(draft)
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
