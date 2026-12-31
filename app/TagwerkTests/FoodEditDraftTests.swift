import Testing
import TagwerkCore
@testable import Tagwerk

struct FoodEditDraftTests {
    private let reading = NutritionLabelReading(
        food: FoodValue(name: "Skyr", reference: .per100g, kcal: 62, protein: 11, carbs: 4, fat: 0.2,
                        nutrients: NutrientValues(sugar: 4, salt: 0.1), origin: .label),
        energyUnknown: false
    )

    @Test func untouchedSeedsAndDisclosureChangesAllowImmediateDismissal() {
        let product = FoodValue(name: "Riegel", reference: .perPiece(grams: 33.333), kcal: 128.45,
                                protein: 5.51, nutrients: NutrientValues(salt: 0.05), origin: .openFoodFacts)
        let seeds: [FoodEditDraft.Fields] = [
            .init(food: nil), .init(food: nil, suggestedName: "Haferdrink"),
            .init(food: product), .init(food: product, energyUnknown: true), .init(food: reading.food)
        ]
        for seed in seeds {
            var draft = FoodEditDraft(fields: seed)
            #expect(!draft.hasChanges)
            draft.showsFurtherNutrients.toggle()
            #expect(!draft.hasChanges)
        }
    }

    @Test func eachFieldProtectsTheDraftUntilRestored() {
        let seed = FoodEditDraft.Fields(food: FoodValue(name: "Riegel", reference: .perPiece(grams: 25), kcal: 120))
        let edits: [(inout FoodEditDraft.Fields) -> Void] = [
            { $0.name = "" }, { $0.referenceKind = .per100ml }, { $0.pieceGrams = 25.5 },
            { $0.kcal = nil }, { $0.protein = 0 }, { $0.carbs = 3 }, { $0.fat = 1 },
            { $0.nutrients[.fiber] = 0 }, { $0.nutrients[.sugar] = 2 },
            { $0.nutrients[.saturatedFat] = 1 }, { $0.nutrients[.salt] = 0.15 }
        ]
        var draft = FoodEditDraft(fields: seed)
        for edit in edits {
            edit(&draft.fields)
            #expect(draft.hasChanges)
            draft.fields = seed
            #expect(!draft.hasChanges)
        }
    }

    @Test func onlyAppliedLabelsProtectAnOtherwiseUnchangedDraft() {
        let seed = FoodEditDraft.Fields(food: reading.food)
        var draft = FoodEditDraft(fields: seed)
        let first = draft.beginScan()
        #expect(!draft.hasChanges)
        draft.fields.name = ""
        draft.fields.name = seed.name
        draft.receive(reading, for: first)
        #expect(draft.pendingReading != nil)
        #expect(!draft.hasChanges)
        draft.cancelScan()
        #expect(!draft.hasChanges)

        let second = draft.beginScan()
        draft.receive(reading, for: second)
        #expect(draft.fields == seed)
        #expect(draft.hasChanges)
    }

    @Test func unchangedFieldsTakeTheReadingImmediately() {
        var draft = FoodEditDraft(fields: .init(food: nil))
        draft.fields.kcal = 70
        let id = draft.beginScan()
        draft.showsFurtherNutrients = true
        draft.receive(reading, for: id)

        #expect(draft.fields == FoodEditDraft.Fields(food: reading.food))
        #expect(draft.readFromLabel)
        #expect(draft.fieldRevision == 1)
        #expect(draft.pendingReading == nil)
        #expect(draft.scanID == nil)
    }

    @Test func anyFieldEditedDuringTheScanRequiresConfirmation() {
        let edits: [(inout FoodEditDraft) -> Void] = [
            { $0.fields.name = "Mein Skyr" }, { $0.fields.referenceKind = .per100ml }, { $0.fields.pieceGrams = 25 },
            { $0.fields.kcal = 0 }, { $0.fields.protein = 11.37 }, { $0.fields.carbs = 3 }, { $0.fields.fat = 1 },
            { $0.fields.nutrients[.salt] = 0.15 },
            { $0.fields.kcal = nil } // A partial decimal can still be unknown.
        ]
        for edit in edits {
            var draft = FoodEditDraft(fields: .init(food: nil))
            let id = draft.beginScan()
            edit(&draft)
            let edited = draft.fields
            draft.receive(reading, for: id)

            #expect(draft.pendingReading == reading)
            #expect(draft.fields == edited)
            #expect(!draft.readFromLabel)
            #expect(draft.fieldRevision == 0)
        }
    }

    @Test func decliningKeepsEveryFieldAndDiscardsTheReading() {
        let food = FoodValue(name: "Riegel", reference: .perPiece(grams: 33.333), kcal: 128.45, protein: 5.51, carbs: 20,
                             fat: 4, nutrients: NutrientValues(fiber: 2, sugar: 5, saturatedFat: 1.2, salt: 0.05))
        var draft = FoodEditDraft(fields: .init(food: food))
        let id = draft.beginScan()
        draft.fields.name = ""
        draft.fields.kcal = nil
        draft.fields.nutrients[.fiber] = 0
        draft.showsFurtherNutrients = false
        let edited = draft.fields
        draft.receive(reading, for: id)
        #expect(draft.pendingReading == reading)

        draft.cancelScan()
        draft.confirmReplacement()
        #expect(draft.pendingReading == nil)
        #expect(draft.fields == edited)
        #expect(!draft.showsFurtherNutrients)
        #expect(!draft.readFromLabel)
        #expect(draft.fieldRevision == 0)
    }

    @Test func confirmingReplacesValuesOnceAndKeepsTheEnteredName() {
        var draft = FoodEditDraft(fields: .init(food: nil))
        let id = draft.beginScan()
        draft.fields.name = "Mein Skyr"
        draft.fields.kcal = 75
        draft.fields.nutrients[.salt] = 1
        let proposal = NutritionLabelReading(food: FoodValue(name: "Skyr", reference: .perPiece(grams: 150), kcal: 0),
                                             energyUnknown: true)
        draft.receive(proposal, for: id)
        #expect(draft.fields.kcal == 75)

        draft.confirmReplacement()
        draft.confirmReplacement()
        #expect(draft.fields.name == "Mein Skyr")
        #expect(draft.fields.reference == .perPiece(grams: 150))
        #expect(draft.fields.kcal == nil)
        #expect(draft.fields.nutrients == .unknown)
        #expect(draft.pendingReading == nil)
        #expect(draft.fieldRevision == 1)
        #expect(draft.readFromLabel)
        #expect(draft.hasChanges)
    }

    @Test func decliningAnotherScanKeepsThePreviousLabelAndNewEdits() {
        var draft = FoodEditDraft(fields: .init(food: nil))
        let first = draft.beginScan()
        draft.receive(reading, for: first)
        let second = draft.beginScan()
        draft.fields.nutrients[.sugar] = nil
        draft.receive(reading, for: second)
        draft.cancelScan()

        #expect(draft.readFromLabel)
        #expect(draft.fieldRevision == 1)
        #expect(draft.fields.nutrients.sugar == nil)
        #expect(draft.fields.nutrients.salt == 0.1)
    }

    @Test func stoppedAndSupersededScansCannotAffectTheCurrentDraft() {
        var draft = FoodEditDraft(fields: .init(food: nil))
        let stopped = draft.beginScan()
        draft.fields.kcal = 70
        draft.cancelScan()
        draft.receive(reading, for: stopped)
        #expect(draft.pendingReading == nil)
        #expect(draft.fields.kcal == 70)

        let superseded = draft.beginScan()
        let current = draft.beginScan()
        draft.receive(reading, for: superseded)
        #expect(draft.scanID == current)
        #expect(draft.fields.kcal == 70)
        draft.receive(reading, for: current)
        #expect(draft.fields.kcal == 62)

        draft.fields.kcal = 71
        draft.receive(reading, for: current)
        #expect(draft.fields.kcal == 71)
        #expect(draft.fieldRevision == 1)
    }
}
