import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct RecipeRevisionUndoTests {
    private func recipe(language: VoiceLanguage = .german) -> RecipeImporter.Result {
        let flour = RecipeImporter.Candidate(name: "Mehl", quantity: "200 g", category: "Vorrat", alreadyOnList: false)
        let salt = RecipeImporter.Candidate(name: "Salz", quantity: nil, category: "Vorrat", alreadyOnList: false)
        return RecipeImporter.Result(title: "Teig", servings: nil, candidates: [flour, salt], steps: ["Kneten."],
                                     sourceURL: URL(string: "https://example.com/recipe"), language: language)
    }

    private func revised(_ current: RecipeImporter.Result) -> RecipeImporter.Result {
        var answer = current
        answer.title = "Brot"
        answer.servings = 4
        answer.steps = ["Kneten.", "Backen."]
        answer.candidates[0].quantity = "500 g"
        answer.candidates.removeLast()
        return answer
    }

    @Test(arguments: [VoiceLanguage.german, .english])
    func noteUndo_restoresTheDisplayedAndSerializedRecipe(language: VoiceLanguage) async throws {
        let original = recipe(language: language)
        let draft = RecipeDraftModel(result: original) { current, _, _, _ in revised(current) }
        let section = PreviewFollowUpSection(draft: draft, availability: .available, place: .notes, footer: "")
        #expect(section.undoAction == nil)

        await draft.send("Als Brot")
        #expect(draft.title == "Brot" && draft.servings == 4 && draft.note.steps == ["Kneten.", "Backen."])
        #expect(draft.note.ingredients == ["500 g Mehl"] && draft.note.servings == 4)

        let undo = try #require(section.undoAction)
        undo()
        #expect(draft.current == original && draft.servings == nil && section.undoAction == nil)
        #expect(draft.followUp.reply.isEmpty)
        let saved = try #require(RecipeNote.parse(draft.note.markdown(language: language)))
        #expect(saved == RecipeNote(title: "Teig", ingredients: ["200 g Mehl", "Salz"], steps: ["Kneten."], sourceURL: original.sourceURL))
    }

    @Test func shoppingUndo_keepsUserServingsSelectionAndQuantitySeparateFromTheNote() async throws {
        let draft = RecipeDraftModel(result: recipe()) { current, _, _, _ in revised(current) }
        let section = PreviewFollowUpSection(draft: draft, availability: .available, place: .shopping, footer: "")
        let flour = draft.rows[0]
        draft.edit(flour.edited(name: "Dinkelmehl", category: "Vorrat"))
        draft.toggle(draft.rows[1].id)
        let overrides = [flour.id: "1 Packung"]
        draft.servings = 3

        await draft.send("Als Brot")
        #expect(draft.servings == 3 && draft.followUp.overwritten == [flour.id])
        let undo = try #require(section.undoAction)
        undo()

        let addition = RecipeResultView.addition(for: draft, cookingServings: 6, overrides: overrides, fromNote: false, savesNote: true)
        let items = addition.items.map { RecipeImporter.listItem(for: $0, locale: draft.current.language.locale) }
        #expect(items == [ParsedItem(name: "Dinkelmehl", quantity: "1 Packung")])
        #expect(draft.followUp.mark(of: flour.id) == .byUser && draft.followUp.overwritten.isEmpty)
        let note = try #require(addition.note)
        #expect(note == RecipeNote(title: "Teig", servings: 3, ingredients: ["200 g Dinkelmehl", "Salz"],
                                  steps: ["Kneten."], sourceURL: draft.current.sourceURL))
    }

    @Test func shoppingUndo_removesOnlyTheAutomaticallySuppliedServings() async throws {
        let draft = RecipeDraftModel(result: recipe()) { current, _, _, _ in
            var answer = current
            answer.servings = 2
            return answer
        }
        let section = PreviewFollowUpSection(draft: draft, availability: .available, place: .shopping, footer: "")
        await draft.send("Für wie viele?")
        #expect(RecipeResultView.canAdd(base: draft.servings, selectedCount: draft.selectedCandidates.count))
        let addition = RecipeResultView.addition(for: draft, cookingServings: 4, overrides: [:], fromNote: false, savesNote: true)
        #expect(addition.items.first?.quantity == "400 g" && addition.note?.servings == 2)
        let undo = try #require(section.undoAction)
        undo()
        #expect(!RecipeResultView.canAdd(base: draft.servings, selectedCount: draft.selectedCandidates.count))
        #expect(draft.current.servings == nil)
    }

    @Test func focusedUndo_keepsThePreviousWholeRecipeRevision() async {
        let draft = RecipeDraftModel(result: recipe()) { current, _, focus, _ in
            guard focus != nil else { return revised(current) }
            var answer = current
            answer.title = "Ignored"
            answer.steps = []
            answer.servings = 9
            answer.candidates[0].name = "Dinkelmehl"
            return answer
        }
        await draft.send("Als Brot")
        let before = draft.current
        draft.followUp.focus = draft.rows[0].id
        await draft.send("Mit Dinkel")
        #expect(draft.candidates[0].name == "Dinkelmehl" && draft.title == "Brot" && draft.servings == 4)
        draft.undo()
        #expect(draft.current == before && !draft.followUp.canUndo)
    }

    @Test func metadataOnlyAnswer_replacesTheUndoStepEvenWhenRowsAreUnchanged() async {
        let draft = RecipeDraftModel(result: recipe()) { current, _, _, message in
            if message == "Als Brot" { return revised(current) }
            var answer = current
            answer.steps = ["Ruhen lassen.", "Backen."]
            return answer
        }
        await draft.send("Als Brot")
        let before = draft.current
        await draft.send("Teig ruhen lassen")
        #expect(draft.current.steps.first == "Ruhen lassen." && draft.followUp.canUndo)
        draft.undo()
        #expect(draft.current == before && !draft.followUp.canUndo)
    }

    @Test func unchangedAnswerAndUnchangedEdit_preserveTheLastUndoStep() async {
        let original = recipe()
        let draft = RecipeDraftModel(result: original) { current, _, _, message in
            message == "Als Brot" ? revised(current) : current
        }
        await draft.send("Als Brot")
        await draft.send("Passt das?")
        draft.edit(draft.rows[0])
        draft.undo()
        #expect(draft.current == original)
    }

    @Test func aManualTitleMatchingTheAnswerStillBelongsToTheUser() async {
        let draft = RecipeDraftModel(result: recipe()) { current, _, _, _ in revised(current) }
        draft.title = "Brot"
        await draft.send("Als Brot")
        draft.undo()
        #expect(draft.note.title == "Brot" && draft.note.steps == ["Kneten."])
    }

    @Test func undo_doesNotReplaceManualEntriesOrAcceptALateAnswer() async {
        let gate = Gate()
        let draft = RecipeDraftModel(result: recipe()) { current, _, _, message in
            guard message == "Später" else { return revised(current) }
            await gate.wait()
            var late = current
            late.candidates[0].quantity = "800 g"
            late.steps = ["Abkühlen lassen."]
            return late
        }
        await draft.send("Als Brot")
        draft.title = "Mein Teig"
        draft.servings = 6
        let pending = Task { await draft.send("Später") }
        await gate.waitUntilEntered()
        draft.undo()
        gate.open()
        await pending.value
        #expect(draft.note.title == "Mein Teig" && draft.note.servings == 6)
        #expect(draft.note.ingredients == ["200 g Mehl", "Salz"] && draft.note.steps == ["Kneten."])
        #expect(!draft.followUp.canUndo)
    }
}
