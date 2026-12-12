import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The finance records, the schema and the settings of the finance area. All names and amounts are invented.
@MainActor
struct FinanceStoreTests {
    let container: ModelContainer

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
    }

    // MARK: Schema

    @Test func schema_containsTheSixFinanceModels() {
        let names = Set(ModelContainerFactory.schema.entities.map(\.name))
        let expected: Set<String> = ["FinanceAccountRecord", "FinanceBalanceRecord", "FinanceRecurringRecord",
                                     "FinancePlannedItemRecord", "FinanceGoalRecord", "FinanceCalculationRecord"]
        #expect(expected.isSubset(of: names))
    }

    // MARK: Round trip

    @Test func everyModel_roundTripsAllFields() throws {
        let context = container.mainContext
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let accountID = UUID(), goalID = UUID()

        let account = FinanceAccountRecord(name: "Tagesgeld", kind: .savings, createdAt: created)
        account.id = accountID
        account.countsAsLiquid = false
        account.sortIndex = 7
        account.isArchived = true
        account.note = "Notiz"
        context.insert(account)

        let balance = FinanceBalanceRecord(accountID: accountID, dayKey: "2026-12-01", amountCents: -123_456, createdAt: created)
        context.insert(balance)

        let recurring = FinanceRecurringRecord(title: "Miete", direction: .saving, amountCents: 95_050, createdAt: created)
        recurring.intervalMonths = 3
        recurring.anchorDayKey = "2026-01-31"
        recurring.endDayKey = "2028-12-31"
        recurring.adjustBasisPointsPerYear = -250
        recurring.categoryRaw = FinanceCategory.housing.rawValue
        recurring.cancelByDayKey = "2027-06-30"
        recurring.cancelTaskKey = "local:task-1"
        recurring.goalID = goalID
        recurring.isPaused = true
        recurring.note = "Hinweis"
        context.insert(recurring)

        let bare = FinanceRecurringRecord(title: "Gehalt", direction: .income, amountCents: 300_000, createdAt: created)
        context.insert(bare)

        let planned = FinancePlannedItemRecord(title: "Reparatur", direction: .expense, amountCents: 45_000, dayKey: "2027-02-14",
                                               createdAt: created)
        planned.isIncluded = false
        planned.note = "Auto"
        context.insert(planned)

        let goal = FinanceGoalRecord(title: "Urlaub", targetCents: 200_000, targetDayKey: "2027-07-01", createdAt: created)
        goal.id = goalID
        goal.savedCents = 12_345
        goal.accountID = accountID
        context.insert(goal)

        let payload = Data("{\"years\":10}".utf8)
        let calculation = FinanceCalculationRecord(kind: .loan, title: "Darlehen", parameters: payload, createdAt: created)
        calculation.parametersVersion = 2
        context.insert(calculation)
        try context.save()

        // A fresh context reads the saved rows, not the objects above.
        let fresh = ModelContext(container)
        let accounts = try fresh.fetch(FetchDescriptor<FinanceAccountRecord>())
        #expect(accounts.count == 1)
        let a = try #require(accounts.first)
        #expect(a.id == accountID && a.name == "Tagesgeld" && a.kind == .savings && a.countsAsLiquid == false)
        #expect(a.sortIndex == 7 && a.isArchived && a.note == "Notiz" && a.createdAt == created)

        let b = try #require(try fresh.fetch(FetchDescriptor<FinanceBalanceRecord>()).first)
        #expect(b.accountID == accountID && b.dayKey == "2026-12-01" && b.amountCents == -123_456 && b.createdAt == created)

        let recurrings = try fresh.fetch(FetchDescriptor<FinanceRecurringRecord>())
        let r = try #require(recurrings.first { $0.title == "Miete" })
        #expect(r.direction == .saving && r.amountCents == 95_050 && r.intervalMonths == 3 && r.anchorDayKey == "2026-01-31")
        #expect(r.endDayKey == "2028-12-31" && r.adjustBasisPointsPerYear == -250 && r.category == .housing)
        #expect(r.cancelByDayKey == "2027-06-30" && r.cancelTaskKey == "local:task-1" && r.goalID == goalID)
        #expect(r.isPaused && r.note == "Hinweis" && r.createdAt == created)
        // `nil` values stay `nil`.
        let n = try #require(recurrings.first { $0.title == "Gehalt" })
        #expect(n.endDayKey == nil && n.adjustBasisPointsPerYear == nil && n.cancelByDayKey == nil && n.cancelTaskKey == nil)
        #expect(n.goalID == nil && n.category == .other && !n.isPaused && n.intervalMonths == 1)

        let p = try #require(try fresh.fetch(FetchDescriptor<FinancePlannedItemRecord>()).first)
        #expect(p.title == "Reparatur" && p.direction == .expense && p.amountCents == 45_000 && p.dayKey == "2027-02-14")
        #expect(!p.isIncluded && p.note == "Auto" && p.createdAt == created)

        let g = try #require(try fresh.fetch(FetchDescriptor<FinanceGoalRecord>()).first)
        #expect(g.id == goalID && g.title == "Urlaub" && g.targetCents == 200_000 && g.targetDayKey == "2027-07-01")
        #expect(g.savedCents == 12_345 && g.accountID == accountID && g.createdAt == created)

        let c = try #require(try fresh.fetch(FetchDescriptor<FinanceCalculationRecord>()).first)
        #expect(c.kind == .loan && c.title == "Darlehen" && c.parametersVersion == 2 && c.parameters == payload && c.createdAt == created)
    }

    @Test func models_haveDefaultsForEveryField() {
        let account = FinanceAccountRecord(name: "", kind: .checking, createdAt: .distantPast)
        #expect(account.countsAsLiquid && account.sortIndex == 0 && !account.isArchived && account.note.isEmpty)
        let calculation = FinanceCalculationRecord(kind: .savingsPlan, title: "", parameters: Data(), createdAt: .distantPast)
        #expect(calculation.parametersVersion == 1)
        // Unreadable raw values fall back instead of crashing.
        account.kindRaw = "unknown"
        #expect(account.kind == .other)
    }

    // MARK: Settings

    @Test func settings_defaults() throws {
        let settings = try AppSettings.current(in: container.mainContext)
        #expect(settings.financeEnabled == false)
        #expect(settings.financeIntroShown == false)
        #expect(settings.financeEncryptionPromptShown == false)
        #expect(settings.financeLockEnabled == true)
        #expect(settings.financeInBackup == true)
        #expect(settings.financeVariableSpendingCents == 0)
        #expect(settings.financeVariableMarginPercent == 15)
        #expect(settings.financeBufferCents == 0)
        #expect(settings.financeCancelTaskOffered == true)
        #expect(settings.financeBalanceTaskOffered == true)
        #expect(settings.financeBalanceTaskKey == "")
        #expect(settings.financeTaxRateMilliPercent == 26_375)
        #expect(settings.financeTaxAllowanceCents == 100_000)
        #expect(settings.financeTaxPartialExemptionPercent == 30)
        #expect(settings.financeTaxValuesDayKey == "")
    }

    // MARK: Opening an old store

    @Test func storeOpenedWithTheOldSchema_reopensWithTheNewOne() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "finance-schema-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "store.sqlite")

        let oldTypes = ModelContainerFactory.baseModelTypes
        #expect(ModelContainerFactory.financeModelTypes.count == 6)
        #expect(oldTypes.count + 6 == ModelContainerFactory.modelTypes.count)

        do {
            let oldConfiguration = ModelConfiguration(schema: Schema(oldTypes), url: url, cloudKitDatabase: .none)
            let oldContainer = try ModelContainer(for: Schema(oldTypes), configurations: oldConfiguration)
            let task = LocalTask(title: "Alt", createdAt: testNow())
            oldContainer.mainContext.insert(task)
            try oldContainer.mainContext.save()
        }

        let newConfiguration = ModelConfiguration(schema: ModelContainerFactory.schema, url: url, cloudKitDatabase: .none)
        let newContainer = try ModelContainer(for: ModelContainerFactory.schema, configurations: newConfiguration)
        let context = newContainer.mainContext
        let tasks = try context.fetch(FetchDescriptor<LocalTask>())
        #expect(tasks.map(\.title) == ["Alt"])
        #expect(try context.fetch(FetchDescriptor<FinanceAccountRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<FinanceBalanceRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<FinanceRecurringRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<FinancePlannedItemRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<FinanceGoalRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<FinanceCalculationRecord>()).isEmpty)
    }
}
