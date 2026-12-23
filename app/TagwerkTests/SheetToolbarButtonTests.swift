import Testing
import UIKit
@testable import Tagwerk

struct SheetToolbarButtonTests {
    @MainActor
    @Test func standardActionsHaveDistinctNamesAndAvailableSymbols() {
        let actions: [(SheetToolbarButton.Kind, String, String)] = [
            (.cancel, "Abbrechen", "xmark"), (.close, "Schließen", "xmark"),
            (.save, "Sichern", "checkmark"), (.done, "Fertig", "checkmark"),
            (.add, "Hinzufügen", "checkmark"), (.apply, "Übernehmen", "checkmark"),
            (.create, "Anlegen", "checkmark")
        ]
        for (action, key, symbol) in actions {
            #expect(action.title.key == key)
            #expect(action.symbol == symbol)
            #expect(UIImage(systemName: action.symbol) != nil)
        }
    }
}
