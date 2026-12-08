import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct MealItemEditorTests {
    /// An estimate of the AI with values that have more decimal places than a number field shows.
    private func estimate() -> MealItem {
        MealItem(name: "Skyr", amount: "200 g", kcalMin: 200, kcal: 239.04, kcalMax: 280, protein: 11.37, carbs: 4.06, fat: 0.21,
                 fiber: nil, sugar: 4.04, saturatedFat: 0.123, salt: 0.15, isEstimated: true)
    }

    private func updated(_ item: MealItem, name: String? = nil, amount: String? = nil, kcal: Double?? = nil, protein: Double?? = nil,
                         nutrients: NutrientValues? = nil) -> MealItem {
        MealItemEditor.updated(item, name: name ?? item.name, amount: amount ?? item.amount,
                               kcal: kcal ?? (item.kcal > 0 ? item.kcal : nil), protein: protein ?? item.protein,
                               carbs: item.carbs, fat: item.fat, nutrients: nutrients ?? item.nutrients)
    }

    @Test func updated_renamingAnEstimate_keepsTheEstimateAndTheExactValues() {
        let item = estimate()
        let result = updated(item, name: "Skyr natur", amount: "250 g")
        #expect(result.name == "Skyr natur" && result.amount == "250 g")
        #expect(result.isEstimated, "no value was typed, so the estimate stays an estimate")
        #expect(result.kcalMin == 200 && result.kcalMax == 280)
        #expect(result.kcal == 239.04 && result.protein == 11.37 && result.carbs == 4.06 && result.fat == 0.21)
        #expect(result.nutrients == item.nutrients)
    }

    @Test func updated_aTypedEnergy_makesTheItemExact() {
        let result = updated(estimate(), kcal: .some(250))
        #expect(!result.isEstimated)
        #expect(result.kcal == 250 && result.kcalMin == 250 && result.kcalMax == 250)
        #expect(result.protein == 11.37, "the other values keep their full precision")
    }

    @Test func updated_aTypedMacro_makesTheItemExact() {
        let result = updated(estimate(), protein: .some(12))
        #expect(!result.isEstimated)
        #expect(result.protein == 12 && result.kcal == 239.04)
    }

    @Test func updated_changingOnlyAFurtherNutrient_keepsTheEstimate() {
        var nutrients = estimate().nutrients
        nutrients[.fiber] = 3
        let result = updated(estimate(), nutrients: nutrients)
        #expect(result.isEstimated)
        #expect(result.fiber == 3)
    }

    @Test func updated_anExactItemStaysExact() {
        let exact = estimate().overridden(kcal: 239.04, protein: 11.37, carbs: 4.06, fat: 0.21)
        let result = updated(exact, name: "Skyr")
        #expect(!result.isEstimated)
        #expect(result.kcal == 239.04 && result.kcalMin == 239.04 && result.kcalMax == 239.04)
    }

    @Test func decimalField_parse_acceptsCommaAndPoint_andRejectsTheRest() {
        #expect(DecimalField.parse("1,5") == 1.5)
        #expect(DecimalField.parse("1.5") == 1.5)
        #expect(DecimalField.parse(" 12 ") == 12)
        #expect(DecimalField.parse("") == nil)
        #expect(DecimalField.parse("abc") == nil)
        #expect(DecimalField.parse("inf") == nil)
    }
}
