import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct ShoppingCategoryStoreTests {
    let container: ModelContainer
    let settings: AppSettings
    let store: ShoppingCategoryStore

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        store = ShoppingCategoryStore(context: container.mainContext, settings: settings)
    }

    private func id(_ builtin: ShoppingBuiltinCategory) throws -> UUID {
        try #require(store.categories().first { $0.builtinKey == builtin.rawValue }).id
    }

    @Test func seed_createsTenBuiltinsInOrder_once() {
        store.seedIfNeeded()
        #expect(store.categories().map(\.builtinKey) == ShoppingBuiltinCategory.allCases.map(\.rawValue))
        #expect(store.categories().map(\.sortIndex) == Array(0..<10))
        #expect(store.categories().first?.name == "Obst & Gemüse")
        #expect(settings.shoppingCategoriesSeeded)
        store.delete(store.categories()[0].id)
        store.seedIfNeeded()
        #expect(store.categories().count == 9)
    }

    @Test func builtinNames_followTheShoppingLanguage_renamedOnesStay() throws {
        store.seedIfNeeded()
        try store.rename(try id(.chilled), to: "Milchprodukte")
        settings.shoppingLanguage = VoiceLanguage.english.rawValue
        #expect(store.categories().first?.name == "Fruit & Vegetables")
        #expect(store.categories().first { $0.builtinKey == "chilled" }?.name == "Milchprodukte")
        #expect(store.otherName() == "Other")
        settings.shoppingLanguage = VoiceLanguage.german.rawValue
        #expect(store.categories().first?.name == "Obst & Gemüse")
        #expect(store.otherName() == "Sonstiges")
    }

    @Test func builtinsStoredInEnglish_showInGerman_whenTheShoppingListIsGerman() {
        // Categories seeded while the app ran in English keep their English names in the store.
        for (index, builtin) in ShoppingBuiltinCategory.allCases.enumerated() {
            container.mainContext.insert(ShoppingCategory(name: builtin.name(in: .english), sortIndex: index,
                                                          builtinKey: builtin.rawValue))
        }
        settings.shoppingCategoriesSeeded = true
        settings.shoppingLanguage = VoiceLanguage.german.rawValue
        #expect(store.categories().map(\.name) == ShoppingBuiltinCategory.allCases.map { $0.name(in: .german) })
        #expect(store.categories().first?.name == "Obst & Gemüse")
        #expect(store.otherName() == "Sonstiges")
    }

    @Test func add_rejectsTheShownNameOfATranslatedBuiltin() throws {
        store.seedIfNeeded()
        settings.shoppingLanguage = VoiceLanguage.english.rawValue
        #expect(throws: ShoppingCategoryRules.NameError.duplicate) { try store.add(name: "drinks") }
        #expect(throws: ShoppingCategoryRules.NameError.duplicate) { try store.add(name: "Getränke") }
        try store.rename(try id(.drinks), to: "Drinks")
        #expect(store.categories().first { $0.builtinKey == "drinks" }?.name == "Drinks")
    }

    @Test func add_appendsAndValidates() throws {
        store.seedIfNeeded()
        #expect(try store.add(name: " Tierbedarf ").sortIndex == 10)
        #expect(store.categories().last?.name == "Tierbedarf")
        #expect(throws: ShoppingCategoryRules.NameError.duplicate) { try store.add(name: "tierbedarf") }
        #expect(store.categories().count == 11)
    }

    @Test func add_stopsAtThirtyCategories() throws {
        for index in 1...30 { try store.add(name: "K\(index)") }
        #expect(throws: ShoppingCategoryRules.NameError.limitReached) { try store.add(name: "Zu viel") }
    }

    @Test func rename_keepsBuiltinKey_andAllowsOwnNameWithOtherCase() throws {
        store.seedIfNeeded()
        let chilled = try id(.chilled)
        try store.rename(chilled, to: "Milchprodukte")
        #expect(store.categories().first { $0.id == chilled }?.name == "Milchprodukte")
        #expect(store.categories().first { $0.id == chilled }?.builtinKey == "chilled")
        try store.rename(chilled, to: "MILCHPRODUKTE")
        #expect(store.categories().first { $0.id == chilled }?.name == "MILCHPRODUKTE")
        #expect(throws: ShoppingCategoryRules.NameError.duplicate) { try store.rename(chilled, to: "getränke") }
    }

    @Test func move_rewritesSortIndex() {
        store.seedIfNeeded()
        store.move(fromOffsets: IndexSet(integer: 9), toOffset: 0)
        #expect(store.categories().map(\.builtinKey).prefix(2) == ["care", "produce"])
        #expect(store.categories().map(\.sortIndex) == Array(0..<10))
        store.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(store.categories().map(\.builtinKey).prefix(3) == ["produce", "bakery", "care"])
    }

    @Test func delete_removesAssignmentsOfThatCategoryOnly() throws {
        store.seedIfNeeded()
        let chilled = try id(.chilled), drinks = try id(.drinks)
        store.assign(nameKey: "milch", to: chilled, manual: true)
        store.assign(nameKey: "saft", to: drinks, manual: true)
        store.assign(nameKey: "schrauben", to: nil, manual: true)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        #expect(store.delete(chilled, undo: undo))
        #expect(store.categories().count == 9)
        #expect(Set(store.assignments().keys) == ["saft", "schrauben"])
        undo.perform()
        #expect(try id(.chilled) == chilled)
        #expect(undo.notice?.caption.key == "Kategorie wiederhergestellt")
        #expect(undo.notice?.title == "Kühlregal")
        #expect(store.assignments()["milch"]?.categoryID == chilled)
    }

    @Test func undoCategoryDeletion_countsLaterAssignmentsIncludingOther_andRestoresFreeKeys() throws {
        store.seedIfNeeded()
        let chilled = try id(.chilled), drinks = try id(.drinks)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        store.assign(nameKey: "milch", to: chilled, manual: true)
        store.assign(nameKey: "käse", to: chilled, manual: true)
        store.assign(nameKey: "quark", to: chilled, manual: false)
        var refreshes = 0
        let deleted = store.delete(chilled, undo: undo) { refreshes += 1 }
        #expect(deleted)
        store.assign(nameKey: "milch", to: drinks, manual: true)
        store.assign(nameKey: "käse", to: nil, manual: true)
        undo.perform()
        #expect(try id(.chilled) == chilled)
        #expect(store.assignments()["milch"] == ShoppingAssignmentInfo(categoryID: drinks, isManual: true))
        #expect(store.assignments()["käse"] == ShoppingAssignmentInfo(categoryID: nil, isManual: true))
        #expect(store.assignments()["quark"] == ShoppingAssignmentInfo(categoryID: chilled, isManual: false))
        #expect(refreshes == 1)
        #expect(undo.notice?.title == "Übersprungene Zuordnungen: 2")
        #expect(undo.notice?.showsAction == false)
    }

    @Test func undoCategoryDeletion_reportsTakenNameWithoutRestoringAssignments() throws {
        let category = try store.add(name: "Tierbedarf")
        store.assign(nameKey: "futter", to: category.id, manual: true)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        #expect(store.delete(category.id, undo: undo))
        let replacement = try store.add(name: "TIERBEDARF")
        let revision = store.revision
        undo.perform()
        #expect(store.revision == revision)
        #expect(store.categories() == [replacement])
        #expect(store.assignments().isEmpty)
        #expect(undo.notice?.title == "Diese Kategorie gibt es schon.")
        #expect(undo.notice?.showsAction == false)
    }

    @Test func undoCategoryDeletion_checksTheCurrentTranslatedName() throws {
        store.seedIfNeeded()
        let drinks = try id(.drinks)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        #expect(store.delete(drinks, undo: undo))
        try store.add(name: "Drinks")
        settings.shoppingLanguage = VoiceLanguage.english.rawValue
        undo.perform()
        #expect(!store.categories().contains { $0.id == drinks })
        #expect(undo.notice?.title == "Diese Kategorie gibt es schon.")
    }

    @Test func failedCategoryDeletion_rollsBackBothRecordsWithoutOfferingUndo() throws {
        let category = try store.add(name: "Tierbedarf")
        store.assign(nameKey: "futter", to: category.id, manual: true)
        let failing = ShoppingCategoryStore(context: container.mainContext, settings: settings,
                                            saveCategoryChange: { _ in throw CocoaError(.fileWriteUnknown) })
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        #expect(failing.categories() == [category])
        settings.shoppingLanguage = VoiceLanguage.english.rawValue
        #expect(!failing.delete(category.id, undo: undo))
        #expect(settings.shoppingLanguage == VoiceLanguage.english.rawValue)
        #expect(undo.notice == nil)
        #expect(failing.revision == 0)
        #expect(failing.categories() == [category])
        #expect(failing.assignments()["futter"]?.categoryID == category.id)
        #expect(!container.mainContext.hasChanges)
    }

    @Test func failedCategoryRestore_rollsBackBothRecordsWithoutRefreshing() throws {
        let category = try store.add(name: "Tierbedarf")
        store.assign(nameKey: "futter", to: category.id, manual: true)
        var fail = false
        let failing = ShoppingCategoryStore(context: container.mainContext, settings: settings, saveCategoryChange: {
            if fail { throw CocoaError(.fileWriteUnknown) }
            try $0.save()
        })
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        var refreshed = false
        let deleted = failing.delete(category.id, undo: undo) { refreshed = true }
        #expect(deleted)
        fail = true
        undo.perform()
        #expect(!refreshed)
        #expect(failing.revision == 1)
        #expect(failing.categories().isEmpty)
        #expect(failing.assignments().isEmpty)
        #expect(!container.mainContext.hasChanges)
        #expect(undo.notice?.caption.key == "Kategorie nicht wiederhergestellt")
        #expect(undo.notice?.showsAction == false)
    }

    @Test func restoreBuiltins_appendsOnlyMissing_keepsRenamedAndCustom() throws {
        store.seedIfNeeded()
        store.delete(try id(.frozen))
        try store.rename(try id(.chilled), to: "Milchprodukte")
        try store.add(name: "Tierbedarf")
        let before = store.categories().count
        store.restoreBuiltins()
        #expect(store.categories().count == before + 1)
        #expect(store.categories().last?.builtinKey == "frozen")
        #expect(store.categories().contains { $0.name == "Milchprodukte" && $0.builtinKey == "chilled" })
        #expect(store.categories().contains { $0.name == "Tierbedarf" })
        store.restoreBuiltins()
        #expect(store.categories().count == before + 1)
    }

    @Test func assign_upsertsByNameKey_andAIDoesNotOverrideManual() throws {
        store.seedIfNeeded()
        let a = try id(.chilled), b = try id(.drinks)
        store.assign(nameKey: "milch", to: a, manual: true)
        store.assign(nameKey: "milch", to: b, manual: false)
        #expect(store.assignments()["milch"] == ShoppingAssignmentInfo(categoryID: a, isManual: true))
        store.assign(nameKey: "milch", to: b, manual: true)
        #expect(store.assignments().count == 1 && store.assignments()["milch"]?.categoryID == b)
        store.assign(nameKey: "reis", to: a, manual: false)
        store.assign(nameKey: "reis", to: b, manual: false)
        #expect(store.assignments()["reis"] == ShoppingAssignmentInfo(categoryID: b, isManual: false))
    }

    // MARK: Texts of the categories page

    @Test func deleteQuestion_namesOpenItemCount() {
        #expect(ShoppingCategoriesView.deleteQuestion(name: "Kühlregal", openCount: 3)
                == "„Kühlregal“ löschen? 3 Artikel werden neu einsortiert, meist unter „Sonstiges“.")
        #expect(ShoppingCategoriesView.deleteQuestion(name: "Kühlregal", openCount: 1)
                == "„Kühlregal“ löschen? 1 Artikel wird neu einsortiert, meist unter „Sonstiges“.")
        #expect(ShoppingCategoriesView.deleteQuestion(name: "Tiefkühl", openCount: 0) == "„Tiefkühl“ löschen?")
    }

    @Test func nameErrorMessages_coverEveryCase() {
        let errors: [ShoppingCategoryRules.NameError] = [.empty, .tooLong, .duplicate, .reserved, .limitReached]
        let messages = errors.map(ShoppingCategoriesView.message(for:))
        #expect(messages.allSatisfy { !$0.isEmpty })
        #expect(Set(messages).count == errors.count)
    }
}
