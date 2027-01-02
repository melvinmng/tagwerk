import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct FoodStoreTests {
    let container: ModelContainer

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
    }

    private func makeStore() -> FoodStore { FoodStore(container: container) }

    @Test func save_storesAndReadsEveryValue() {
        let store = makeStore()
        let food = FoodValue(name: "Haferflocken", reference: .per100g, kcal: 372, protein: 13.5, carbs: nil, fat: 7,
                             nutrients: NutrientValues(fiber: 10, sugar: nil, saturatedFat: 1.3, salt: 0.02),
                             origin: .label, barcode: "4000000000001", sourceNote: "Etikett")
        #expect(store.save(food))
        #expect(store.foods() == [food])
        #expect(store.food(food.id) == food)
    }

    @Test func save_matchingOriginalReplaces() {
        let store = makeStore()
        var food = FoodValue(name: "Skyr", reference: .per100g, kcal: 62)
        let original = food
        #expect(store.save(original))
        food.kcal = 65
        food.name = "  Skyr natur  "
        #expect(store.save(food, replacing: original) == .success)
        #expect(store.foods().count == 1)
        #expect(store.foods().first?.kcal == 65)
        #expect(store.foods().first?.name == "Skyr natur", "the name is trimmed")
    }

    @Test func save_invalidFoodIsNotStored() {
        let store = makeStore()
        #expect(!store.save(FoodValue(name: "  ", reference: .per100g, kcal: 10)))
        #expect(!store.save(FoodValue(name: "X", reference: .per100g, kcal: -5)))
        #expect(store.isEmpty)
    }

    @Test func save_failedInsertLeavesNoFoodAndRetryStoresExactlyOne() throws {
        var shouldFail = true
        let store = FoodStore(container: container, saveContext: { context in
            if shouldFail { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let food = FoodValue(name: "Haferflocken", reference: .per100g, kcal: 372)
        let mainContext = container.mainContext
        let pending = FoodRecord(FoodValue(name: "Skyr", reference: .per100g, kcal: 62))
        mainContext.insert(pending)

        #expect(!store.save(food))
        #expect(store.food(food.id) == nil)
        #expect(store.foods().isEmpty)
        #expect(mainContext.hasChanges)

        shouldFail = false
        #expect(store.save(food))
        #expect(store.foods() == [food])
        #expect(mainContext.hasChanges, "The food write leaves other pending edits in the main context")
        let reader = ModelContext(container)
        let persisted = try reader.fetch(FetchDescriptor<FoodRecord>()).map(\.value)
        #expect(persisted == [food])
    }

    @Test func save_failedUpdateLeavesPreviousValuesAndRetryReplacesThem() {
        var shouldFail = false
        let store = FoodStore(container: container, saveContext: { context in
            if shouldFail { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let original = FoodValue(name: "Skyr", reference: .per100g, kcal: 62)
        #expect(store.save(original))
        #expect(store.foods() == [original])
        var edited = original
        edited.name = "Skyr natur"
        edited.kcal = 65

        shouldFail = true
        #expect(store.save(edited, replacing: original) == .failed)
        #expect(store.food(original.id) == original)
        #expect(store.foods() == [original])

        shouldFail = false
        #expect(store.save(edited, replacing: original) == .success)
        #expect(store.foods() == [edited])
    }

    @Test func changedSourceBlocksStaleEditAndDeletionWithoutUndo() {
        let store = makeStore()
        let original = product()
        #expect(store.save(original))
        #expect(store.foods() == [original])
        var newer = original
        newer.sourceNote = "Updated source"
        #expect(makeStore().save(newer, replacing: original) == .success)

        var draft = original
        draft.name = "Skyr natur"
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        #expect(store.save(draft, replacing: original) == .conflict)
        #expect(store.delete(original, undo: undo) == .conflict)
        #expect(undo.notice == nil)
        #expect(store.foods() == [newer])
        #expect(store.food(original.id) == newer)
    }

    @Test func deletedFoodCannotBeRecreatedByAnOpenEditor() {
        let store = makeStore()
        let original = product()
        #expect(store.save(original))
        #expect(makeStore().delete(original) == .success)
        var edited = original
        edited.kcal = 77
        #expect(store.save(edited, replacing: original) == .conflict)
        #expect(store.delete(original) == .conflict)
        #expect(store.isEmpty)
    }

    @Test func barcodeDraftInsertsOnceAndCannotOverwriteAnExistingFood() throws {
        let store = makeStore()
        let seed = BarcodeScanModel.foodSeed(barcode: "4008400404127", withLabelPhoto: false)
        var food = try #require(seed.food)
        food.name = "Skyr"
        food.kcal = 62
        #expect(store.save(food, replacing: seed.storedOriginal) == .success)
        #expect(store.food(barcode: "4008400404127") == food)
        var duplicate = food
        duplicate.kcal = 80
        #expect(store.save(duplicate, replacing: nil) == .conflict)
        #expect(store.foods() == [food])
    }

    @Test func failedDeletionCanBeRetriedAndOnlySuccessfulDeletionOffersUndo() {
        let original = product()
        #expect(makeStore().save(original))
        var shouldFail = true
        let store = FoodStore(container: container, saveContext: { context in
            if shouldFail { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        #expect(store.delete(original, undo: undo) == .failed)
        #expect(undo.notice == nil)
        #expect(store.food(original.id) == original)
        shouldFail = false
        #expect(store.delete(original, undo: undo) == .success)
        #expect(store.isEmpty)
        undo.notice?.action()
        #expect(store.food(original.id) == original)
    }

    @Test func delete_removesOnlyThatFood() {
        let store = makeStore()
        let first = FoodValue(name: "A", reference: .per100g, kcal: 1)
        let second = FoodValue(name: "B", reference: .per100g, kcal: 2)
        store.save(first)
        store.save(second)
        #expect(store.delete(first) == .success)
        #expect(store.foods().map(\.name) == ["B"])
    }

    @Test func search_filtersByWordsAndSortsByName() {
        let store = makeStore()
        for name in ["Skyr Vanille", "Haferflocken", "Skyr natur"] {
            store.save(FoodValue(name: name, reference: .per100g, kcal: 50))
        }
        #expect(store.search("skyr").map(\.name) == ["Skyr natur", "Skyr Vanille"])
        #expect(store.search("").map(\.name) == ["Haferflocken", "Skyr natur", "Skyr Vanille"])
        #expect(store.search("natur skyr").map(\.name) == ["Skyr natur"])
    }

    @Test func foodsAreInTheSchema_andTheOpenFoodFactsOriginSurvives() {
        let store = makeStore()
        store.save(FoodValue(name: "Produkt", reference: .perPiece(grams: 30), kcal: 120, origin: .openFoodFacts,
                             sourceNote: "Open Food Facts, abgerufen am 21.11.2026"))
        let stored = store.foods().first
        #expect(stored?.origin == .openFoodFacts)
        #expect(stored?.reference == .perPiece(grams: 30))
        #expect(stored?.sourceNote == "Open Food Facts, abgerufen am 21.11.2026")
    }

    @Test func estimatedItem_saveAsFood_keepsValues() throws {
        let store = makeStore()
        let item = MealItem(name: "Müsliriegel", amount: "1 Stück", factor: 2, kcalMin: 160, kcal: 180, kcalMax: 200, protein: 3, carbs: 30,
                            fat: 5, fiber: 2, isEstimated: true)
        var food = FoodValue.fromItem(item)
        food.name = "Müsliriegel (Marke X)"
        #expect(store.save(food))
        let stored = try #require(store.foods().first)
        #expect(stored.kcal == 360 && stored.protein == 6 && stored.carbs == 60 && stored.fat == 10)
        #expect(stored.nutrients.fiber == 4 && stored.nutrients.sugar == nil)
        #expect(stored.origin == .estimate)
        // One piece of the saved food gives back the values the meal showed.
        let again = stored.item(amount: 1)
        #expect(again.kcal == 360 && !again.isEstimated)
    }

    // MARK: Lookup by barcode

    @Test func foodByBarcode_findsStoredFood() {
        let store = makeStore()
        let skyr = FoodValue(name: "Skyr", reference: .per100g, kcal: 62, barcode: "4008400404127")
        store.save(skyr)
        store.save(FoodValue(name: "Hafer", reference: .per100g, kcal: 372, barcode: "96385074"))
        #expect(store.food(barcode: "4008400404127") == skyr)
        #expect(store.food(barcode: " 4008400404127\n") == skyr, "the code is normalized before the comparison")
    }

    @Test func foodByBarcode_unknownOrInvalidIsNil() {
        let store = makeStore()
        store.save(FoodValue(name: "Skyr", reference: .per100g, kcal: 62, barcode: "4008400404127"))
        store.save(FoodValue(name: "Ohne Code", reference: .per100g, kcal: 10))
        #expect(store.food(barcode: "96385074") == nil)
        #expect(store.food(barcode: "4008400404128") == nil, "a wrong check digit never matches")
        #expect(store.food(barcode: "") == nil)
    }

    @Test func foodByBarcode_matchesUPCAAndEAN13WithLeadingZero() {
        let store = makeStore()
        let food = FoodValue(name: "Cola", reference: .per100ml, kcal: 42, barcode: "0036000291452")
        store.save(food)
        #expect(store.food(barcode: "036000291452") == food)
    }

    @Test func foodByBarcode_prefersTheNewestFood() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let store = FoodStore(container: container, now: { clock })
        let older = FoodValue(name: "Skyr alt", reference: .per100g, kcal: 60, barcode: "4008400404127")
        store.save(older)
        clock = clock.addingTimeInterval(3600)
        let newer = FoodValue(name: "Skyr neu", reference: .per100g, kcal: 62, barcode: "4008400404127")
        store.save(newer)
        #expect(store.food(barcode: "4008400404127") == newer)
    }

    // MARK: Values the number fields show rounded (the edit sheet)

    private func product() -> FoodValue {
        FoodValue(name: "Skyr", reference: .per100g, kcal: 260 / 4.184, protein: 11.37, carbs: 4, fat: 0.2,
                  nutrients: NutrientValues(fiber: nil, sugar: 4, saturatedFat: 0.123, salt: 0.15), origin: .openFoodFacts,
                  barcode: "4000000000001", sourceNote: "Open Food Facts, abgerufen am 21.11.2026")
    }

    @Test func resolved_aProductOpenedAndSavedWithoutChange_keepsItsValuesAndItsSource() {
        let original = product()
        let result = FoodEditSheet.resolved(typed: original, against: original)
        #expect(result == original, "no rounding, and the entry still counts as the data of Open Food Facts")
        #expect(result.origin == .openFoodFacts && result.sourceNote == original.sourceNote)
    }

    @Test func resolved_oneTypedValue_changesOnlyThatValue_andEndsTheClaimOfTheThirdParty() {
        let original = product()
        var fields = original
        fields.kcal = 70
        let result = FoodEditSheet.resolved(typed: fields, against: original)
        #expect(result.kcal == 70)
        #expect(result.protein == 11.37 && result.nutrients.salt == 0.15 && result.nutrients.saturatedFat == 0.123, "the other values stay exact")
        #expect(result.origin == .typed && result.sourceNote != original.sourceNote)
    }

    @Test func resolved_aValueTypedAsWhatTheFieldShowed_isTakenAsTyped() {
        let original = product()
        var fields = original
        fields.protein = 11.4
        let result = FoodEditSheet.resolved(typed: fields, against: original)
        #expect(result.protein == 11.4, "typing the rounded value is a change; it is not replaced by the original")
        #expect(result.origin == .typed)
    }

    @Test func resolved_anOwnFoodEditedWithoutChange_isNotRounded() {
        let own = FoodValue(name: "Haferflocken", reference: .perPiece(grams: 33.333), kcal: 123.456, protein: 4.321, origin: .typed)
        #expect(FoodEditSheet.resolved(typed: own, against: own) == own)
    }

    @Test func resolved_newFood_isTakenAsTyped() {
        let fresh = FoodValue(name: "Neu", reference: .per100g, kcal: 12.34)
        #expect(FoodEditSheet.resolved(typed: fresh, against: nil) == fresh)
    }

    @Test func resolved_productWithoutEnergy_takesTheTypedEnergy() {
        let original = FoodValue(name: "Skyr", reference: .per100g, kcal: 0, protein: 9, origin: .openFoodFacts, sourceNote: "Open Food Facts")
        var fields = original
        fields.kcal = 55
        let result = FoodEditSheet.resolved(typed: fields, against: original)
        #expect(result.kcal == 55 && result.protein == 9)
        #expect(result.origin == .typed, "the energy was filled in by the user")
    }
}
