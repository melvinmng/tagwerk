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
