import Foundation

/// A read-only projection of the active accounts for the selected day.
struct FinanceBalancePreview {
    enum Total: Equatable {
        case amount(cents: Int, missing: Int)
        case noBalances
        case invalid
        case overflow
    }

    let entered: [UUID: Int]
    let total: Total

    var canSave: Bool {
        switch total {
        case .amount, .noBalances: true
        case .invalid, .overflow: false
        }
    }

    init?(lines: [FinanceModel.BalanceEntryLine], texts: [UUID: String], isConcealed: Bool, locale: Locale = .current) {
        guard !isConcealed, !lines.isEmpty else { return nil }
        var entered: [UUID: Int] = [:]
        var invalid = false
        var missing = 0
        var sum = 0
        var overflow = false
        for line in lines {
            let text = (texts[line.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let cents: Int
            if text.isEmpty {
                guard let carried = line.carried else {
                    missing += 1
                    continue
                }
                cents = carried.cents
            } else {
                guard let value = MoneyField.cents(from: text, allowsNegative: true, locale: locale) else {
                    invalid = true
                    continue
                }
                entered[line.id] = value
                cents = value
            }
            let addition = sum.addingReportingOverflow(cents)
            overflow = overflow || addition.overflow
            sum = addition.partialValue
        }
        self.entered = entered
        if invalid {
            total = .invalid
        } else if overflow {
            total = .overflow
        } else if missing == lines.count {
            total = .noBalances
        } else {
            total = .amount(cents: sum, missing: missing)
        }
    }
}
