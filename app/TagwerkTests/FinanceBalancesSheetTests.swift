import Foundation
import Testing
@testable import Tagwerk

struct FinanceBalancesSheetTests {
    @Test func emptyAndBlankFieldsDoNotRequireConfirmation() {
        #expect(!FinanceBalancesSheet.hasEntries(in: [:]))
        #expect(!FinanceBalancesSheet.hasEntries(in: [UUID(): "", UUID(): " \t\n\u{00A0}"]))
    }

    @Test(arguments: ["0", "−12,34", "12.34", "−", "12,345", "invalid"])
    func protectsValidPartialAndInvalidAmounts(_ text: String) {
        #expect(FinanceBalancesSheet.hasEntries(in: [UUID(): "", UUID(): text]))
    }

    @Test func protectionEndsWhenTheLastEntryIsCleared() {
        let first = UUID()
        let second = UUID()
        var texts = [first: "100", second: "-"]
        texts[first] = ""
        #expect(FinanceBalancesSheet.hasEntries(in: texts))
        texts[second] = ""
        #expect(!FinanceBalancesSheet.hasEntries(in: texts))
    }
}
