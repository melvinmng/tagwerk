import Foundation
import SwiftData

/// What an account is. Stored as the raw value in `FinanceAccountRecord.kindRaw`.
enum FinanceAccountKind: String, CaseIterable {
    case checking, savings, cash, securities, liability, other

    /// Whether a new account of this kind counts as liquid money (the start value of the forecast).
    var countsAsLiquidByDefault: Bool {
        switch self {
        case .checking, .savings, .cash: true
        case .securities, .liability, .other: false
        }
    }
}

/// The direction of a recurring or planned item. Stored as the raw value in `directionRaw`.
enum FinanceItemDirection: String, CaseIterable {
    case income, expense, saving
}

/// The fixed category keys of recurring items. Stored as the raw value in `FinanceRecurringRecord.categoryRaw`.
enum FinanceCategory: String, CaseIterable {
    case housing, mobility, insurance, subscription, income, saving, other
}

/// The kinds of stored calculations. Stored as the raw value in `FinanceCalculationRecord.kindRaw`.
enum FinanceCalculationKind: String, CaseIterable {
    case savingsPlan, savingsGoal, loan, investment, purchasingPower
}

/// An account or an asset (checking account, savings, cash, securities, a liability). Same schema rules as the other records:
/// defaults everywhere, nothing unique, no relationships. Only `FinanceStore` writes it. No IBAN, account number or credentials.
@Model
final class FinanceAccountRecord {
    var id: UUID = UUID()
    var name: String = ""
    /// `FinanceAccountKind.rawValue`.
    var kindRaw: String = "checking"
    var countsAsLiquid: Bool = true
    var sortIndex: Int = 0
    var isArchived: Bool = false
    var note: String = ""
    var createdAt: Date = Date.now

    init(name: String, kind: FinanceAccountKind, createdAt: Date) {
        self.name = name
        self.kindRaw = kind.rawValue
        self.countsAsLiquid = kind.countsAsLiquidByDefault
        self.createdAt = createdAt
    }

    var kind: FinanceAccountKind {
        get { FinanceAccountKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }
}

/// The balance of one account on one day, in cents (negative for a liability). At most one per account and day; the store
/// enforces it.
@Model
final class FinanceBalanceRecord {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    /// "YYYY-MM-DD".
    var dayKey: String = ""
    var amountCents: Int = 0
    var createdAt: Date = Date.now

    init(accountID: UUID, dayKey: String, amountCents: Int, createdAt: Date) {
        self.accountID = accountID
        self.dayKey = dayKey
        self.amountCents = amountCents
        self.createdAt = createdAt
    }
}

/// A recurring item: salary, rent, subscription, savings rate. The amount is always positive; the direction says which way it
/// flows.
@Model
final class FinanceRecurringRecord {
    var id: UUID = UUID()
    var title: String = ""
    /// `FinanceItemDirection.rawValue`.
    var directionRaw: String = "expense"
    var amountCents: Int = 0
    var intervalMonths: Int = 1
    /// "YYYY-MM-DD": one known due day; all others lie a multiple of `intervalMonths` before and after it.
    var anchorDayKey: String = ""
    /// "YYYY-MM-DD": the last possible due day (contract end).
    var endDayKey: String? = nil
    /// Yearly adjustment in hundredths of a percent (200 = 2 %).
    var adjustBasisPointsPerYear: Int? = nil
    /// `FinanceCategory.rawValue`.
    var categoryRaw: String = "other"
    /// "YYYY-MM-DD": "kündbar bis".
    var cancelByDayKey: String? = nil
    /// `TaskID.key` of the task created for the cancellation; the reference lives here, `LocalTask` stays unchanged.
    var cancelTaskKey: String? = nil
    /// Only for savings: the goal this rate belongs to.
    var goalID: UUID? = nil
    var isPaused: Bool = false
    var note: String = ""
    var createdAt: Date = Date.now

    init(title: String, direction: FinanceItemDirection, amountCents: Int, createdAt: Date) {
        self.title = title
        self.directionRaw = direction.rawValue
        self.amountCents = amountCents
        self.createdAt = createdAt
    }

    var direction: FinanceItemDirection {
        get { FinanceItemDirection(rawValue: directionRaw) ?? .expense }
        set { directionRaw = newValue.rawValue }
    }

    var category: FinanceCategory {
        get { FinanceCategory(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }
}

/// A one-off planned item. `isIncluded` is the switch "in der Prognose mitrechnen".
@Model
final class FinancePlannedItemRecord {
    var id: UUID = UUID()
    var title: String = ""
    /// `FinanceItemDirection.rawValue`; only `income` and `expense` are used.
    var directionRaw: String = "expense"
    var amountCents: Int = 0
    /// "YYYY-MM-DD".
    var dayKey: String = ""
    var isIncluded: Bool = true
    var note: String = ""
    var createdAt: Date = Date.now

    init(title: String, direction: FinanceItemDirection, amountCents: Int, dayKey: String, createdAt: Date) {
        self.title = title
        self.directionRaw = direction.rawValue
        self.amountCents = amountCents
        self.dayKey = dayKey
        self.createdAt = createdAt
    }

    var direction: FinanceItemDirection {
        get { FinanceItemDirection(rawValue: directionRaw) ?? .expense }
        set { directionRaw = newValue.rawValue }
    }
}

/// A savings goal. The amount saved is typed by hand, or taken from the latest balance of `accountID`.
@Model
final class FinanceGoalRecord {
    var id: UUID = UUID()
    var title: String = ""
    var targetCents: Int = 0
    /// "YYYY-MM-DD".
    var targetDayKey: String = ""
    var savedCents: Int = 0
    var accountID: UUID? = nil
    var createdAt: Date = Date.now

    init(title: String, targetCents: Int, targetDayKey: String, createdAt: Date) {
        self.title = title
        self.targetCents = targetCents
        self.targetDayKey = targetDayKey
        self.createdAt = createdAt
    }
}

/// A stored calculation: only the inputs (JSON of the package's `Codable` input, with a version), never the result.
@Model
final class FinanceCalculationRecord {
    var id: UUID = UUID()
    /// `FinanceCalculationKind.rawValue`.
    var kindRaw: String = "savingsPlan"
    var title: String = ""
    var parametersVersion: Int = 1
    var parameters: Data = Data()
    var createdAt: Date = Date.now

    init(kind: FinanceCalculationKind, title: String, parameters: Data, createdAt: Date) {
        self.kindRaw = kind.rawValue
        self.title = title
        self.parameters = parameters
        self.createdAt = createdAt
    }

    var kind: FinanceCalculationKind {
        get { FinanceCalculationKind(rawValue: kindRaw) ?? .savingsPlan }
        set { kindRaw = newValue.rawValue }
    }
}
