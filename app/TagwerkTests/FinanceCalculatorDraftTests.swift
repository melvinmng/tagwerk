import Foundation
import Testing
@testable import Tagwerk

struct FinanceCalculatorDraftTests {
    private let german = Locale(identifier: "de_DE")
    private let english = Locale(identifier: "en_US")

    @Test func savedCalculationSearchMatchesTitleAndLocalizedKind() {
        let calculation = FinanceCalculationRecord(kind: .loan, title: "Wohnung", parameters: Data(), createdAt: .now)
        #expect(calculationMatchesSearch(calculation, query: "  WOHN  "))
        #expect(calculationMatchesSearch(calculation, query: calculation.kind.title.uppercased()))
        #expect(calculationMatchesSearch(calculation, query: "  "))
        #expect(!calculationMatchesSearch(calculation, query: "not present"))
    }

    @Test func savingsPlanBuildsTheReferenceInputFromLocalizedFields() throws {
        var draft = FinanceCalculatorDraft(kind: .savingsPlan)
        draft.fields = [.start: "0", .monthlyRate: "200,00", .years: "20", .yearlyReturn: "6", .inflation: "2"]
        let parameters = try draft.parameters(locale: german)
        guard case let .savingsPlan(input, deductTax) = parameters,
              case let .savingsPlan(result) = try parameters.calculate() else {
            Issue.record("Expected savings plan inputs and results")
            return
        }
        #expect(input.monthlyRate == 200)
        #expect(input.years == 20)
        #expect(!deductTax)
        #expect(result.futureValue.cents == 9_068_773)
        #expect(result.realFutureValue.cents == 6_103_024)
    }

    @Test func decodingUsesTheVersionAndRestoresValuesInTheCurrentLocale() throws {
        var draft = FinanceCalculatorDraft(kind: .savingsPlan)
        draft.fields = [.start: "1.000,25", .monthlyRate: "200,50", .years: "20", .yearlyReturn: "6,125"]
        draft.deductTax = true
        let parameters = try draft.parameters(locale: german)
        let encoded = try JSONEncoder().encode(parameters)
        let decoded = try #require(FinanceCalculatorParameters.decode(encoded, version: 1, kind: .savingsPlan))
        let englishDraft = FinanceCalculatorDraft(parameters: decoded, locale: english)

        #expect(try englishDraft.parameters(locale: english) == parameters)
        #expect(englishDraft.fields[.start] == "1000.25")
        #expect(englishDraft.fields[.yearlyReturn] == "6.125")
        #expect(englishDraft.deductTax)
        #expect(FinanceCalculatorParameters.decode(encoded, version: 2, kind: .savingsPlan) == nil)
        #expect(FinanceCalculatorParameters.decode(encoded, version: 1, kind: .loan) == nil)
    }

    @Test func invalidInputsIdentifyTheFirstField() {
        var draft = FinanceCalculatorDraft(kind: .loan)
        draft.fields = [.principal: "20.000", .yearlyRate: "5", .months: "0"]
        #expect(throws: FinanceCalculatorInputIssue.field(.months, .termOutOfRange)) {
            try draft.parameters(locale: german)
        }
        draft.fields[.principal] = ""
        #expect(throws: FinanceCalculatorInputIssue.field(.principal, .amountOutOfRange)) {
            try draft.parameters(locale: german)
        }
    }

    @Test func annualOverrideDistinguishesZeroFromAnEmptyFinalYear() throws {
        var draft = FinanceCalculatorDraft(kind: .investment)
        draft.fields = [.purchase: "10000", .surplus: "2000", .years: "3", .residual: "5000", .discountRate: "4"]
        draft.usesAnnualPayments = true
        draft.annualPayments = [2: "0", 3: ""]
        guard case let .investment(defaults) = try draft.parameters(locale: german) else {
            Issue.record("Expected annual investment input")
            return
        }
        #expect(defaults.input.cashFlows == [-10000, 2000, 0, 7000])
        draft.annualPayments[3] = "0"
        guard case let .investment(edited) = try draft.parameters(locale: german) else {
            Issue.record("Expected annual investment input")
            return
        }
        #expect(edited.input.cashFlows == [-10000, 2000, 0, 0])
    }

    @Test func investmentUsesOverridesOnlyInAnnualModeAndLimitsTheDuration() throws {
        var draft = FinanceCalculatorDraft(kind: .investment)
        draft.fields = [.purchase: "10.000", .surplus: "3.000", .years: "4", .residual: "0", .discountRate: "4"]
        draft.annualPayments = [2: "-1.000", 4: "8.000"]
        let simplified = try draft.parameters(locale: german)
        guard case let .investment(input) = simplified, case let .investment(result) = try simplified.calculate() else {
            Issue.record("Expected investment inputs and results")
            return
        }
        #expect(input.input.cashFlows == [-10_000, 3_000, 3_000, 3_000, 3_000])
        #expect(result.netPresentValue.cents == 88_969)
        draft.usesAnnualPayments = true
        guard case let .investment(annual) = try draft.parameters(locale: german) else {
            Issue.record("Expected annual investment input")
            return
        }
        #expect(annual.input.cashFlows == [-10_000, 3_000, -1_000, 3_000, 8_000])
        draft.fields[.years] = "41"
        #expect(throws: FinanceCalculatorInputIssue.field(.years, .termOutOfRange)) {
            try draft.parameters(locale: german)
        }
    }
}
