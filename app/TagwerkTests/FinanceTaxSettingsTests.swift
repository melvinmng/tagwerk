import Foundation
import SwiftData
import Testing
@testable import Tagwerk

@MainActor
struct FinanceTaxSettingsTests {
    let container: ModelContainer
    let settings: AppSettings
    let model: FinanceModel

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        let lock = FinanceLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        let store = FinanceStore(context: container.mainContext, now: { testNow() }, calendar: testCalendar())
        model = FinanceModel(store: store, lock: lock, settings: settings, calendar: testCalendar())
    }

    @Test(arguments: ["de_DE", "en_US"])
    func emptyFieldsSaveZeroAndAllowExemptionChanges(localeIdentifier: String) {
        let locale = Locale(identifier: localeIdentifier)
        model.applyCapitalGainsTax(.init(rate: " \n", allowance: "\t ", exemption: 15), locale: locale)
        #expect(settings.financeTaxRateMilliPercent == 0)
        #expect(settings.financeTaxAllowanceCents == 0)
        #expect(settings.financeTaxPartialExemptionPercent == 15)
        #expect(!settings.financeTaxValuesDayKey.isEmpty)
        model.applyCapitalGainsTax(.init(rate: "", allowance: "", exemption: 0), locale: locale)
        #expect(settings.financeTaxPartialExemptionPercent == 0)
    }

    @Test(arguments: ["de_DE", "en_US"])
    func invalidFieldsPreserveAllStoredValues(localeIdentifier: String) {
        let locale = Locale(identifier: localeIdentifier)
        let original = (settings.financeTaxRateMilliPercent, settings.financeTaxAllowanceCents,
                        settings.financeTaxPartialExemptionPercent, settings.financeTaxValuesDayKey)
        for draft in [FinanceTaxSettingsDraft(rate: "invalid", allowance: "", exemption: 15),
                      .init(rate: "101", allowance: "", exemption: 15),
                      .init(rate: "", allowance: "invalid", exemption: 15),
                      .init(rate: "", allowance: "-1", exemption: 15),
                      .init(rate: "", allowance: "", exemption: 10)] {
            model.applyCapitalGainsTax(draft, locale: locale)
            #expect(settings.financeTaxRateMilliPercent == original.0)
            #expect(settings.financeTaxAllowanceCents == original.1)
            #expect(settings.financeTaxPartialExemptionPercent == original.2)
            #expect(settings.financeTaxValuesDayKey == original.3)
        }
    }

    @Test func initialDraftReflectsSettingsWithoutChangingThem() {
        settings.financeTaxRateMilliPercent = 12_500
        settings.financeTaxAllowanceCents = 42_500
        settings.financeTaxPartialExemptionPercent = 15
        settings.financeTaxValuesDayKey = "2026-01-01"
        let draft = FinanceTaxSettingsDraft(settings: settings)
        let values = draft.values()
        #expect(values?.rateMilliPercent == 12_500)
        #expect(values?.allowanceCents == 42_500)
        #expect(values?.exemption == 15)
        #expect(settings.financeTaxValuesDayKey == "2026-01-01")
    }
}
