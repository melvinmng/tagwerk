import Foundation
import Testing
@testable import TagwerkCore

struct ShoppingShareTextTests {
    @Test func preservesSectionAndRowOrderIncludingDuplicatesAndOther() {
        let fresh = UUID(), bakery = UUID()
        let sections = [
            ShoppingSection(categoryID: fresh, items: [
                ShoppingItem(id: "private-1", name: "Zwiebeln", quantity: "2"),
                ShoppingItem(id: "private-2", name: "Äpfel", quantity: "1,5 kg"),
                ShoppingItem(id: "private-3", name: "Äpfel", quantity: "1 Becher"),
            ]),
            ShoppingSection(categoryID: UUID(), items: [
                ShoppingItem(id: "private-4", name: "Käse", isCompleted: true),
            ]),
            ShoppingSection(categoryID: bakery, items: [
                ShoppingItem(id: "private-5", name: "Brot"),
            ]),
            ShoppingSection(categoryID: nil, items: [
                ShoppingItem(id: "private-6", name: "Tee", isCompleted: true),
                ShoppingItem(id: "private-7", name: "Sternfrucht"),
            ]),
        ]
        let preview = ShoppingShareText(sections: sections) { id in
            if id == fresh { return "Wochenmarkt" }
            if id == bakery { return "Bäckerei" }
            return "Sonstiges"
        }
        #expect(preview?.text == """
        Wochenmarkt
        • 2 Zwiebeln
        • 1,5 kg Äpfel
        • 1 Becher Äpfel

        Bäckerei
        • Brot

        Sonstiges
        • Sternfrucht
        """)
        #expect(preview?.omittedQuantity == false)
    }

    @Test func noPreviewForEmptyOrCompletedSections() {
        let completed = ShoppingItem(id: "done", name: "Brot", isCompleted: true)
        #expect(ShoppingShareText(sections: []) { _ in "Other" } == nil)
        let sections = [ShoppingSection(categoryID: UUID(), items: []), ShoppingSection(categoryID: nil, items: [completed])]
        #expect(ShoppingShareText(sections: sections) { _ in "Other" } == nil)
    }

    @Test(arguments: ["500g", "1000 ml", "1.5 l", "2 Flaschen", "3 bags", "½ TL", "2–3 Stück", "2x"])
    func keepsTheDisplayedQuantity(_ quantity: String) {
        let preview = shareItem(notes: quantity)
        #expect(preview?.text == "Other\n• \(quantity) Milk")
        #expect(preview?.omittedQuantity == false)
    }

    @Test(arguments: ["2 l\nPrivate note", "Only for Alex", "2 bottles for Alex", "1 kg (private)", "123456", "18:30"])
    func omitsAmbiguousNotesEvenWhenTheyStartWithAnAmount(_ notes: String) {
        let preview = shareItem(notes: notes)
        #expect(preview?.text == "Other\n• Milk")
        #expect(preview?.omittedQuantity == true)
    }

    private func shareItem(notes: String) -> ShoppingShareText? {
        let parsed = ShoppingItem.quantity(fromNotes: notes)
        let item = ShoppingItem(id: "private", name: "Milk", quantity: parsed.quantity, hasLongNotes: parsed.hasLongNotes)
        return ShoppingShareText(sections: [ShoppingSection(categoryID: nil, items: [item])]) { _ in "Other" }
    }
}
