import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct NoteInsertMenuTests {
    private let reference = "![Bild](attachment:3F2504E0-4F89-41D3-9A0C-0305E82C3301)"

    @Test func inserting_atTheCursor_getsItsOwnLine() {
        let text = "Vorher Nachher"
        let cursor = text.index(text.startIndex, offsetBy: 7)
        let result = NoteInsertMenu.inserting(reference, into: text, replacing: cursor..<cursor)
        #expect(result.text == "Vorher \n\(reference)\nNachher")
        #expect(result.cursorOffset == "Vorher \n\(reference)\n".count)
    }

    @Test func inserting_withoutCursor_appendsAtTheEnd() {
        #expect(NoteInsertMenu.inserting(reference, into: "Text", replacing: nil).text == "Text\n\(reference)\n")
        #expect(NoteInsertMenu.inserting(reference, into: "Text\n", replacing: nil).text == "Text\n\(reference)\n")
        #expect(NoteInsertMenu.inserting(reference, into: "", replacing: nil).text == "\(reference)\n")
    }

    @Test func inserting_replacesASelection_andKeepsLineBreaksOnce() {
        let text = "a\nXXX\nb"
        let range = text.index(text.startIndex, offsetBy: 2)..<text.index(text.startIndex, offsetBy: 5)
        #expect(NoteInsertMenu.inserting(reference, into: text, replacing: range).text == "a\n\(reference)\nb")
    }

    @Test func deleteAttachment_undoRestoresEveryReferenceAndKeepsOtherText() {
        let id = UUID()
        let file = MarkdownText.reference(for: id, name: "Plan [neu].pdf", isImage: false)
        let original = "Text\n\(file)\n\(reference)\n\(file)"
        var draft = original
        let state = NoteInsertState()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let title = String(localized: "Datei")
        state.deleteAttachment(id, title: title, from: draft, undo: undo, save: { draft = $0 }, canRestore: { draft == $0 })
        #expect(draft == "Text\n\(reference)")
        state.finishAttachmentUndo(undo, unlessUnchanged: draft)
        #expect(undo.notice?.title == title)
        undo.perform()
        #expect(draft == original)
        #expect(undo.notice == nil)
    }

    @Test func deleteAttachment_doesNotOverwriteLaterEdits() {
        let id = UUID()
        let original = MarkdownText.reference(for: id, name: "Scan", isImage: false)
        let state = NoteInsertState()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let title = String(localized: "Scan")
        var draft = original
        state.deleteAttachment(id, title: title, from: draft, undo: undo, save: { draft = $0 }, canRestore: { draft == $0 })
        #expect(draft.isEmpty)
        #expect(undo.notice?.title == title)
        draft = "Neuer Text"
        // The user can tap Undo before the editor observes the change.
        undo.perform()
        #expect(draft == "Neuer Text")

        state.deleteAttachment(id, title: title, from: original, undo: undo, save: { draft = $0 }, canRestore: { _ in true })
        draft = "Weitere Änderung"
        state.finishAttachmentUndo(undo, unlessUnchanged: draft)
        #expect(undo.notice == nil)
        undo.perform()
        #expect(draft == "Weitere Änderung")
    }

    @Test func deleteAttachment_missingReferenceLeavesDraftAndNoticeAlone() {
        let state = NoteInsertState()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        undo.showDeletion("Other") {}
        let noticeID = undo.notice?.id
        state.deleteAttachment(UUID(), title: String(localized: "Bild"), from: reference, undo: undo,
                               save: { _ in Issue.record("Unexpected save") }, canRestore: { _ in true })
        #expect(undo.notice?.id == noticeID)
    }

    // MARK: Menu entries

    @Test func groups_offerCaptureAndCreate() {
        let groups = NoteInsertMenu.groups(canTakePhoto: true, canScan: true)
        #expect(groups.map { $0.group } == [.capture, .create])
        #expect(groups[0].entries == [.choosePhoto, .takePhoto, .scanDocument, .chooseFile, .paste])
        #expect(groups[1].entries == [.drawing, .table])
    }

    @Test func insertMenu_hidesScanWithoutDocumentCamera() {
        let withoutScanner = NoteInsertMenu.groups(canTakePhoto: true, canScan: false)
        #expect(!withoutScanner.flatMap { $0.entries }.contains(.scanDocument))
        #expect(withoutScanner[0].entries == [.choosePhoto, .takePhoto, .chooseFile, .paste])
        let withoutCamera = NoteInsertMenu.groups(canTakePhoto: false, canScan: false)
        #expect(withoutCamera[0].entries == [.choosePhoto, .chooseFile, .paste])
        #expect(withoutCamera[1].entries == [.drawing, .table])
    }
}
