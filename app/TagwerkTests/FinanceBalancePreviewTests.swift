import Foundation
import Testing
@testable import Tagwerk

@MainActor
struct FinanceBalancePreviewTests {
    private let german = Locale(identifier: "de_DE")

    private func line(carried: Int? = nil, later: Int? = nil) -> FinanceModel.BalanceEntryLine {
        let id = UUID()
        func value(_ cents: Int, on day: String) -> FinanceModel.BalanceEntryValue {
            FinanceModel.BalanceEntryValue(FinanceBalanceRecord(accountID: id, dayKey: day, amountCents: cents, createdAt: .now))
        }
        let source = carried.map { value($0, on: "2026-12-01") }
        return .init(id: id, name: "Account", carried: source, latest: later.map { value($0, on: "2026-12-03") } ?? source)
    }

    @Test func typedBalancesReplaceSourcesAndOnlyActiveAccountsCount() throws {
        let checking = line(carried: 10_000, later: 15_000)
        let savings = line(carried: 2_500, later: 50_000)
        let loan = line(carried: -3_000)
        let texts = [checking.id: "1.234,56", savings.id: " \n ", UUID(): "500"]
        let lines = [checking, savings, loan]
        let preview = try #require(FinanceBalancePreview(lines: lines, texts: texts, isConcealed: false, locale: german))
        #expect(preview.entered == [checking.id: 123_456])
        #expect(preview.total == .amount(cents: 122_956, missing: 0))
        #expect(preview.canSave)

        let edited = FinanceBalancePreview(lines: lines, texts: [checking.id: "0", loan.id: "−1,234.56"],
                                           isConcealed: false, locale: Locale(identifier: "en_US"))
        #expect(edited?.total == .amount(cents: -120_956, missing: 0))
    }

    @Test func futureBalancesStayOutAndZeroIsDistinctFromMissing() throws {
        let future = line(later: 5_000)
        let empty = line()
        let lines = [future, empty]
        let missing = FinanceBalancePreview(lines: lines, texts: [:], isConcealed: false)
        #expect(missing?.total == .noBalances)
        let partial = try #require(FinanceBalancePreview(lines: lines, texts: [empty.id: "0"], isConcealed: false))
        #expect(partial.total == .amount(cents: 0, missing: 1))
        #expect(partial.canSave)
        let zero = FinanceBalancePreview(lines: [line(carried: 0), line(carried: -1), line(carried: 1)], texts: [:], isConcealed: false)
        #expect(zero?.total == .amount(cents: 0, missing: 0))
    }

    @Test func invalidInputNeverFallsBackToTheCarriedBalance() throws {
        let account = line(carried: 1_000)
        for text in ["−", "12,345", "12 € 34 €", "1000000000000000"] {
            let preview = try #require(FinanceBalancePreview(lines: [account, line(carried: 100)], texts: [account.id: text],
                                                            isConcealed: false, locale: german))
            #expect(preview.total == .invalid)
            #expect(preview.entered.isEmpty)
            #expect(!preview.canSave)
        }
    }

    @Test func overflowNeverShowsAWrappedAmount() throws {
        for (limit, extra) in [(Int.max, "0,01"), (Int.min, "-0,01")] {
            let account = line()
            let preview = try #require(FinanceBalancePreview(lines: [line(carried: limit), account], texts: [account.id: extra],
                                                            isConcealed: false, locale: german))
            #expect(preview.total == .overflow)
            #expect(!preview.canSave)
        }
    }

    @Test func lockingHidesCachedBalancesAndTypedAmountsImmediately() {
        let account = line(carried: 10_000)
        let texts = [account.id: "123"]
        #expect(FinanceBalancePreview(lines: [account], texts: texts, isConcealed: true) == nil)
        #expect(FinanceBalancePreview(lines: [], texts: texts, isConcealed: false) == nil)
    }
}
