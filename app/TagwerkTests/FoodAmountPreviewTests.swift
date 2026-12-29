import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct FoodAmountPreviewTests {
    @Test func scalesAllMacrosForTheSelectedReference() throws {
        let cases: [(FoodReference, Double, Double)] = [
            (.per100g, 250, 2.5), (.per100ml, 75, 0.75),
            (.perPiece(grams: 45), 1.5, 1.5), (.perPiece(grams: nil), 2, 2)
        ]
        for (reference, amount, factor) in cases {
            let food = FoodValue(name: "Sample", reference: reference, kcal: 80, protein: 10, carbs: 4, fat: 2)
            let preview = try #require(FoodAmountPreview(food: food, amount: amount))
            #expect(preview.item.kcal == 80 * factor)
            #expect(preview.protein == 10 * factor)
            #expect(preview.carbs == 4 * factor)
            #expect(preview.fat == 2 * factor)
        }
    }

    @Test func missingMacrosStayUnknownAndZeroStaysZero() throws {
        let food = FoodValue(name: "Sample", reference: .per100g, kcal: 0, carbs: 0)
        let preview = try #require(FoodAmountPreview(food: food, amount: 25))
        #expect(preview.protein == nil)
        #expect(preview.carbs == 0)
        #expect(preview.fat == nil)
        let unknown = FoodValue(name: "Sample", reference: .per100ml, kcal: 50)
        let partial = try #require(FoodAmountPreview(food: unknown, amount: 100))
        #expect(partial.carbs == nil)
    }

    @Test func invalidAmountsHaveNoPreviewOrItem() {
        let food = FoodValue(name: "Sample", reference: .per100g, kcal: 80)
        let invalid: [Double?] = [nil, 0, -1, 10_000.01, .nan, .infinity, -.infinity]
        for amount in invalid {
            #expect(FoodAmountPreview(food: food, amount: amount) == nil)
        }
        #expect(FoodAmountPreview(food: food, amount: 10_000) != nil)
    }

    @Test func localizedNumbersDistinguishTracesFromZero() {
        let german = Locale(identifier: "de_DE")
        let english = Locale(identifier: "en_US")
        #expect(FoodAmountPreview.gramNumber(0, locale: german) == "0")
        #expect(FoodAmountPreview.gramNumber(0.001, locale: german) == "< 0,01")
        #expect(FoodAmountPreview.gramNumber(0.01, locale: english) == "0.01")
        #expect(FoodAmountPreview.gramNumber(27.5, locale: german) == "27,5")
        #expect(FoodAmountPreview.gramNumber(27.5, locale: english) == "27.5")
    }
}
