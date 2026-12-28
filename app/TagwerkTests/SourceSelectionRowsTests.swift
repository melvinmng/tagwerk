import RemindersKit
import Testing
@testable import Tagwerk

struct SourceSelectionRowsTests {
    private let items = [
        ListInfo(id: "work", title: "Universität", colorHex: nil, kind: .local),
        ListInfo(id: "personal", title: "Privat", colorHex: nil, kind: .local),
        ListInfo(id: "shopping", title: "Einkauf", colorHex: nil, kind: .local)
    ]

    @Test func nameSearchIsCaseAndAccentInsensitiveAndKeepsOverallCounts() {
        let rows = makeRows(query: "  UNIVERSITAT\n")

        #expect(rows.selectable.map(\.id) == ["work"])
        #expect(rows.fixed.isEmpty)
        #expect(rows.availableCount == 2)
        #expect(rows.activeCount == 1)
    }

    @Test func activeFilterAndNameSearchBothApplyToSelectableRows() {
        #expect(makeRows(query: "Privat").selectable.map(\.id) == ["personal"])
        let active = makeRows(query: "Privat", onlyActive: true)

        #expect(active.selectable.isEmpty)
        #expect(active.availableCount == 2)
        #expect(active.activeCount == 1)
    }

    @Test func matchingFixedSourceStaysInTheFixedSectionInActiveMode() {
        let rows = makeRows(query: "Einkauf", onlyActive: true)

        #expect(rows.selectable.isEmpty)
        #expect(rows.fixed.map(\.id) == ["shopping"])
        #expect(rows.activeCount == 1)
    }

    @Test func whitespaceOnlySearchKeepsAllRowsInTheirOriginalOrder() {
        let rows = makeRows(query: " \n")

        #expect(!rows.isSearching)
        #expect(rows.selectable.map(\.id) == ["work", "personal"])
        #expect(rows.fixed.map(\.id) == ["shopping"])
    }

    private func makeRows(query: String, onlyActive: Bool = false) -> SourceSelectionRows {
        SourceSelectionRows(items: items, selectedIDs: ["work", "shopping"], lockedIDs: ["shopping"],
                            onlyActive: onlyActive, query: query)
    }
}
