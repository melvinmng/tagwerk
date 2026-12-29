import Foundation
import Testing
@testable import Tagwerk

struct NoteTrashDeletionTests {
    private let first = UUID()
    private let second = UUID()
    private let deletedAt = Date(timeIntervalSinceReferenceDate: 123)

    @Test func globalActionRequiresAnUnfilteredNonemptyTrash() throws {
        let visible = [(first, deletedAt), (second, deletedAt)]
        #expect(NoteTrashDeletion(visible: visible, scope: .all, isSearching: true) == nil)
        #expect(NoteTrashDeletion(visible: [], scope: .all, isSearching: false) == nil)
        let deletion = try #require(NoteTrashDeletion(visible: visible, scope: .all, isSearching: false))
        #expect(Set(deletion.ids) == [first, second])
    }

    @Test func selectionExcludesHiddenUnselectedAndLiveNotes() throws {
        let hidden = UUID()
        let live = UUID()
        let visible = [(first, deletedAt), (second, deletedAt), (live, nil)]
        let selection: Set<UUID> = [first, hidden, live]
        let deletion = try #require(NoteTrashDeletion(visible: visible, scope: .selected(selection), isSearching: true))
        #expect(Set(deletion.ids) == [first])
        #expect(NoteTrashDeletion(visible: visible, scope: .selected([hidden]), isSearching: true) == nil)
        #expect(NoteTrashDeletion(visible: visible, scope: .selected([]), isSearching: false) == nil)
    }

    @Test func filterChangesCanOnlyShrinkPendingDeletion() throws {
        let deletion = try #require(NoteTrashDeletion(visible: [(first, deletedAt), (second, deletedAt)],
                                                      scope: .selected([first, second]), isSearching: true))
        let narrowed = try #require(deletion.restricted(to: [(first, deletedAt)]))
        let expanded = try #require(narrowed.restricted(to: [(first, deletedAt), (second, deletedAt), (UUID(), deletedAt)]))
        #expect(Set(expanded.ids) == [first])
        #expect(expanded.restricted(to: [(second, deletedAt)]) == nil)
    }

    @Test func restoredRetrashedAndNewEntriesNeverMatchTheOriginalConfirmation() throws {
        let deletion = try #require(NoteTrashDeletion(visible: [(first, deletedAt), (second, deletedAt)],
                                                      scope: .all, isSearching: false))
        #expect(!deletion.contains(id: first, deletedAt: nil))
        #expect(!deletion.contains(id: second, deletedAt: deletedAt.addingTimeInterval(1)))
        #expect(!deletion.contains(id: UUID(), deletedAt: deletedAt))
        #expect(!deletion.contains(id: UUID(), deletedAt: nil))
    }
}
