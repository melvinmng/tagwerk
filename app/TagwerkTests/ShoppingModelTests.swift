import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct ShoppingModelTests {
    let container: ModelContainer
    let settings: AppSettings
    let store: InMemoryReminderStore
    let categories: ShoppingCategoryStore
    let model: ShoppingModel
    let now = testNow()

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        settings.shoppingListID = "shop"
        let now = self.now
        func day(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
        func item(_ id: String, _ title: String, list: String = "shop", notes: String? = nil, created: Date? = nil,
                  completed: Date? = nil) -> ReminderRecord {
            ReminderRecord(id: id, title: title, notes: notes, due: nil, ekPriority: 0, isCompleted: completed != nil,
                           listID: list, lastModified: nil, createdAt: created, completedAt: completed)
        }
        store = InMemoryReminderStore(
            lists: [ListInfo(id: "uni", title: "Uni", colorHex: nil, kind: .calDAV),
                    ListInfo(id: "shop", title: "Einkauf", colorHex: nil, kind: .calDAV)],
            records: [
                item("milk", "Milch", notes: "1", created: day(3)),
                item("bananas", "Bananen", created: day(2)),
                item("essay", "Seminararbeit", list: "uni"),
                item("eggs-new", "Eier", completed: day(1)),
                item("eggs-old", "Eier", completed: day(3)),
                item("rice", "Reis", completed: day(8)),
                item("foreign-done", "Abgabe", list: "uni", completed: day(1)),
            ],
            now: { now })
        categories = ShoppingCategoryStore(context: container.mainContext, settings: settings, now: { now })
        categories.seedIfNeeded()
        model = ShoppingModel(store: store, settings: settings, categories: categories, now: { now })
    }

    private func category(_ builtin: ShoppingBuiltinCategory) throws -> UUID {
        try #require(categories.categories().first { $0.builtinKey == builtin.rawValue }).id
    }

    @Test func reload_readsOpenAndRecentlyCompletedOfShoppingListOnly() async {
        await model.reload()
        #expect(model.state == .ready)
        #expect(model.listTitle == "Einkauf")
        #expect(model.openItems.map(\.name) == ["Bananen", "Milch"])
        #expect(model.openItems.last?.quantity == "1")
        #expect(model.completedItems.map(\.id) == ["eggs-new", "eggs-old"])
        #expect(model.sections.count == 2)
    }

    @Test func reload_keepsBothHalvesOfTheNewestReadOfTheSameList() async {
        await model.reload()
        var changes = 0
        model.onNamesChanged = { changes += 1 }
        store.records["milk"] = nil
        store.afterReadingCompletedReminders = { [store, model] in
            // A category refresh must still use the last complete read.
            model.refreshSections()
            #expect(model.openItems.map(\.id) == ["bananas", "milk"])
            store.records["eggs-new"]?.isCompleted = false
            store.records["eggs-new"]?.completedAt = nil
            await model.reload()
        }

        await model.reload()

        #expect(Set(model.openItems.map(\.id)) == ["bananas", "eggs-new"])
        #expect(model.completedItems.map(\.id) == ["eggs-old"])
        #expect(changes == 1)
    }

    @Test(arguments: [true, false], [true, false])
    func reload_ignoresLateResultsAfterSwitchingLists(duringOpenRead: Bool, reloadAgain: Bool) async {
        var changes = 0
        model.onNamesChanged = { changes += 1 }
        let switchList: @MainActor () async -> Void = { [store, settings, model] in
            store.beforeReadingOpenReminders = nil
            settings.shoppingListID = "uni"
            if reloadAgain { await model.reload() }
        }
        if duringOpenRead {
            store.beforeReadingOpenReminders = switchList
        } else {
            store.afterReadingCompletedReminders = switchList
        }

        await model.reload()

        #expect(model.state == .ready)
        #expect(model.listTitle == "Uni")
        #expect(model.openItems.map(\.id) == ["essay"])
        #expect(model.sections.flatMap(\.items).map(\.id) == ["essay"])
        #expect(model.completedItems.map(\.id) == ["foreign-done"])
        #expect(store.completedIntervals.count == (duringOpenRead ? 1 : 2))
        #expect(changes == 1)
    }

    @Test(arguments: [ShoppingModel.State.accessDenied, .noList, .listMissing], [true, false])
    func reload_staysEmptyWhenTheListBecomesUnavailable(expected: ShoppingModel.State, reloadAgain: Bool) async {
        await model.reload()
        store.afterReadingCompletedReminders = { [store, settings, model] in
            let lists = store.listInfos
            switch expected {
            case .accessDenied: store.accessState = .denied
            case .noList: settings.shoppingListID = nil
            case .listMissing: store.listInfos.removeAll()
            case .ready: Issue.record("Expected an unavailable list")
            }
            if reloadAgain {
                await model.reload()
                // Restoring availability alone must not revive the request that predated the clear.
                store.accessState = .fullAccess
                settings.shoppingListID = "shop"
                store.listInfos = lists
            }
        }

        await model.reload()
        model.refreshSections()

        #expect(model.state == expected)
        #expect(model.listTitle == nil)
        #expect(model.openItems.isEmpty && model.completedItems.isEmpty && model.sections.isEmpty)
    }

    @Test func shareTextRequiresCurrentAccessAndTheSameListEvenBeforeReload() async {
        let original = store.records
        await model.reload()
        #expect(model.shareText?.text == "Obst & Gemüse\n• Bananen\n\nKühlregal\n• 1 Milch")
        settings.shoppingLanguage = VoiceLanguage.english.rawValue
        #expect(model.shareText?.text == "Fruit & Vegetables\n• Bananen\n\nDairy & Chilled\n• 1 Milch")
        store.accessState = .denied
        #expect(model.shareText == nil)
        store.accessState = .fullAccess
        settings.shoppingListID = "uni"
        #expect(model.shareText == nil)
        #expect(store.records == original)
    }

    @Test func longDraftRetriesOnlyTheFailedQuantityAcrossBothEntryPoints() async throws {
        let lines = ["Äpfel", "Birnen", "Brot", "Butter", "2 Eier", "Käse", "Quark", "Joghurt", "Salz",
                     "Pfeffer", "Essig", "Öl", "Karotten", "Lauch", "Zwiebeln", "Gurken", "Paprika", "Trauben",
                     "Haferflocken", "Kaffee", "Tee", "1,5 kg Mehl", "2 Dosen Tomaten", "3 l Milch", "Brot",
                     "Bananen", "Honig", "Zitronen"]
        let text = lines.joined(separator: "\n")
        var share = ShareShoppingDraft(text: text)
        var draft = ShoppingInput.Draft(text, wasDictated: true)
        let submitted = draft
        let request = share.beginAdding(hasList: true)
        #expect(request == submitted.items && submitted.items.count == 28 && submitted.showsChips)
        store.failingSaveIDs = ["milk"]
        let report = await model.add(submitted.items)
        #expect(report.failedIndices == [23] && report.alreadyOnList == ["Brot", "Bananen"])
        #expect(report.added.count == 24 && report.reopened == ["Eier"])
        let remaining = draft.finish(submitted, report: report)
        #expect(remaining == 1)
        var stored: [String] = []
        let finished = share.completeAddition(failedIndices: report.failedIndices, errorMessage: report.errorMessage) { stored = $0 }
        #expect(!finished && stored == ["3 l Milch"] && draft.text == share.text)
        #expect(store.records.values.first { $0.title == "Mehl" }?.notes == "1,5 kg")
        #expect(store.records.values.first { $0.title == "Tomaten" }?.notes == "2 Dosen")
        store.failingSaveIDs = []
        let retry = share.beginAdding(hasList: true)
        let items = try #require(retry)
        let result = await model.add(items)
        let done = share.completeAddition(failedIndices: result.failedIndices, errorMessage: result.errorMessage) { _ in
            Issue.record("Unexpected checkpoint")
        }
        #expect(done && share.processed == 28 && store.createCount == 24)
        #expect(store.records["milk"]?.notes == "3 l")
        #expect(store.records.values.filter { $0.title == "Brot" }.count == 1)
    }

    @Test func losingAccessRetainsTheUnwrittenSuffix() async {
        let items = (1...100).map { ParsedItem(name: "Ware \($0)", quantity: nil) }
        let report = await model.add(items, progress: { _ in store.accessState = .denied })
        let written = report.added.count
        #expect(written > 0 && written < items.count && store.createCount == written)
        #expect(report.failedIndices == Array(written..<items.count))
        #expect(report.failed == items.dropFirst(written).map(\.name))
        store.accessState = .fullAccess
        let retry = await model.add(report.failedIndices.map { items[$0] })
        #expect(retry.failed.isEmpty && store.createCount == 100)
    }

    @Test func switchingListsDuringAnAddKeepsTheUnwrittenItemsForRetry() async {
        let items = (1...100).map { ParsedItem(name: "Ware \($0)", quantity: nil) }
        let report = await model.add(items, progress: { _ in settings.shoppingListID = "uni" })
        let written = report.added.count
        #expect(written > 0 && written < items.count && store.createCount == written)
        #expect(report.failedIndices == Array(written..<items.count))
        #expect(report.failed == items.dropFirst(written).map(\.name))
        #expect(store.records.values.filter { $0.title.hasPrefix("Ware ") }.allSatisfy { $0.listID == "shop" })
        settings.shoppingListID = "shop"
        let retry = await model.add(report.failedIndices.map { items[$0] })
        #expect(retry.failed.isEmpty && store.createCount == items.count)
    }

    @Test func overlappingRequestsCreateEachArticleOnce() async {
        let items = (1...100).map { ParsedItem(name: "Ware \($0)", quantity: nil) }
        let first = Task { await model.add(items) }
        let second = Task { await model.add(items) }
        let reports = await [first.value, second.value]
        #expect(reports.flatMap(\.added).count == 100 && store.createCount == 100)
        #expect(reports.flatMap(\.alreadyOnList).count == 100)
    }

    @Test func add_newItem_createsPlainReminderInShoppingList() async throws {
        let report = await model.add([ParsedItem(name: "Kaffee", quantity: "2 Packungen")])
        let record = try #require(store.records.values.first { $0.title == "Kaffee" })
        #expect(report.added == ["Kaffee"])
        #expect(record.listID == "shop" && record.notes == "2 Packungen" && record.due == nil && record.ekPriority == 0
                && record.recurrence == nil)
        #expect(model.openItems.contains { $0.name == "Kaffee" && $0.quantity == "2 Packungen" })
    }

    @Test func categoryNamesByItemID_nameTheSectionOfEachOpenItem_andSkipOther() async {
        store.records["screws"] = ReminderRecord(id: "screws", title: "Schrauben", notes: nil, due: nil, ekPriority: 0,
                                                 isCompleted: false, listID: "shop", lastModified: nil)
        await model.reload()
        let names = model.categoryNamesByItemID()
        #expect(names["milk"] == "Kühlregal")
        #expect(names["screws"] == nil)   // "Sonstiges" has no category name
        for item in model.openItems { #expect(names[item.id] == model.categoryName(of: item)) }
    }

    @Test(arguments: [true, false])
    func add_neverWritesAcrossAListSwitch(reloadFirst: Bool) async {
        await model.reload()
        if reloadFirst {
            store.afterReadingCompletedReminders = { [settings] in settings.shoppingListID = "uni" }
        } else {
            settings.shoppingListID = "uni"
        }
        let report = await model.add([ParsedItem(name: "Milch", quantity: "2")], reloadFirst: reloadFirst)
        #expect(report.failedIndices == [0])
        #expect(store.createCount == 0 && store.saveCount == 0)
        #expect(store.records["milk"]?.notes == "1")
    }

    @Test func add_afterAFreshLoad_skipsTheLeadingReload() async {
        await model.reload()
        let calls = store.openReminderCalls
        let report = await model.add([ParsedItem(name: "Kaffee", quantity: nil)], reloadFirst: false)
        #expect(report.added == ["Kaffee"])
        #expect(store.openReminderCalls == calls + 1)   // only the reload after writing
        let defaultCalls = store.openReminderCalls
        _ = await model.add([ParsedItem(name: "Tee", quantity: nil)])
        #expect(store.openReminderCalls == defaultCalls + 2)
    }

    @Test func checkOffSeveral_savesAllAndReloadsOnce() async {
        await model.reload()
        let calls = store.openReminderCalls
        let report = await model.checkOff(ids: ["milk", "essay", "bananas", "nope"])
        #expect(report.checkedOff == ["Milch", "Bananen"])
        #expect(report.notFound == ["essay", "nope"])
        #expect(store.records["milk"]?.isCompleted == true && store.records["bananas"]?.isCompleted == true)
        #expect(store.records["essay"]?.isCompleted == false)
        #expect(store.openReminderCalls == calls + 1)
        #expect(model.openItems.isEmpty)
    }

    @Test func add_openDuplicate_createsNothing_replacesQuantity() async {
        store.records["milk"]?.notes = "1 l"
        let report = await model.add(ShoppingInputParser.parse("2 l milch"))
        #expect(store.createCount == 0)
        #expect(store.records["milk"]?.notes == "2 l")
        #expect(report.alreadyOnList == ["Milch"])
        #expect(report.quantityChanges == [.init(name: "Milch", quantity: "2 l")])
        #expect(ShoppingInput.feedback(report, remainingCount: 0) == "Menge für Milch auf 2 l geändert")
    }

    @Test func add_sameOrMissingQuantity_reportsOnlyDuplicate() async {
        store.records["milk"]?.notes = " 1 l "
        for input in ["1 l Milch", "Milch"] {
            let report = await model.add(ShoppingInputParser.parse(input))
            #expect(report == ShoppingModel.AddReport(alreadyOnList: ["Milch"]))
            #expect(ShoppingInput.feedback(report, remainingCount: 0) == "Milch steht schon drauf")
            #expect(store.records["milk"]?.notes == "1 l")
            #expect(store.createCount == 0)
        }
    }

    @Test func add_repeatedQuantity_reportsOnlyLastSavedValue() async {
        let report = await model.add(ShoppingInputParser.parse("2 l Milch, 3 l Milch, Milch"))
        #expect(report.alreadyOnList == ["Milch", "Milch", "Milch"])
        #expect(ShoppingInput.feedback(report, remainingCount: 0) == "Menge für Milch auf 3 l geändert")
    }

    @Test func add_openItemWithLongNotes_keepsNotes() async {
        store.records["milk"]?.notes = "1\nnur Bio"
        let report = await model.add([ParsedItem(name: "Milch", quantity: "3")])
        #expect(store.records["milk"]?.notes == "1\nnur Bio")
        #expect(report == ShoppingModel.AddReport(alreadyOnList: ["Milch"]))
    }

    @Test func add_recentlyCompleted_reopensNewest() async {
        let report = await model.add([ParsedItem(name: "eier", quantity: "10")])
        #expect(store.records["eggs-new"]?.isCompleted == false)
        #expect(store.records["eggs-new"]?.notes == "10")
        #expect(store.records["eggs-old"]?.isCompleted == true)
        #expect(store.createCount == 0)
        #expect(report == ShoppingModel.AddReport(reopened: ["Eier"]))
        #expect(model.openItems.contains { $0.id == "eggs-new" })
    }

    @Test func add_completedOlderThanSevenDays_createsNew() async {
        let report = await model.add([ParsedItem(name: "Reis", quantity: nil)])
        #expect(report.added == ["Reis"])
        #expect(store.records["rice"]?.isCompleted == true)
        #expect(store.createCount == 1)
    }

    @Test func add_duplicateWithinOneInput_createsOne() async {
        let report = await model.add([ParsedItem(name: "Hefe", quantity: nil), ParsedItem(name: "hefe", quantity: nil),
                                      ParsedItem(name: "Hefe", quantity: "2")])
        #expect(store.records.values.filter { ShoppingName.key($0.title) == "hefe" }.count == 1)
        #expect(report.added == ["Hefe"] && report.alreadyOnList.count == 2)
        #expect(store.records.values.first { $0.title == "Hefe" }?.notes == "2")
    }

    @Test func add_reportsFailedPositionsForRetry() async {
        store.failingSaveIDs = ["milk"]
        let entries = ShoppingInputParser.entries("2 Milch und 3 Tee, 4 Milch")
        let report = await model.add(entries.map(\.item))
        #expect(report.failedIndices.map { entries[$0].source } == ["2 Milch", "4 Milch"])
        #expect(report.added == ["Tee"])
        #expect(report.quantityChanges.isEmpty && report.alreadyOnList.isEmpty)
        #expect(store.records["milk"]?.notes == "1")
    }

    @Test func add_listMissing_writesNothing() async {
        store.listInfos.removeAll { $0.id == "shop" }
        await model.reload()
        let report = await model.add([ParsedItem(name: "Kaffee", quantity: nil)])
        #expect(report.failedIndices == [0])
        #expect(model.state == .listMissing && store.createCount == 0 && report.failed == ["Kaffee"])
        #expect(report.errorMessage != nil)
        #expect(model.openItems.isEmpty && model.completedItems.isEmpty)
    }

    @Test func noList_stateNoList() async {
        settings.shoppingListID = nil
        await model.reload()
        #expect(model.state == .noList && model.openItems.isEmpty)
    }

    @Test func checkOff_completesWithoutDeleting_reopenRestores() async throws {
        await model.reload()
        try await model.checkOff(id: "milk")
        #expect(store.records["milk"]?.isCompleted == true)
        #expect(model.completedItems.first?.id == "milk")
        #expect(!model.openItems.contains { $0.id == "milk" })
        try await model.reopen(id: "milk")
        #expect(store.records["milk"]?.isCompleted == false)
        #expect(model.openItems.contains { $0.id == "milk" })
    }

    // MARK: Undo of a check-off

    /// The offers the model made, oldest first.
    private final class OfferLog {
        var offers: [ShoppingModel.UndoOffer] = []
    }

    private func logOffers() -> OfferLog {
        let log = OfferLog()
        model.onUndoOffered = { log.offers.append($0) }
        return log
    }

    @Test func checkOff_offersUndoWithTheNameOfTheItem() async throws {
        let log = logOffers()
        await model.reload()
        try await model.checkOff(id: "milk")
        #expect(log.offers.map(\.title) == ["Milch"])
    }

    @Test func undoCheckOff_reopensTheItemWhereItWas() async throws {
        store.records["joghurt"] = ReminderRecord(id: "joghurt", title: "Joghurt", notes: nil, due: nil, ekPriority: 0, isCompleted: false,
                                                  listID: "shop", lastModified: nil, createdAt: now.addingTimeInterval(-5 * 86_400))
        store.records["butter"] = ReminderRecord(id: "butter", title: "Butter", notes: nil, due: nil, ekPriority: 0, isCompleted: false,
                                                 listID: "shop", lastModified: nil, createdAt: now.addingTimeInterval(-1 * 86_400))
        let log = logOffers()
        await model.reload()
        let before = model.sections.map { $0.items.map(\.id) }
        let sectionName = model.categoryName(of: try #require(model.openItems.first { $0.id == "milk" }))
        try await model.checkOff(id: "milk")
        #expect(!model.openItems.contains { $0.id == "milk" })

        await model.undoCheckOff(token: try #require(log.offers.last).token)
        #expect(store.records["milk"]?.isCompleted == false)
        #expect(model.sections.map { $0.items.map(\.id) } == before, "same sections and same order inside them")
        #expect(model.categoryName(of: try #require(model.openItems.first { $0.id == "milk" })) == sectionName)
        #expect(!model.completedItems.contains { $0.id == "milk" })
        #expect(model.undoFailure == nil)
    }

    @Test func undoCheckOff_keepsTheQuantityAndTheNotes() async throws {
        let log = logOffers()
        await model.reload()
        try await model.checkOff(id: "milk")
        await model.undoCheckOff(token: try #require(log.offers.last).token)
        #expect(model.openItems.first { $0.id == "milk" }?.quantity == "1")
    }

    @Test func undoCheckOff_aSecondTapDoesNothing() async throws {
        let log = logOffers()
        await model.reload()
        try await model.checkOff(id: "milk")
        let token = try #require(log.offers.last).token
        await model.undoCheckOff(token: token)
        let saves = store.saveCount
        await model.undoCheckOff(token: token)
        #expect(store.saveCount == saves)
    }

    @Test func undoCheckOff_aNewerOfferReplacesTheOlderOne() async throws {
        let log = logOffers()
        await model.reload()
        try await model.checkOff(id: "milk")
        try await model.checkOff(id: "bananas")
        #expect(log.offers.map(\.title) == ["Milch", "Bananen"])
        await model.undoCheckOff(token: log.offers[0].token)
        #expect(store.records["milk"]?.isCompleted == true, "the first offer is void")
        await model.undoCheckOff(token: log.offers[1].token)
        #expect(store.records["bananas"]?.isCompleted == false && store.records["milk"]?.isCompleted == true)
    }

    @Test func expireUndo_endsTheOffer() async throws {
        let log = logOffers()
        await model.reload()
        try await model.checkOff(id: "milk")
        let token = try #require(log.offers.last).token
        model.expireUndo(token: token)
        await model.undoCheckOff(token: token)
        #expect(store.records["milk"]?.isCompleted == true)
        #expect(model.undoFailure == nil)
    }

    @Test func expireUndo_ofAnOlderOfferKeepsTheNewerOne() async throws {
        let log = logOffers()
        await model.reload()
        try await model.checkOff(id: "milk")
        try await model.checkOff(id: "bananas")
        model.expireUndo(token: log.offers[0].token)   // the capsule of the first one is replaced
        await model.undoCheckOff(token: log.offers[1].token)
        #expect(store.records["bananas"]?.isCompleted == false)
    }

    @Test func undoCheckOff_ofAnItemRemovedMeanwhileSaysSoAndWritesNothing() async throws {
        let log = logOffers()
        await model.reload()
        try await model.checkOff(id: "milk")
        try await model.delete(id: "milk")
        let saves = store.saveCount
        await model.undoCheckOff(token: try #require(log.offers.last).token)
        #expect(model.undoFailure == "Der Artikel ist nicht mehr auf der Liste.")
        #expect(store.saveCount == saves && store.records["milk"] == nil)
    }

    @Test func undoCheckOff_writeFailureIsReportedAndTheItemStaysChecked() async throws {
        let log = logOffers()
        await model.reload()
        try await model.checkOff(id: "milk")
        store.failingSaveIDs = ["milk"]
        await model.undoCheckOff(token: try #require(log.offers.last).token)
        #expect(model.undoFailure == "save failed")
        #expect(store.records["milk"]?.isCompleted == true)
        #expect(model.completedItems.contains { $0.id == "milk" })
    }

    @Test func undoCheckOff_anItemOpenAgainMeanwhileStaysOpenWithoutAWrite() async throws {
        let log = logOffers()
        await model.reload()
        try await model.checkOff(id: "milk")
        try await model.reopen(id: "milk")
        let saves = store.saveCount
        await model.undoCheckOff(token: try #require(log.offers.last).token)
        #expect(store.saveCount == saves && store.records["milk"]?.isCompleted == false && model.undoFailure == nil)
    }

    @Test func checkOff_failureOffersNothing() async {
        let log = logOffers()
        await model.reload()
        store.failingSaveIDs = ["milk"]
        await #expect(throws: TaskWriteError.self) { try await model.checkOff(id: "milk") }
        await #expect(throws: TaskWriteError.notFound) { try await model.checkOff(id: "essay") }
        #expect(log.offers.isEmpty)
    }

    @Test func checkOff_ofAnItemThatIsCompletedAlreadyOffersNothing() async throws {
        let log = logOffers()
        await model.reload()
        let saves = store.saveCount
        try await model.checkOff(id: "eggs-new")
        #expect(store.saveCount == saves)
        #expect(log.offers.isEmpty)
    }

    @Test func checkOffSeveral_offersNothing() async {
        let log = logOffers()
        await model.reload()
        _ = await model.checkOff(ids: ["milk", "bananas"])
        #expect(log.offers.isEmpty, "the assistant and the shortcuts report their own result")
    }

    @Test func checkOff_reminderOutsideShoppingList_throwsNotFound() async {
        await model.reload()
        await #expect(throws: TaskWriteError.notFound) { try await model.checkOff(id: "essay") }
        #expect(store.records["essay"]?.isCompleted == false)
        await #expect(throws: TaskWriteError.notFound) { try await model.delete(id: "essay") }
        #expect(store.records["essay"] != nil)
    }

    @Test func update_changesNameAndQuantity_butNotLongNotes() async throws {
        await model.reload()
        try await model.update(id: "milk", name: " Hafermilch ", quantity: "2 Packungen")
        #expect(store.records["milk"]?.title == "Hafermilch" && store.records["milk"]?.notes == "2 Packungen")
        try await model.update(id: "milk", name: "Hafermilch", quantity: " ")
        #expect(store.records["milk"]?.notes == nil)
        store.records["bananas"]?.notes = "6\nreif"
        try await model.update(id: "bananas", name: "Bio-Bananen", quantity: "3")
        #expect(store.records["bananas"]?.title == "Bio-Bananen" && store.records["bananas"]?.notes == "6\nreif")
    }

    @Test func editor_detectsChangesToEachEditableFieldAndClearsAfterReverting() async throws {
        await model.reload()
        let item = try #require(model.openItems.first { $0.id == "bananas" })
        let editor = ShoppingItemEditor(model: model, item: item)
        let initialCategoryID = editor.categoryID
        #expect(!editor.hasChanges)

        editor.name = "Bio-Bananen"
        #expect(editor.hasChanges)
        editor.name = item.name
        #expect(!editor.hasChanges)

        editor.quantity = "2"
        #expect(editor.hasChanges)
        editor.quantity = ""
        #expect(!editor.hasChanges)

        editor.categoryID = try category(.household)
        #expect(editor.hasChanges)
        editor.categoryID = initialCategoryID
        #expect(!editor.hasChanges)
    }

    @Test(arguments: [true, false])
    func editor_rejectsExternalTitleOrQuantityChangesOnSaveAndDelete(titleChanged: Bool) async throws {
        await model.reload()
        let item = try #require(model.openItems.first { $0.id == "milk" })
        let editor = ShoppingItemEditor(model: model, item: item)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let originalAssignments = categories.assignments()
        let produce = try category(.produce)
        editor.categoryID = produce
        if titleChanged {
            editor.quantity = "3"
            store.records[item.id]?.title = "MILCH"
        } else {
            editor.name = "Hafermilch"
            store.records[item.id]?.notes = "2"
            await model.reload()
        }
        let external = try #require(store.records[item.id])
        let conflict = String(localized: "Der Artikel wurde geändert. Kopiere deine Änderungen und öffne den Artikel erneut.")

        #expect(await !editor.save())
        #expect(editor.errorMessage == conflict)
        #expect(await !editor.delete(undo: undo))
        #expect(editor.errorMessage == conflict)
        #expect(editor.canSave && editor.hasChanges && editor.categoryID == produce)
        #expect(editor.name == (titleChanged ? item.name : "Hafermilch"))
        #expect(editor.quantity == (titleChanged ? "3" : "1"))
        #expect(store.saveCount == 0 && store.records[item.id] == external)
        #expect(categories.assignments() == originalAssignments)
        #expect(undo.notice == nil)
    }

    @Test func editor_categoryOnlySaveRequiresAnUnchangedReminder() async throws {
        await model.reload()
        let item = try #require(model.openItems.first { $0.id == "milk" })
        let editor = ShoppingItemEditor(model: model, item: item)
        let original = try #require(store.records[item.id])
        let originalAssignments = categories.assignments()
        let produce = try category(.produce)
        editor.categoryID = produce

        store.records[item.id]?.title = "Hafermilch"
        #expect(await !editor.save())
        #expect(categories.assignments() == originalAssignments)
        store.records[item.id] = nil
        await model.reload()
        #expect(await !editor.save())
        #expect(editor.errorMessage == String(localized: "Der Artikel ist nicht mehr auf der Liste."))
        #expect(editor.canSave && editor.hasChanges && editor.categoryID == produce)
        #expect(categories.assignments() == originalAssignments)

        store.records[item.id] = original
        await model.reload()
        #expect(await editor.save())
        #expect(editor.errorMessage == nil && !editor.canEdit)
        #expect(categories.assignments()[ShoppingName.key(item.name)]?.categoryID == produce)
        #expect(store.saveCount == 0)
    }

    @Test func editor_protectsAdditionalNoteLinesEvenWhenTheQuantityIsUnchanged() async throws {
        store.records["milk"]?.notes = "1\nOriginal"
        await model.reload()
        let item = try #require(model.openItems.first { $0.id == "milk" })
        let editor = ShoppingItemEditor(model: model, item: item)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        store.records[item.id]?.notes = "1\nUpdated"
        await model.reload()

        #expect(await !editor.delete(undo: undo))
        #expect(undo.notice == nil && store.records[item.id]?.notes == "1\nUpdated")
    }

    @Test func editor_keepsDraftAfterFailedSaveAndRetriesOnce() async throws {
        await model.reload()
        let item = try #require(model.openItems.first { $0.id == "milk" })
        let editor = ShoppingItemEditor(model: model, item: item)
        let produce = try category(.produce)
        let originalAssignments = categories.assignments()
        editor.name = "Hafermilch"
        editor.quantity = "2 Packungen"
        editor.categoryID = produce
        store.failingSaveIDs.insert(item.id)

        #expect(await !editor.save())
        #expect(editor.errorMessage == String(localized: "Speichern fehlgeschlagen. Bitte erneut versuchen."))
        #expect(editor.canSave && editor.hasChanges)
        #expect(editor.name == "Hafermilch" && editor.quantity == "2 Packungen" && editor.categoryID == produce)
        #expect(store.records[item.id]?.title == item.name && store.records[item.id]?.notes == item.quantity)
        #expect(store.saveCount == 0)
        #expect(categories.assignments() == originalAssignments)

        store.failingSaveIDs.remove(item.id)
        #expect(await editor.save())
        #expect(editor.errorMessage == nil)
        #expect(store.records[item.id]?.title == "Hafermilch" && store.records[item.id]?.notes == "2 Packungen")
        #expect(categories.assignments()[ShoppingName.key("Hafermilch")]?.categoryID == produce)
        #expect(categories.assignments()[ShoppingName.key(item.name)] == originalAssignments[ShoppingName.key(item.name)])
        #expect(await !editor.save())
        #expect(store.saveCount == 1 && store.createCount == 0)
    }

    @Test func editor_rechecksAccessAndListBeforeSavingACorrectedDraft() async throws {
        await model.reload()
        let item = try #require(model.openItems.first { $0.id == "milk" })
        let editor = ShoppingItemEditor(model: model, item: item)
        editor.quantity = "2"
        store.accessState = .denied
        #expect(await !editor.save())
        #expect(editor.errorMessage == String(localized: "Kein Zugriff auf Erinnerungen"))

        editor.quantity = "3"
        store.accessState = .fullAccess
        store.records[item.id]?.listID = "uni"
        #expect(await !editor.save())
        #expect(editor.errorMessage == String(localized: "Der Artikel ist nicht mehr auf der Liste."))
        #expect(editor.canSave && editor.quantity == "3")
        #expect(store.saveCount == 0 && store.records[item.id]?.notes == item.quantity)

        store.records[item.id]?.listID = "shop"
        #expect(await editor.save())
        #expect(store.saveCount == 1 && store.records[item.id]?.notes == "3")
        #expect(editor.errorMessage == nil)
    }

    @Test func editor_blocksSaveAndDeleteWhileReloadingAfterWrite() async throws {
        store.records["bananas"]?.notes = "6\nreif"
        await model.reload()
        let item = try #require(model.openItems.first { $0.id == "bananas" })
        #expect(item.hasLongNotes)
        let editor = ShoppingItemEditor(model: model, item: item)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        editor.name = "Bio-Bananen"
        store.beforeReadingOpenReminders = { [store] in
            store.beforeReadingOpenReminders = nil
            #expect(!editor.canEdit)
            #expect(!editor.canSave)
            #expect(await !editor.save())
            #expect(await !editor.delete(undo: undo))
        }

        #expect(await editor.save())
        #expect(store.beforeReadingOpenReminders == nil)
        #expect(store.records[item.id]?.title == "Bio-Bananen" && store.records[item.id]?.notes == "6\nreif")
        #expect(store.saveCount == 1)
        #expect(undo.notice == nil)
    }

    @Test func editor_keepsDeleteFailureLocalAndStillOffersUndoOnSuccess() async throws {
        defer { withExtendedLifetime(container) {} }
        await model.reload()
        let item = try #require(model.openItems.first { $0.id == "milk" })
        let editor = ShoppingItemEditor(model: model, item: item)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        editor.name = "Hafermilch"
        store.failingDeleteIDs.insert(item.id)

        #expect(await !editor.delete(undo: undo))
        #expect(editor.canEdit && editor.hasChanges && editor.name == "Hafermilch")
        #expect(editor.errorMessage == String(localized: "Löschen fehlgeschlagen. Bitte erneut versuchen."))
        #expect(undo.notice == nil && store.records[item.id] != nil)

        store.failingDeleteIDs.remove(item.id)
        #expect(await editor.delete(undo: undo))
        #expect(editor.errorMessage == nil)
        #expect(undo.notice != nil && store.records[item.id] == nil)
        undo.perform()
        let refresh = try #require(model.reloadAfterDeletionUndo)
        await refresh.value
        #expect(model.openItems.contains { $0.name == item.name && $0.quantity == item.quantity })
    }

    @Test(arguments: ["milk", "bananas", "eggs-new", "eggs-old"])
    func delete_removesTheReminderAndUndoReloadsItsSection(id: String) async throws {
        defer { withExtendedLifetime(container) {} }
        await model.reload()
        let original = try #require(store.records[id])
        let ids = Set(store.records.keys)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        try await model.delete(id: id, undo: undo)
        #expect(store.records[id] == nil)
        #expect(!(model.openItems + model.completedItems).contains { $0.id == id })
        undo.perform()
        let refresh = try #require(model.reloadAfterDeletionUndo)
        await refresh.value
        let newIDs = Set(store.records.keys).subtracting(ids)
        #expect(newIDs.count == 1)
        let newID = try #require(newIDs.first)
        let restored = try #require(store.records[newID])
        #expect(restored.listID == original.listID)
        #expect(restored.title == original.title)
        #expect(restored.notes == original.notes)
        #expect(restored.isCompleted == original.isCompleted)
        #expect(model.completedItems.contains { $0.id == newID } == original.isCompleted)
        #expect(model.openItems.contains { $0.id == newID } == !original.isCompleted)
    }

    // MARK: Clearing (#156)

    @Test func allCompletedCount_countsBeyondWindow() async {
        await model.reload()
        #expect(model.completedItems.count == 2)
        // "Reis" was completed eight days ago and is not shown under "Erledigt", but it counts.
        let total = await model.allCompletedCount()
        #expect(total == 3)
    }

    @Test func clearListConfirmationUsesFreshIDsAndKeepsLaterAdditions() async throws {
        await model.reload()
        let early = try store.create(title: "Milch", notes: nil, due: nil, ekPriority: 0, listID: "shop", recurrence: nil)
        let plan = try #require(await model.prepareDeletion(.entireList, in: "shop"))
        #expect(plan.listID == "shop")
        #expect(plan.completedCount == 3)
        #expect(plan.itemIDs == ["milk", "bananas", "eggs-new", "eggs-old", "rice", early.id])
        let late = try store.create(title: "Milch", notes: nil, due: nil, ekPriority: 0, listID: "shop", recurrence: nil)
        let done = try store.create(title: "Brot", notes: nil, due: nil, ekPriority: 0, listID: "shop", recurrence: nil)
        try await model.checkOff(id: done.id)
        #expect(plan.count == 6)
        #expect(await model.remove(plan) == .init(deleted: 6))
        #expect(Set(store.records.keys) == [late.id, done.id, "essay", "foreign-done"])
    }

    @Test func completedConfirmationProtectsReopenedAndNewlyCompletedItems() async throws {
        await model.reload()
        let plan = try #require(await model.prepareDeletion(.completed, in: "shop"))
        #expect(plan.itemIDs == ["eggs-new", "eggs-old", "rice"])
        try await model.reopen(id: "eggs-old")
        try await model.checkOff(id: "milk")
        #expect(plan.count == 3)
        #expect(await model.remove(plan) == .init(deleted: 2, skipped: 1))
        #expect(store.records["eggs-old"]?.isCompleted == false)
        #expect(store.records["milk"]?.isCompleted == true)
        #expect(store.records["rice"] == nil && store.records["eggs-new"] == nil)
    }

    @Test func confirmationUndoRestoresOnlySuccessfulDeletesWithTheirLatestFields() async throws {
        defer { withExtendedLifetime(container) {} }
        await model.reload()
        let plan = try #require(await model.prepareDeletion(.entireList, in: "shop"))
        store.records["milk"]?.listID = "uni"
        store.records["bananas"] = nil
        store.failingDeleteIDs = ["eggs-new", "eggs-old"]
        store.records["rice"]?.notes = "2 kg"
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        #expect(await model.remove(plan, undo: undo) == .init(deleted: 1, skipped: 2, failed: 2))
        #expect(undo.notice?.title == "Reis")
        #expect(store.records["milk"]?.listID == "uni")
        #expect(store.records["eggs-new"] != nil && store.records["eggs-old"] != nil)
        undo.perform()
        let refresh = try #require(model.reloadAfterDeletionUndo)
        await refresh.value
        #expect(store.createCount == 1)
        #expect(store.records.values.contains { $0.title == "Reis" && $0.notes == "2 kg" && $0.isCompleted })
    }

    @Test func deletionRequiresTheVisibleListToMatchTheSelection() async {
        await model.reload()
        let original = store.records
        settings.shoppingListID = "uni"
        #expect(await model.prepareDeletion(.entireList, in: "uni") == nil)
        #expect(await model.prepareDeletion(.completed, in: "shop") == nil)
        #expect(await model.clearList() == .init())
        #expect(await model.removeAllCompleted() == .init())
        #expect(store.records == original)
    }

    @Test func listSwitchWhilePreparingCancelsTheQuestion() async {
        await model.reload()
        store.beforeReadingOpenReminders = { [settings] in settings.shoppingListID = "uni" }
        #expect(await model.prepareDeletion(.entireList, in: "shop") == nil)
    }

    @Test(arguments: [ShoppingModel.DeletionScope.entireList, .completed])
    func listSwitchAfterConfirmationWasPreparedCancelsDeletion(scope: ShoppingModel.DeletionScope) async throws {
        await model.reload()
        let plan = try #require(await model.prepareDeletion(scope, in: "shop"))
        settings.shoppingListID = "uni"
        store.records["rice"]?.listID = "uni"
        await model.reload()
        let original = store.records
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        #expect(await model.remove(plan, undo: undo) == .init(skipped: plan.count))
        #expect(store.records == original)
        #expect(undo.notice == nil)
    }

    @Test func confirmationRequiresContinuedAccessToTheList() async throws {
        await model.reload()
        let plan = try #require(await model.prepareDeletion(.entireList, in: "shop"))
        let original = store.records
        store.accessState = .denied
        #expect(await model.remove(plan) == .init(skipped: plan.count))
        store.accessState = .fullAccess
        store.listInfos.removeAll { $0.id == "shop" }
        #expect(await model.remove(plan) == .init(skipped: plan.count))
        #expect(store.records == original)
    }

    @Test(arguments: [true, false])
    func undoBulkRemovalRestoresOnlyDeletedItemsAndPreservesHistory(completedOnly: Bool) async throws {
        defer { withExtendedLifetime(container) {} }
        await model.reload()
        let before = Array(store.records.values)
        store.failingDeleteIDs = ["eggs-new"]
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        var refreshed = false
        let report: ShoppingModel.DeletionReport
        if completedOnly {
            report = await model.removeAllCompleted(undo: undo) { refreshed = true }
        } else {
            report = await model.clearList(undo: undo) { refreshed = true }
        }
        let removed = completedOnly ? 2 : 4
        #expect(report == .init(deleted: removed, failed: 1))
        #expect(undo.notice?.title == "\(removed) Artikel")
        #expect(store.records["eggs-new"] != nil)
        #expect(store.records["rice"] == nil)
        #expect((store.records["milk"] != nil) == completedOnly)
        undo.perform()
        let refresh = try #require(model.reloadAfterDeletionUndo)
        await refresh.value
        #expect(refreshed)
        #expect(store.createCount == removed)
        #expect(store.records.count == before.count)
        #expect(store.records["essay"] != nil && store.records["foreign-done"] != nil)
        for item in before {
            #expect(store.records.values.contains { $0.listID == item.listID && $0.title == item.title
                && $0.notes == item.notes && $0.completedAt == item.completedAt && $0.isCompleted == item.isCompleted })
        }
        #expect(model.openItems.map(\.name) == ["Bananen", "Milch"])
        #expect(model.completedItems.map(\.name) == ["Eier", "Eier"])
        #expect(undo.notice == nil)
    }

    @Test(arguments: [ShoppingModel.DeletionScope.entireList, .completed])
    func failedRemovalPreservesPreviousUndoAndLaterAdditions(scope: ShoppingModel.DeletionScope) async throws {
        await model.reload()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        try await model.delete(id: "milk", undo: undo)
        let offer = try #require(undo.notice?.id)
        let plan = try #require(await model.prepareDeletion(scope, in: "shop"))
        store.failingDeleteIDs = plan.itemIDs
        let late = try store.create(title: "Reis", notes: nil, due: nil, ekPriority: 0, listID: "shop", recurrence: nil)
        try await model.checkOff(id: late.id)
        let before = store.records
        #expect(await model.remove(plan, undo: undo) == .init(failed: plan.count))
        #expect(store.records == before)
        #expect(undo.notice?.id == offer)
    }

    @Test func emptyRemovalDoesNotReplaceAnUndoOffer() async throws {
        await model.reload()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        _ = await model.removeAllCompleted(undo: undo)
        let offer = try #require(undo.notice?.id)
        let secondReport = await model.removeAllCompleted(undo: undo)
        #expect(secondReport == .init())
        #expect(undo.notice?.id == offer)
    }

    @Test func undoCannotRestoreToAnotherList() async throws {
        defer { withExtendedLifetime(container) {} }
        await model.reload()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        try await model.delete(id: "milk", undo: undo)
        settings.shoppingListID = "uni"
        store.defaultList = "uni"
        undo.perform()
        let refresh = try #require(model.reloadAfterDeletionUndo)
        await refresh.value
        #expect(model.undoFailure != nil)
        #expect(store.createCount == 0)
    }

    @Test(arguments: [true, false])
    func removeAllCompleted_deletesOlderThanSevenDaysToo(reloadFirst: Bool) async {
        if reloadFirst { await model.reload() }
        let removed = await model.removeAllCompleted()
        #expect(removed == .init(deleted: 3))
        #expect(!store.records.values.contains { $0.listID == "shop" && $0.isCompleted })
        #expect(store.records["rice"] == nil)
        #expect(model.completedItems.isEmpty)
        let remaining = await model.allCompletedCount()
        #expect(remaining == 0)
    }

    @Test func removeAllCompleted_leavesOpenItems() async {
        await model.reload()
        await model.removeAllCompleted()
        #expect(store.records["milk"] != nil && store.records["bananas"] != nil)
        #expect(model.openItems.map(\.name) == ["Bananen", "Milch"])
    }

    @Test func clearList_deletesOpenAndCompleted() async {
        await model.reload()
        let cleared = await model.clearList()
        #expect(cleared == .init(deleted: 5))
        #expect(!store.records.values.contains { $0.listID == "shop" })
        #expect(model.state == .ready && model.openItems.isEmpty && model.completedItems.isEmpty && model.sections.isEmpty)
        // The list itself stays and takes new items.
        let report = await model.add([ParsedItem(name: "Kaffee", quantity: nil)])
        #expect(report.added == ["Kaffee"])
    }

    @Test func clearList_keepsCategoriesAndAssignments() async throws {
        await model.reload()
        let household = try category(.household)
        model.setCategory(household, forItemID: "milk")
        let categoryCount = categories.categories().count
        let assignmentCount = categories.assignments().count
        await model.clearList()
        #expect(categories.categories().count == categoryCount && categories.assignments().count == assignmentCount)
        // A new item of that name lands in the remembered category.
        _ = await model.add([ParsedItem(name: "Milch", quantity: nil)])
        #expect(model.sections.first { $0.categoryID == household }?.items.map(\.name) == ["Milch"])
    }

    @Test func clearList_neverTouchesOtherLists() async {
        await model.reload()
        await model.clearList()
        await model.removeAllCompleted()
        #expect(store.records["essay"] != nil && store.records["foreign-done"] != nil)
        #expect(store.records.values.filter { $0.listID == "uni" }.count == 2)
    }

    @Test func clearList_withoutAList_deletesNothing() async {
        settings.shoppingListID = nil
        let cleared = await model.clearList()
        let removed = await model.removeAllCompleted()
        let counted = await model.allCompletedCount()
        #expect(cleared == .init() && removed == .init() && counted == 0)
        #expect(store.records.count == 7)
    }

    @Test func setCategory_appliesToEveryItemOfThatName() async throws {
        await model.reload()
        let household = try category(.household)
        model.setCategory(household, forItemID: "milk")
        #expect(model.sections.first { $0.categoryID == household }?.items.map(\.name) == ["Milch"])
        #expect(model.categoryID(of: try #require(model.openItems.first { $0.id == "milk" })) == household)
        try await model.delete(id: "milk")
        _ = await model.add([ParsedItem(name: "MILCH", quantity: nil)])
        #expect(model.sections.first { $0.categoryID == household }?.items.map(\.name) == ["MILCH"])
    }

    @Test func refreshSections_followsDeletedCategory() async throws {
        await model.reload()
        categories.delete(try category(.chilled))
        model.refreshSections()
        #expect(model.sections.last?.categoryID == nil)
        #expect(model.sections.last?.items.map(\.name) == ["Milch"])
    }

    @Test func noAccess_stateAccessDenied() async {
        store.accessState = .denied
        await model.reload()
        #expect(model.state == .accessDenied && model.openItems.isEmpty)
        let report = await model.add([ParsedItem(name: "Kaffee", quantity: nil)])
        #expect(report.failed == ["Kaffee"] && store.createCount == 0)
    }

    @Test func environment_setShoppingList_loadsTheModel() async throws {
        let environment = try AppEnvironment(modelContainer: ModelContainerFactory.make(inMemory: true),
                                             notificationCenter: FakeNotificationCenter(), health: FakeHealthStore(),
                                             reminderStore: store)
        #expect(environment.shopping.state == .noList)
        await environment.setShoppingList("shop")
        #expect(environment.shopping.state == .ready)
        #expect(environment.shopping.openItems.count == 2)
    }
}
