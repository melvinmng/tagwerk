import Foundation
import Testing
@testable import Tagwerk

struct ShareNoteDraftTests {
    @Test func comparesTheFullEditorTextIncludingWhitespaceAndDeletion() {
        let original = "Title\n\n[Page](https://example.com)"
        var draft = ShareNoteDraft(initialText: original, importedNoteID: nil)
        #expect(!draft.hasChanges)
        draft.text += "\n"
        #expect(draft.hasChanges)
        draft.text = ""
        #expect(draft.hasChanges)
        draft.text = original
        #expect(!draft.hasChanges)
    }

    @Test func bothTextAndFolderMustBeRestoredToClearChanges() {
        var draft = ShareNoteDraft(initialText: "Title", importedNoteID: nil)
        draft.destination = .draft(folderID: UUID())
        #expect(draft.hasChanges)
        draft.text = "Edited"
        draft.destination = .draft(folderID: nil)
        #expect(draft.hasChanges)
        draft.destination = .draft(folderID: UUID())
        draft.text = "Title"
        #expect(draft.hasChanges)
        draft.destination = .draft(folderID: nil)
        #expect(!draft.hasChanges)
    }

    @Test func attachmentRetriesIgnoreDraftChangesAfterCreationAndOnReopen() {
        let noteID = UUID()
        var draft = ShareNoteDraft(initialText: "Title", importedNoteID: nil)
        draft.text = "Edited"
        draft.destination = .draft(folderID: UUID())
        #expect(draft.hasChanges)
        draft.destination = .saved(noteID: noteID)
        #expect(!draft.hasChanges)
        let resumed = ShareNoteDraft(initialText: "Title", importedNoteID: noteID)
        #expect(resumed.destination == .saved(noteID: noteID))
        #expect(!resumed.hasChanges)
    }
}
