import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct ShoppingInputTests {
    @Test func preview_onlyForSeveralOrDictated() {
        let one = [ParsedItem(name: "Kaffee", quantity: nil)]
        #expect(!ShoppingInput.needsPreview(items: one, wasDictated: false))
        #expect(ShoppingInput.needsPreview(items: one, wasDictated: true))
        #expect(ShoppingInput.needsPreview(items: one + one, wasDictated: false))
        #expect(!ShoppingInput.needsPreview(items: [], wasDictated: true))
    }

    @Test func draft_keepsOnlyTheThreeFailedSourcesAndAllowsEditing() {
        let first = (1...20).map { "Artikel\($0)" }
        let submitted = ShoppingInput.Draft(first.joined(separator: ",") + "; zwei kg Mehl und 1 l Milch, three cans beans")
        #expect(submitted.items.map(\.name) == first + ["Mehl", "Milch", "Beans"])
        var draft = submitted
        let remaining = draft.finish(submitted, report: .init(added: first, failed: ["Mehl", "Milch", "Beans"], failedIndices: [20, 21, 22]))
        #expect(remaining == 3)
        #expect(draft.text == "zwei kg Mehl, 1 l Milch, three cans beans")
        #expect(draft.items.map(\.quantity) == ["2 kg", "1 l", "3 cans"])
        draft.edit("4 kg Mehl, 1 l Milch, three cans beans")
        #expect(draft.items.first?.quantity == "4 kg")
        let retry = draft
        let left = draft.finish(retry, report: .init(added: ["Mehl", "Milch", "Beans"]))
        #expect(left == 0 && draft.text.isEmpty && draft.items.isEmpty)
    }

    @Test func draft_mapsFailuresAfterChipRemovalIncludingLaterFailures() {
        let rest = (6...20).map { "Artikel\($0)" }
        let first = ["2 Milch", "zwei Milch", "3 Milch", "Eier", "Salz"] + rest
        var draft = ShoppingInput.Draft(first.joined(separator: ", ") + ", 5 Milch, 2 kg Reis")
        draft.removeChip(at: 0)
        #expect(draft.items.count == 21)
        #expect(draft.text.hasPrefix("zwei Milch, 3 Milch"))
        let submitted = draft
        let report = ShoppingModel.AddReport(added: rest, reopened: ["Eier"], alreadyOnList: ["Milch"],
                                             failed: ["Milch", "Salz", "Milch", "Reis"], failedIndices: [0, 3, 19, 20], errorMessage: "Fehler")
        let remaining = draft.finish(submitted, report: report)
        #expect(remaining == 4)
        #expect(draft.text == "zwei Milch, Salz, 5 Milch, 2 kg Reis")
        #expect(draft.items.map(\.name) == ["Milch", "Salz", "Milch", "Reis"])
    }

    @Test func draft_removedChipStaysRemovedThroughEditingAndCompleteFailure() {
        var draft = ShoppingInput.Draft("Reis, Reis, Milch")
        draft.removeChip(at: 1)
        draft.edit(draft.text + ", Zucker")
        let submitted = draft
        let report = ShoppingModel.AddReport(failed: ["Reis", "Milch", "Zucker"], failedIndices: [0, 1, 2])
        let remaining = draft.finish(submitted, report: report)
        #expect(remaining == 3 && draft.text == "Reis, Milch, Zucker")
    }

    @Test func draft_keepsThePreviewForOneDictatedFailureUntilSuccess() {
        let submitted = ShoppingInput.Draft("ein Brot und zwei Eier", wasDictated: true)
        var draft = submitted
        let remaining = draft.finish(submitted, report: .init(added: ["Brot"], failed: ["Eier"], failedIndices: [1]))
        #expect(remaining == 1 && draft.text == "zwei Eier" && draft.showsChips)
        let retry = draft
        let left = draft.finish(retry, report: .init(added: ["Eier"]))
        #expect(left == 0 && !draft.wasDictated)
        draft.edit("Butter")
        #expect(!draft.showsChips)
    }

    @Test func draft_lateResultDoesNotReplaceNewOrRetypedText() {
        let submitted = ShoppingInput.Draft("Reis, Milch", wasDictated: true)
        var draft = submitted
        draft.edit("Kaffee")
        let remaining = draft.finish(submitted, report: .init(added: ["Reis"], failed: ["Milch"], failedIndices: [1]))
        #expect(remaining == 0 && draft.text == "Kaffee")
        draft.edit("")
        draft.edit(submitted.text)
        let left = draft.finish(submitted, report: .init(added: ["Reis", "Milch"]))
        #expect(left == 0 && draft.text == "Reis, Milch" && !draft.wasDictated)
    }

    @Test func feedback_texts() {
        #expect(ShoppingInput.feedback(.init(added: ["Kaffee", "Reis", "Zwiebeln"]), remainingCount: 0) == "3 hinzugefügt")
        #expect(ShoppingInput.feedback(.init(alreadyOnList: ["Eier"]), remainingCount: 0) == "Eier steht schon drauf")
        #expect(ShoppingInput.feedback(.init(alreadyOnList: ["Eier", "Milch"]), remainingCount: 0) == "Eier, Milch stehen schon drauf")
        #expect(ShoppingInput.feedback(.init(reopened: ["Kaffee"]), remainingCount: 0) == "Kaffee wieder geöffnet")
        #expect(ShoppingInput.feedback(.init(added: ["Reis"], alreadyOnList: ["Eier"]), remainingCount: 3)
                == "1 hinzugefügt · Eier steht schon drauf · 3 im Entwurf")
    }

    @Test func feedback_quantityChangesKeepOtherGroupsAndRetryCount() {
        let report = ShoppingModel.AddReport(added: ["Reis"], reopened: ["Eier"], alreadyOnList: ["Milch", "Tee"],
                                             quantityChanges: [.init(name: "Milch", quantity: "2 l")],
                                             failed: ["Brot"], failedIndices: [4], errorMessage: "Schreibfehler")
        #expect(ShoppingInput.feedback(report, remainingCount: 1)
                == "1 hinzugefügt · Menge für Milch auf 2 l geändert · Tee steht schon drauf · Eier wieder geöffnet · Schreibfehler · 1 im Entwurf")
    }

    @Test func feedback_failureAppendsTheErrorText() {
        let report = ShoppingModel.AddReport(added: ["Reis"], failed: ["Eier"], failedIndices: [1], errorMessage: "Kein Zugriff auf diese Quelle.")
        #expect(ShoppingInput.feedback(report, remainingCount: 1) == "1 hinzugefügt · Kein Zugriff auf diese Quelle. · 1 im Entwurf")
        #expect(ShoppingInput.feedback(.init(), remainingCount: 0) == "")
    }

    @Test func chipTitle_showsQuantityBeforeName() {
        #expect(ShoppingInput.chipTitle(ParsedItem(name: "Zwiebeln", quantity: "2")) == "＋ 2 Zwiebeln")
        #expect(ShoppingInput.chipTitle(ParsedItem(name: "Kaffee", quantity: nil)) == "＋ Kaffee")
    }

    @Test func rowLabel_namesQuantityAndState() {
        let item = ShoppingItem(id: "1", name: "Hafermilch", quantity: "2 Packungen")
        #expect(ShoppingInput.accessibilityLabel(item) == "Hafermilch, 2 Packungen, nicht erledigt")
        #expect(ShoppingInput.accessibilityLabel(ShoppingItem(id: "2", name: "Eier", isCompleted: true)) == "Eier, erledigt")
    }
}

@MainActor
struct ShoppingLanguageChipTests {
    private let germanApp = Locale(identifier: "de_DE")

    @Test func chip_togglesBetweenTheTwoLanguages_andStoresAFixedValue() {
        let settings = AppSettings()
        settings.shoppingLanguage = "de-DE"
        settings.toggleShoppingLanguage()
        #expect(settings.shoppingLanguage == "en-US")
        settings.toggleShoppingLanguage()
        #expect(settings.shoppingLanguage == "de-DE")
    }

    @Test func chip_fromLikeRecipes_switchesToTheOtherLanguage() {
        let settings = AppSettings()
        settings.recipeLanguage = "en-US"
        #expect(settings.shoppingLanguage == "recipes" && settings.contentLanguages.shoppingLanguage(locale: germanApp) == .english)
        settings.toggleShoppingLanguage()
        #expect(settings.shoppingLanguage == "de-DE", "a fixed value, so changing the recipe language later does not switch the list")
        settings.recipeLanguage = "de-DE"
        #expect(settings.contentLanguages.shoppingLanguage(locale: germanApp) == .german)
        settings.recipeLanguage = "en-US"
        #expect(settings.contentLanguages.shoppingLanguage(locale: germanApp) == .german)
    }

    @Test func chip_fromLikeTheApp_switchesToTheOtherLanguage() {
        let settings = AppSettings()
        settings.shoppingLanguage = "auto"
        // The tests run in German: the list follows the app in German, so a tap makes it English.
        settings.toggleShoppingLanguage()
        #expect(settings.shoppingLanguage == (VoiceLanguage.from(locale: .current) == .german ? "en-US" : "de-DE"))
    }

    @Test func dictationAtShopping_usesTheShoppingLanguage() {
        let settings = AppSettings()
        settings.voiceRecognitionLanguage = "de-DE"
        settings.shoppingLanguage = "en-US"
        #expect(settings.dictationLanguage(at: .shopping) == .english)
        #expect(settings.dictationLanguage(at: .notes) == .german)
        settings.toggleShoppingLanguage()
        #expect(settings.dictationLanguage(at: .shopping) == .german)
    }
}
