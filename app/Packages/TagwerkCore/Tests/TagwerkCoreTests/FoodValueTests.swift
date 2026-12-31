import Foundation
import Testing
@testable import TagwerkCore

struct FoodValueTests {
    private let german = Locale(identifier: "de_DE")

    private func skyr() -> FoodValue {
        FoodValue(name: "Skyr natur", reference: .per100g, kcal: 62, protein: 11, carbs: 4, fat: 0.2,
                  nutrients: NutrientValues(fiber: nil, sugar: 4, saturatedFat: 0.1, salt: 0.1))
    }

    // MARK: Portions

    @Test func portion_gramsToItem() {
        let item = skyr().item(amount: 250, locale: german)
        #expect(item.kcal == 155)
        #expect(item.protein == 27.5)
        #expect(item.carbs == 10)
        #expect(abs(item.fat - 0.5) < 0.0001)
        #expect(item.amount == "250 g")
        #expect(item.name == "Skyr natur")
        #expect(item.factor == 1, "the amount is already in the values")
    }

    @Test func portion_millilitres() {
        let milk = FoodValue(name: "Milch", reference: .per100ml, kcal: 47, protein: 3.4)
        let item = milk.item(amount: 200, locale: german)
        #expect(item.kcal == 94)
        #expect(abs(item.protein - 6.8) < 0.0001)
        #expect(item.amount == "200 ml")
    }

    @Test func portion_pieces() {
        let bar = FoodValue(name: "Proteinriegel", reference: .perPiece(grams: 45), kcal: 168, protein: 15)
        let item = bar.item(amount: 2, locale: german)
        #expect(item.kcal == 336)
        #expect(item.protein == 30)
        #expect(item.amount.hasPrefix("2 "))
    }

    @Test func portion_fractionalPiecesKeepPrecisionInMeal() {
        let bar = FoodValue(name: "Bar", reference: .perPiece(grams: 45), kcal: 168, protein: 15,
                            nutrients: NutrientValues(fiber: 4))
        let english = Locale(identifier: "en_US")
        for (locale, amount, number) in [(german, 0.25, "0,25"), (german, 1.75, "1,75"),
                                         (english, 0.25, "0.25"), (english, 1.75, "1.75"),
                                         (german, 2.0, "2"), (english, 2.0, "2")] {
            let expected = "\(number) \(bar.reference.amountUnit)"
            #expect(bar.amountText(amount, locale: locale) == expected)
            let item = bar.item(amount: amount, locale: locale)
            #expect(item.amount == expected)
            #expect(item.factor == 1)
            #expect(item.kcal == 168 * amount)
            #expect(item.protein == 15 * amount)
            #expect(item.fiber == 4 * amount)
        }
    }

    @Test func portion_metricAmountsOmitTrailingZeros() {
        let milk = FoodValue(name: "Milk", reference: .per100ml, kcal: 47)
        let english = Locale(identifier: "en_US")
        for (locale, amount, number) in [(german, 12.25, "12,25"), (english, 12.25, "12.25"),
                                         (german, 12.5, "12,5"), (english, 12.5, "12.5"),
                                         (german, 180.0, "180"), (english, 180.0, "180")] {
            #expect(skyr().item(amount: amount, locale: locale).amount == "\(number) g")
            #expect(milk.item(amount: amount, locale: locale).amount == "\(number) ml")
        }
    }

    @Test func item_fromFood_isExact() {
        let item = skyr().item(amount: 180)
        #expect(item.kcalMin == item.kcal && item.kcal == item.kcalMax)
        #expect(!item.isEstimated)
    }

    @Test func item_unknownNutrientsStayUnknown() {
        let item = skyr().item(amount: 200)
        #expect(item.fiber == nil, "an unknown value is never turned into 0")
        #expect(item.sugar == 8)
        #expect(abs((item.saturatedFat ?? 0) - 0.2) < 0.0001)
        #expect(item.salt != nil)
    }

    @Test func item_missingMacrosBecomeZeroInTheItem() {
        let food = FoodValue(name: "Brühe", reference: .per100ml, kcal: 10)
        let item = food.item(amount: 250)
        #expect(item.protein == 0 && item.carbs == 0 && item.fat == 0, "an item holds numbers; Health never receives 0")
        #expect(item.kcal == 25)
    }

    // MARK: Taking over an item

    @Test func fromItem_keepsValuesWithQuantityFactor() {
        let item = MealItem(name: "Banane", amount: "1 Stück", factor: 2, kcalMin: 80, kcal: 100, kcalMax: 120, protein: 1, carbs: 25,
                            fat: 0.3, fiber: 2.5, isEstimated: true)
        let food = FoodValue.fromItem(item)
        #expect(food.kcal == 200 && food.protein == 2 && food.carbs == 50)
        #expect(food.nutrients.fiber == 5 && food.nutrients.sugar == nil)
        #expect(food.reference == .perPiece(grams: nil))
        #expect(food.origin == .estimate)
    }

    // MARK: Search

    @Test func search_matchesWordsCaseInsensitive() {
        let foods = [skyr(), FoodValue(name: "Haferflocken, zart", reference: .per100g, kcal: 372),
                     FoodValue(name: "Käse Müsli", reference: .per100g, kcal: 100)]
        #expect(FoodSearch.matching(foods, query: "SKYR").map(\.name) == ["Skyr natur"])
        #expect(FoodSearch.matching(foods, query: "natur skyr").map(\.name) == ["Skyr natur"], "word order does not matter")
        #expect(FoodSearch.matching(foods, query: "kase musli").map(\.name) == ["Käse Müsli"], "accents are ignored")
        #expect(FoodSearch.matching(foods, query: "flocken").count == 1)
        #expect(FoodSearch.matching(foods, query: "xyz").isEmpty)
    }

    @Test func search_emptyQueryReturnsAllSortedByName() {
        let foods = [FoodValue(name: "Zwieback", reference: .per100g, kcal: 400), FoodValue(name: "Apfel", reference: .per100g, kcal: 52)]
        #expect(FoodSearch.matching(foods, query: "  ").map(\.name) == ["Apfel", "Zwieback"])
    }

    @Test func search_prefixMatchesComeFirst() {
        let foods = [FoodValue(name: "Reis-Waffel", reference: .per100g, kcal: 380), FoodValue(name: "Waffel", reference: .per100g, kcal: 400)]
        #expect(FoodSearch.matching(foods, query: "waffel").map(\.name) == ["Waffel", "Reis-Waffel"])
    }

    @Test func search_matchesCompleteBarcodesIncludingEquivalentFormats() {
        let foods = [FoodValue(name: "Zweites Produkt", reference: .per100g, kcal: 1, barcode: "0036000291452"),
                     FoodValue(name: "Erstes Produkt", reference: .per100g, kcal: 1, barcode: "0 36000-291452"),
                     FoodValue(name: "Anderes Produkt", reference: .per100g, kcal: 1, barcode: "4008400404127"),
                     FoodValue(name: "Ohne Code", reference: .per100g, kcal: 1)]
        for query in ["036000291452", " 0036 000-291452\n", "00036000291452"] {
            #expect(FoodSearch.matching(foods, query: query).map(\.name) == ["Erstes Produkt", "Zweites Produkt"])
        }
    }

    @Test func search_invalidAndPartialBarcodesDoNotMatchCodes() {
        let foods = [FoodValue(name: "Produkt", reference: .per100g, kcal: 1, barcode: "4008400404127"),
                     FoodValue(name: "Ungültig", reference: .per100g, kcal: 1, barcode: "4008400404128"),
                     FoodValue(name: "Ohne Code", reference: .per100g, kcal: 1)]
        for query in ["4008400", "4008400404128", "400840040412A", "12345670"] {
            #expect(FoodSearch.matching(foods, query: query).isEmpty)
        }
        #expect(FoodSearch.matching(foods, query: "4008400404127").map(\.name) == ["Produkt"])
    }

    @Test func search_combinesNameAndBarcodeMatchesWithoutDuplicates() {
        let foods = [FoodValue(name: "Zutat 4008400404127", reference: .per100g, kcal: 1),
                     FoodValue(name: "4008400404127 Produkt", reference: .per100g, kcal: 1, barcode: "4008400404127"),
                     FoodValue(name: "Anderes Produkt", reference: .per100g, kcal: 1, barcode: "4008400404127")]
        #expect(FoodSearch.matching(foods, query: "4008400404127").map(\.name)
                == ["4008400404127 Produkt", "Anderes Produkt", "Zutat 4008400404127"])
        #expect(FoodSearch.matching([FoodValue(name: "4008400 Produkt", reference: .per100g, kcal: 1)], query: "4008400").count == 1)
    }

    // MARK: Coding

    @Test func codable_roundTripsEveryReference() throws {
        for reference in [FoodReference.per100g, .per100ml, .perPiece(grams: nil), .perPiece(grams: 45)] {
            let food = FoodValue(name: "X", reference: reference, kcal: 1, origin: .openFoodFacts, barcode: "4000000000000",
                                 sourceNote: "Quelle")
            let decoded = try JSONDecoder().decode(FoodValue.self, from: JSONEncoder().encode(food))
            #expect(decoded == food)
        }
    }

    @Test func reference_storageParts() {
        #expect(FoodReference(storageKind: "perPiece", pieceGrams: 45) == .perPiece(grams: 45))
        #expect(FoodReference(storageKind: "per100ml", pieceGrams: nil) == .per100ml)
        #expect(FoodReference(storageKind: "unknown", pieceGrams: nil) == .per100g)
        #expect(FoodReference.perPiece(grams: 45).storageKind == "perPiece")
    }

    @Test func validity() {
        #expect(skyr().isValid)
        #expect(!FoodValue(name: "  ", reference: .per100g, kcal: 10).isValid)
        #expect(!FoodValue(name: "X", reference: .per100g, kcal: -1).isValid)
        #expect(!FoodValue(name: "X", reference: .per100g, kcal: .infinity).isValid)
        #expect(!FoodValue(name: "X", reference: .per100g, kcal: .nan).isValid)
        #expect(!FoodValue(name: "X", reference: .per100g, kcal: 10, protein: .infinity).isValid)
        #expect(FoodValue(name: "Wasser", reference: .per100ml, kcal: 0).isValid)
    }

    @Test func gaps() {
        #expect(skyr().hasGaps, "fibre is missing")
        let complete = FoodValue(name: "X", reference: .per100g, kcal: 1, protein: 1, carbs: 1, fat: 1,
                                 nutrients: NutrientValues(fiber: 0, sugar: 0, saturatedFat: 0, salt: 0))
        #expect(!complete.hasGaps)
    }

    @Test func summary_nameReferenceAndValues() {
        #expect(skyr().summary(locale: german).contains("62"))
        #expect(skyr().summary(locale: german).contains("11"))
        let noProtein = FoodValue(name: "Wasser", reference: .per100ml, kcal: 0)
        #expect(!noProtein.summary(locale: german).contains("Eiweiß"))
    }

    // MARK: Third-party values

    private func product() -> FoodValue {
        FoodValue(name: "Skyr", reference: .per100g, kcal: 62, protein: 11, origin: .openFoodFacts, barcode: "4000000000000",
                  sourceNote: "Open Food Facts, abgerufen am 21.11.2026")
    }

    @Test func afterEditing_unchangedProductStaysOpenFoodFacts() {
        let original = product()
        #expect(original.afterEditing(from: original) == original)
        var renamed = original
        renamed.name = "Skyr natur"
        #expect(renamed.afterEditing(from: original).origin == .openFoodFacts, "a new name is not a change of the values")
    }

    @Test func afterEditing_changedValuesNoLongerClaimTheThirdPartySource() {
        let original = product()
        var changed = original
        changed.kcal = 65
        let result = changed.afterEditing(from: original)
        #expect(result.origin == .typed)
        #expect(result.sourceNote != original.sourceNote && result.sourceNote != nil)
        #expect(result.kcal == 65 && result.barcode == original.barcode)
        var filledIn = original
        filledIn.nutrients.fiber = 3
        #expect(filledIn.afterEditing(from: original).origin == .typed, "filling in a missing value is a change too")
    }

    @Test func afterEditing_ownFoodsAreNotTouched() {
        let own = skyr()
        var changed = own
        changed.kcal = 70
        #expect(changed.afterEditing(from: own) == changed)
    }
}
