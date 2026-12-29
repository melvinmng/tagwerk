import Foundation

/// Keep the original editor content for the lifetime of the sheet, including folder picker round trips.
struct ShareNoteDraft {
    private let initialText: String
    var text: String
    var destination: ShareNoteDestination

    init(initialText: String, importedNoteID: UUID?) {
        self.initialText = initialText
        text = initialText
        destination = ShareNoteDestination(importedNoteID: importedNoteID)
    }

    var hasChanges: Bool {
        guard case .draft(let folderID) = destination else { return false }
        return folderID != nil || text != initialText
    }
}
