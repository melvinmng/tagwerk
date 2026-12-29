import Foundation
import Testing
@testable import TagwerkCore

struct AdviceListSearchTests {
    private let card = AdviceCard(
        number: 1, part: 1, title: "Title marker", format: .habit, ordinal: 1, source: "Source marker",
        front: AdviceSection(id: "front", heading: "Front heading", text: "Front content"),
        back: [
            AdviceSection(id: "first", heading: "First heading", text: "First content"),
            AdviceSection(id: "last", heading: "Last heading", text: "Last content")
        ]
    )

    @Test(arguments: ["title", "source", "section", "front heading", "front content",
                      "first heading", "first content", "last heading", "last content"])
    func matchesEveryListAndCardField(query: String) {
        #expect(card.matchesListSearch(query, partText: "Section marker"))
    }

    @Test func trimsWhitespaceAndMatchesWithoutCaseOrDiacritics() {
        #expect(card.matchesListSearch("  FRONT CONTENT\n", partText: ""))
        let accented = AdviceCard(number: 2, part: 1, title: "Zuhören", format: .habit, ordinal: 2,
                                  source: "", front: card.front, back: [])
        #expect(accented.matchesListSearch("zuhoren", partText: ""))
    }

    @Test func emptySearchKeepsOrderAndNonmatchesAreExcluded() {
        let cards = [card, AdviceCard(number: 2, part: 1, title: "Other", format: .habit, ordinal: 2,
                                      source: "", front: card.front, back: [])]
        #expect(cards.filter { $0.matchesListSearch(" \n", partText: "") }.map(\.number) == [1, 2])
        #expect(cards.filter { $0.matchesListSearch("last content", partText: "") }.map(\.number) == [1])
        #expect(!card.matchesListSearch("absent", partText: "Section marker"))
    }
}
