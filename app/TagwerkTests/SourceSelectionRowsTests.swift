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

    @Test func bulkActivationAddsMatchingInactiveIDsAndKeepsExistingSelection() {
        let archive = ListInfo(id: "archive", title: "Privat Archiv", colorHex: nil, kind: .local)
        let rows = SourceSelectionRows(items: items + [archive], selectedIDs: ["work", "unavailable"],
                                       lockedIDs: ["shopping"], onlyActive: false, query: "privat")

        #expect(rows.activatableIDs == ["archive", "personal"])
        #expect(rows.deactivatableIDs.isEmpty)
        #expect(rows.activatingVisible(requestedIDs: ["archive", "personal", "shopping"])
                == ["archive", "personal", "unavailable", "work"])
    }

    @Test func bulkDeactivationKeepsHiddenLockedAndUnavailableIDs() {
        let rows = SourceSelectionRows(items: items, selectedIDs: ["work", "personal", "shopping", "unavailable"],
                                       lockedIDs: ["shopping"], onlyActive: true, query: "Universität")

        #expect(rows.activatableIDs.isEmpty)
        #expect(rows.deactivatableIDs == ["work"])
        #expect(rows.deactivatingVisible(confirmedIDs: ["work", "personal", "shopping", "unavailable"])
                == ["personal", "shopping", "unavailable"])
    }

    @Test func confirmationDoesNotDeactivateSourcesSelectedAfterThePrompt() {
        let confirmed = makeRows(query: "").deactivatableIDs
        let latest = SourceSelectionRows(items: items, selectedIDs: ["work", "personal", "shopping"],
                                         lockedIDs: ["shopping"], onlyActive: false, query: "")

        #expect(latest.deactivatingVisible(confirmedIDs: confirmed) == ["personal", "shopping"])
    }

    @Test func bulkActionsWithoutChangesDoNotReplaceTheSelection() {
        let lockedOnly = makeRows(query: "Einkauf")
        #expect(lockedOnly.activatingVisible(requestedIDs: ["shopping"]) == nil)
        #expect(lockedOnly.deactivatingVisible(confirmedIDs: ["shopping"]) == nil)

        let active = makeRows(query: "", onlyActive: true)
        #expect(active.activatingVisible(requestedIDs: ["personal"]) == nil)
        #expect(active.deactivatingVisible(confirmedIDs: ["work"]) == ["shopping"])
    }

    private func makeRows(query: String, onlyActive: Bool = false) -> SourceSelectionRows {
        SourceSelectionRows(items: items, selectedIDs: ["work", "shopping"], lockedIDs: ["shopping"],
                            onlyActive: onlyActive, query: query)
    }
}
