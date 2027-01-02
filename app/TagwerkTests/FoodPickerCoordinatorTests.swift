import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct FoodPickerCoordinatorTests {
    @Test func newFoodUsesTrimmedSuggestedName() {
        let coordinator = FoodPickerCoordinator { _ in }
        coordinator.startNewFood(suggestedName: " \n Hafer Milch \t")
        #expect(coordinator.edit?.suggestedName == "Hafer Milch")
        #expect(coordinator.edit?.food == nil)
        #expect(coordinator.edit?.isExisting == false)
    }

    @Test func onlyEditingUsesTheStoredFoodAsOriginal() {
        let coordinator = FoodPickerCoordinator { _ in }
        let food = FoodValue(name: "Skyr", reference: .per100g, kcal: 62)
        coordinator.startEditing(food)
        #expect(coordinator.edit?.storedOriginal == food)
        coordinator.startNewFood(suggestedName: food.name)
        #expect(coordinator.edit?.storedOriginal == nil)
        #expect(FoodEditSheet.Seed(food: food).storedOriginal == nil)
    }

    @Test func emptyAndPhotoDraftsRemainEmpty() {
        let coordinator = FoodPickerCoordinator { _ in }
        coordinator.startNewFood(suggestedName: " \n\t ")
        #expect(coordinator.edit?.suggestedName == "")
        coordinator.startNewFood()
        #expect(coordinator.edit?.suggestedName == "")
        coordinator.startNewFood(withLabelPhoto: true)
        #expect(coordinator.edit?.suggestedName == "")
        #expect(coordinator.edit?.startsWithLabelPhoto == true)
    }
}
