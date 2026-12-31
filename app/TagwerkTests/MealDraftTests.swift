import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The typed meal as the sheet edits it: further nutrients are unknown until typed (decision NU3b, NU4b).
struct MealDraftTests {
    private func typedDraft(kcal: Double = 200) -> MealDraft {
        var draft = MealDraft()
        draft.title = "Brot"
        draft.manualKcal = kcal
        return draft
    }

    @Test func existingMealProtectsEachEditedFieldUntilReverted() {
        let meal = typedDraft().value
        var draft = MealDraft(meal: meal, estimatedAt: nil)
        #expect(!draft.hasUnsavedChanges)

        draft.title = ""
        #expect(draft.hasUnsavedChanges && !draft.canSave)
        draft.title = meal.title
        #expect(!draft.hasUnsavedChanges)

        draft.date = meal.date.addingTimeInterval(-60)
        #expect(draft.hasUnsavedChanges)
        draft.date = meal.date
        #expect(!draft.hasUnsavedChanges)

        draft.kind = .lunch
        #expect(draft.hasUnsavedChanges)
        draft.kind = meal.kind
        #expect(!draft.hasUnsavedChanges)

        draft.manualKcal = 250
        #expect(draft.hasUnsavedChanges)
        draft.manualKcal = 200
        #expect(!draft.hasUnsavedChanges)
    }

    @Test func itemChangesIncludePortionsAndUnknownNutrientsAndRespectUndo() {
        let item = FoodValue(name: "Skyr", reference: .per100g, kcal: 62).item(amount: 250)
        let meal = MealValue(id: UUID(), date: Date(), kind: .breakfast, title: "Skyr", items: [item], origin: .manual)
        var draft = MealDraft(meal: meal, estimatedAt: nil)
        draft.items[0].factor = 0.75
        #expect(draft.hasUnsavedChanges)
        draft.items[0].factor = 1
        #expect(!draft.hasUnsavedChanges)
        draft.items[0].fiber = 0
        #expect(draft.hasUnsavedChanges)
        draft.items[0].fiber = nil
        #expect(!draft.hasUnsavedChanges)
        let removed = draft.items.removeFirst()
        #expect(draft.hasUnsavedChanges)
        draft.items.append(removed)
        #expect(!draft.hasUnsavedChanges)
        draft.items.append(FoodValue(name: "Müsli", reference: .per100g, kcal: 340).item(amount: 50))
        #expect(draft.hasUnsavedChanges)
    }

    @Test func newManualMealProtectsInputButNotItsDefaults() {
        let date = Date()
        var draft = MealDraft(manualTitle: "", kind: .breakfast, date: date)
        #expect(!draft.hasUnsavedChanges)
        draft.date = date.addingTimeInterval(-60)
        #expect(draft.hasUnsavedChanges)
        draft.date = date
        #expect(!draft.hasUnsavedChanges)
        draft.manualProtein = 3
        #expect(draft.hasUnsavedChanges && !draft.canSave)
        draft.manualProtein = nil
        #expect(!draft.hasUnsavedChanges)
        let named = MealDraft(manualTitle: "Brot", kind: .breakfast, date: date)
        #expect(named.hasUnsavedChanges)
    }

    @Test func copiedAndEstimatedMealsAreUnsavedUntilCommitted() {
        let meal = typedDraft().value
        let copy = MealDraft(copying: meal, at: meal.date, calendar: .tagwerk)
        #expect(copy.hasUnsavedChanges)
        let estimate = MealDraft(title: meal.title, kind: meal.kind, date: meal.date, items: meal.items,
                                 origin: .estimated, estimatedAt: meal.date)
        #expect(estimate.hasUnsavedChanges)
        let saved = MealDraft(meal: estimate.value, estimatedAt: meal.date)
        #expect(!saved.hasUnsavedChanges)
    }

    @Test func emptyField_savesUnknown() {
        var draft = typedDraft()
        #expect(draft.manualNutrient(.fiber) == nil)
        #expect(draft.value.items.first?.fiber == nil, "nothing typed means unknown, never 0")
        draft.setManualNutrient(.fiber, 6)
        #expect(draft.value.items.first?.fiber == 6)
        // Clearing the field makes it unknown again.
        draft.setManualNutrient(.fiber, nil)
        #expect(draft.value.items.first?.fiber == nil)
    }

    @Test func statedZero_staysZero() {
        var draft = typedDraft()
        draft.setManualNutrient(.sugar, 0)
        #expect(draft.manualNutrient(.sugar) == 0)
        #expect(draft.value.items.first?.sugar == 0, "a typed 0 is a value, not unknown")
    }

    @Test func negativeInput_clampsToZero() {
        var draft = typedDraft()
        draft.setManualNutrient(.salt, -2)
        #expect(draft.manualNutrient(.salt) == 0)
    }

    @Test func nutrientBeforeAnyValue_createsTheItem_andClearingWithoutItemDoesNothing() {
        var draft = MealDraft()
        draft.setManualNutrient(.fiber, nil)
        #expect(draft.items.isEmpty)
        draft.setManualNutrient(.fiber, 3)
        #expect(draft.items.count == 1 && draft.manualNutrient(.fiber) == 3)
    }

    @Test func counter_countsTheKnownVisibleNutrients() {
        var draft = typedDraft()
        let visible: [Nutrient] = [.fiber, .sugar, .salt]
        #expect(draft.knownManualNutrients(in: visible) == 0)
        draft.setManualNutrient(.fiber, 4)
        draft.setManualNutrient(.saturatedFat, 2)
        #expect(draft.knownManualNutrients(in: visible) == 1, "a hidden nutrient does not count")
        draft.setManualNutrient(.sugar, 0)
        #expect(draft.knownManualNutrients(in: visible) == 2)
    }

    @Test func quantityFactor_isFoldedIntoTheNutrientsToo() {
        var draft = MealDraft()
        draft.title = "Müsli"
        var item = MealItem(name: "Müsli", amount: "1", kcalMin: 100, kcal: 100, kcalMax: 100, protein: 4, carbs: 20, fat: 2, fiber: 3)
        item.factor = 2
        draft.items = [item]
        // Shown values include the factor, so what is typed next is a value of the whole item.
        #expect(draft.manualNutrient(.fiber) == 6)
        draft.setManualNutrient(.sugar, 5)
        let saved = draft.value.items[0]
        #expect(saved.factor == 1 && saved.fiber == 6 && saved.sugar == 5 && saved.kcal == 200)
        #expect(draft.value.nutrient(.fiber) == 6)
    }

    @Test func mealsWithoutTheFields_keepTheirUnknownValues() {
        var draft = typedDraft()
        draft.setManualNutrient(.fiber, 2)
        #expect(draft.value.nutrient(.sugar) == nil && draft.value.nutrient(.saturatedFat) == nil && draft.value.nutrient(.salt) == nil)
    }

    @Test func copiedTypedMeal_keepsEditableFieldsAndUnknownNutrients() {
        var typed = typedDraft()
        typed.setManualNutrient(.salt, 0)
        let original = typed.value
        var copy = MealDraft(copying: original, at: original.date, calendar: .tagwerk)
        #expect(copy.isManualSingle && copy.canSave)
        #expect(copy.manualNutrient(.salt) == 0 && copy.manualNutrient(.sugar) == nil)
        copy.manualKcal = 150
        #expect(copy.value.kcal == 150 && original.kcal == 200)
    }

    @Test func copiedFood_keepsItsPortionAndNameWhenTheMealIsRenamed() {
        let item = FoodValue(name: "Skyr", reference: .per100g, kcal: 62, protein: 11).item(amount: 250)
        let original = MealValue(id: UUID(), date: Date(), kind: .breakfast, title: "Skyr", items: [item], origin: .manual)
        var copy = MealDraft(copying: original, at: original.date, calendar: .tagwerk)
        #expect(!copy.isManualSingle)
        copy.title = "Nach dem Sport"
        #expect(copy.value.items[0].name == "Skyr")
        #expect(copy.value.items[0].amount == "250 g")
        #expect(copy.value.kcal == 155 && copy.value.protein == 27.5)
    }

    // MARK: Own foods (plan nutrition, strand E)

    @Test func typedMeal_keepsTheValueFieldsWhenReopened() {
        let draft = MealDraft(meal: typedDraft().value, estimatedAt: nil)
        #expect(draft.isManualSingle)
        #expect(draft.manualKcal == 200)
    }

    @Test func foodItem_showsAsItemList_notAsFourFields() {
        let item = FoodValue(name: "Skyr", reference: .per100g, kcal: 62, protein: 11).item(amount: 250)
        let draft = MealDraft(title: "Skyr", kind: .snack, date: Date(timeIntervalSince1970: 0), items: [item], origin: .manual, estimatedAt: nil)
        #expect(!draft.isManualSingle, "an item of an own food keeps its amount visible")
        #expect(draft.value.items.first?.amount == "250 g")
        #expect(draft.value.kcal == 155 && draft.canSave)
    }

    @Test func foodItems_addUpInOneMeal() {
        let skyr = FoodValue(name: "Skyr", reference: .per100g, kcal: 62, protein: 11).item(amount: 250)
        let oats = FoodValue(name: "Haferflocken", reference: .per100g, kcal: 372, nutrients: NutrientValues(fiber: 10)).item(amount: 60)
        var draft = MealDraft(title: "Skyr", kind: .breakfast, date: Date(timeIntervalSince1970: 0), items: [skyr], origin: .manual, estimatedAt: nil)
        draft.items.append(oats)
        #expect(abs(draft.value.kcal - (155 + 223.2)) < 0.001)
        #expect(!draft.value.hasEstimate, "items of own foods are exact")
    }

    @Test func scaledSingleFood_keepsItsQuantityControlWhenReopened() {
        var item = FoodValue(name: "Skyr", reference: .per100g, kcal: 64, protein: 12).item(amount: 100)
        item.factor = 0.75
        let meal = MealValue(id: UUID(), date: Date(timeIntervalSince1970: 0), kind: .snack, title: "Skyr",
                             items: [item], origin: .manual)
        var draft = MealDraft(meal: meal, estimatedAt: nil)

        #expect(!draft.isManualSingle)
        #expect(draft.value.items == [item])
        #expect(draft.value.kcal == 48)
        draft.items[0].factor = 1
        #expect(!draft.isManualSingle)
        #expect(draft.value.kcal == 64)

        var reopened = MealDraft(meal: draft.value, estimatedAt: nil)
        #expect(!reopened.isManualSingle)
        reopened.items[0].factor = 0.25
        #expect(reopened.value.kcal == 16)
    }
}
