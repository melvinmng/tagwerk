import PencilKit
import PhotosUI
import SwiftUI
import Synchronization
import TagwerkCore
import UniformTypeIdentifiers

/// The attachments of the note editor: the insert menu, the pickers' results and the reference that goes into the text.
extension NoteEditorView {
    var insertMenu: some View {
        NoteInsertMenu(onChoosePhoto: { isChoosingPhotos = true }, onTakePhoto: { isTakingPhoto = true },
                       onScanDocument: startScan, onPaste: { providers in imports.start { await addPasted(providers) } },
                       onChooseFile: { isChoosingFile = true }, onDrawing: startDrawing, onTable: startNewTable)
    }

    // MARK: Scanning

    /// Opens the document camera (in the UI tests the test pages stand in for it).
    func startScan() {
        if let count = UITestMode.scanPageCount {
            addScan(pages: DocumentScanner.testPages(count: count))
        } else {
            inserts.cover = .scan
        }
    }

    /// Stores the scanned pages as one PDF, named by the day, and puts its reference at the cursor. No pages (the scan was
    /// cancelled) change nothing.
    func addScan(pages: [UIImage]) {
        guard !pages.isEmpty, let attachments = store.attachments else { return }
        let day = PlanDay(date: UITestMode.now(), calendar: environment.planning.calendar)
        let name = ScanPDFBuilder.fileName(for: day, existing: attachments.attachments(of: noteID).map(\.fileName))
        let pageCount = pages.count
        imports.start {
            let pdf = await Task.detached(priority: .userInitiated) {
                ScanPDFBuilder.pdf(pages: pages)
            }.value
            // The page may have closed or locked the note while the PDF was built (see `NoteImportGate`).
            guard mayWriteImport else { return }
            var scanID: UUID?
            run { () throws -> NoteAttachmentRecord in
                let record = try attachments.addData(pdf, fileName: name, type: .pdf, role: .scan, to: noteID, pageCount: pageCount)
                scanID = record.id
                return record
            } insert: { record in
                MarkdownText.reference(for: record.id, name: (name as NSString).deletingPathExtension, isImage: false)
            }
            if let scanID { recognizeText(ofScan: scanID) }
        }
    }

    /// Recognises the text of a scan in the background; the page shows "Text erkannt" when it is done.
    func recognizeText(ofScan id: UUID) {
        guard let attachments = store.attachments else { return }
        ScanTextRecognition.start(for: id, store: attachments) { [inserts] in inserts.revision += 1 }
    }

    /// Starts recognition for the scans of this note that have none yet, e.g. after the app was closed during a run.
    func resumeTextRecognition() {
        for id in store.attachments?.scansAwaitingRecognition(of: noteID) ?? [] { recognizeText(ofScan: id) }
    }

    /// Puts the recognised text of a scan into the note as a paragraph below the reference. An own save of the page.
    func insertRecognizedText(ofScan id: UUID) {
        guard let recognized = store.attachments?.record(id: id)?.recognizedText, !recognized.isEmpty else { return }
        let updated = MarkdownText.insertingParagraph(recognized, belowReferenceTo: id, in: text)
        guard updated != text else { return }
        text = updated
        saveText()
    }

    // MARK: Drawing

    /// Opens the full-screen canvas for a new drawing.
    func startDrawing() {
        inserts.cover = .drawing(DrawingSession(editing: nil, drawing: PKDrawing()))
    }

    /// A drawing of the canvas is finished. A new one goes into the note as a picture reference at the cursor (an empty one
    /// inserts nothing); an edited one keeps its reference and shows the new picture.
    func finishDrawing(editing id: UUID?, drawing: PKDrawing) {
        guard let attachments = store.attachments else { return }
        if let id {
            do {
                try DrawingAttachment.update(drawing, id: id, store: attachments)
                inserts.revision += 1
            } catch {
                failureText = String(localized: "Die Zeichnung ließ sich nicht sichern.")
            }
        } else if !drawing.strokes.isEmpty {
            run { () throws -> (id: UUID, reference: String) in
                try DrawingAttachment.insert(drawing, into: noteID, store: attachments)
            } insert: { $0.reference }
        }
    }

    // MARK: Attachment menus

    func deleteAttachment(_ id: UUID, title: String) {
        guard mayWriteImport, store.note(id: noteID)?.text == lastSavedText else { return }
        inserts.deleteAttachment(id, title: title, from: text, undo: environment.undo) { value in
            selection = nil
            text = value
            saveText()
        } canRestore: { updated in
            mayWriteImport && text == updated && store.note(id: noteID)?.text == updated
                && store.attachments?.record(id: id) != nil
        }
    }

    /// The long-press menu only operates on attachments belonging to this note.
    func attachmentMenu(for url: URL) -> UIMenu? {
        guard url.scheme?.lowercased() == MarkdownText.attachmentScheme, let id = HTMLSanitizer.attachmentID(inReference: url.absoluteString),
              let record = store.attachments?.record(id: id), record.noteID == noteID, !record.isCompanion,
              let role = NoteAttachmentStore.Role(rawValue: record.roleRaw) else { return nil }
        switch role {
        case .drawing: return drawingMenu(for: id)
        case .scan: return scanMenu(for: record)
        case .plain: return plainMenu(for: record)
        case .strokes: return nil
        }
    }

    private func plainMenu(for record: NoteAttachmentRecord) -> UIMenu {
        let id = record.id
        let isImage = UTType(record.typeIdentifier)?.conforms(to: .image) == true
        var actions = [UIAction(title: String(localized: "Öffnen"), image: UIImage(systemName: "eye")) { _ in openAttachment(id) }]
        if !isImage { actions.append(renameAction(for: id)) }
        actions.append(shareAction(for: id))
        actions.append(deleteAction(for: id, title: isImage ? String(localized: "Bild") : String(localized: "Datei")))
        return UIMenu(children: actions)
    }

    private func drawingMenu(for id: UUID) -> UIMenu {
        let strokes = store.attachments.flatMap { DrawingAttachment.strokes(of: id, store: $0) }
        let edit = UIAction(title: String(localized: "Bearbeiten"), image: UIImage(systemName: "pencil.tip.crop.circle"),
                            attributes: strokes == nil ? .disabled : []) { _ in
            if let strokes { inserts.cover = .drawing(DrawingSession(editing: id, drawing: strokes)) }
        }
        return UIMenu(children: [edit, shareAction(for: id), deleteAction(for: id, title: String(localized: "Zeichnung"))])
    }

    private func scanMenu(for record: NoteAttachmentRecord) -> UIMenu {
        let id = record.id
        var actions = [UIAction(title: String(localized: "Öffnen"), image: UIImage(systemName: "doc.viewfinder")) { _ in openAttachment(id) }]
        if let recognized = record.recognizedText, !recognized.isEmpty {
            actions.append(UIAction(title: String(localized: "Erkannten Text einfügen"), image: UIImage(systemName: "text.append")) { _ in
                insertRecognizedText(ofScan: id)
            })
            actions.append(UIAction(title: String(localized: "Erkannten Text kopieren"), image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = recognized
            })
        } else if record.recognizedText != nil {
            // Recognition found nothing or failed: a new try.
            actions.append(UIAction(title: String(localized: "Text erkennen"), image: UIImage(systemName: "text.viewfinder")) { _ in
                if let attachments = store.attachments {
                    attachments.setRecognizedTextPending(for: id)
                    inserts.revision += 1
                    recognizeText(ofScan: id)
                }
            })
        }
        actions.append(renameAction(for: id))
        actions.append(shareAction(for: id))
        actions.append(deleteAction(for: id, title: String(localized: "Scan")))
        return UIMenu(children: actions)
    }

    private func renameAction(for id: UUID) -> UIAction {
        UIAction(title: String(localized: "Umbenennen"), image: UIImage(systemName: "pencil")) { _ in
            guard mayWriteImport, let record = store.attachments?.record(id: id), record.noteID == noteID else { return }
            inserts.renaming = NoteInsertState.Renaming(id: id, name: (record.fileName as NSString).deletingPathExtension)
        }
    }

    private func shareAction(for id: UUID) -> UIAction {
        UIAction(title: String(localized: "Teilen"), image: UIImage(systemName: "square.and.arrow.up")) { _ in
            if let url = store.attachments?.exportURL(for: id) { inserts.sharing = NoteInsertState.Sharing(urls: [url]) }
        }
    }

    private func deleteAction(for id: UUID, title: String) -> UIAction {
        UIAction(title: String(localized: "Löschen"), image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
            deleteAttachment(id, title: title)
        }
    }

    /// Scans use the base name as their label. Imported files show the full name, including the extension.
    func renameAttachment(_ id: UUID, to name: String) {
        guard mayWriteImport, store.note(id: noteID)?.text == lastSavedText,
              let attachments = store.attachments, let record = attachments.record(id: id), record.noteID == noteID,
              MarkdownText.attachmentIDs(in: text).contains(id) else { return }
        let previousName = record.fileName
        attachments.rename(id, to: name)
        guard record.fileName != previousName else { return }
        let label = record.roleRaw == NoteAttachmentStore.Role.scan.rawValue
            ? (record.fileName as NSString).deletingPathExtension : record.fileName
        text = MarkdownText.renamingReference(of: id, to: label, in: text)
        saveText()
    }

    // MARK: Actions

    /// Whether an import that waited may still write into the note: not cancelled, the page still holds the stored text of
    /// this note, the note is not locked, trashed or gone. Checked after every wait of an import and before every write.
    var mayWriteImport: Bool {
        !hasConflict && NoteImportGate.mayWrite(noteID: noteID, store: store, lock: environment.noteLock, isLoaded: isLoaded, wasDeleted: wasDeleted)
    }

    func addPhotos(_ items: [PhotosPickerItem]) async {
        for item in items {
            let data = try? await item.loadTransferable(type: Data.self)
            // The download may take long; the note can be locked or closed meanwhile.
            guard mayWriteImport else { return }
            guard let data else {
                failureText = Self.message(for: .unreadable)
                continue
            }
            add(data: data)
        }
    }

    func addPasted(_ providers: [NSItemProvider]) async {
        for provider in providers {
            let data = await Self.imageData(from: provider)
            guard mayWriteImport else { return }
            guard let data else {
                failureText = Self.message(for: .unreadable)
                continue
            }
            add(data: data)
        }
    }

    /// The bytes of the picture on the clipboard, in the best image type the provider has.
    static func imageData(from provider: NSItemProvider) async -> Data? {
        guard let type = provider.registeredTypeIdentifiers.compactMap(UTType.init).first(where: { $0.conforms(to: .image) }) else { return nil }
        struct WaitState {
            var cancelled = false
            var progress: Progress?
            var continuation: CheckedContinuation<Data?, Never>?
        }
        let state = Mutex(WaitState())
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                var immediateCancellation = false
                state.withLock { current in
                    if current.cancelled || Task.isCancelled {
                        current.cancelled = true
                        immediateCancellation = true
                    } else {
                        current.continuation = continuation
                    }
                }
                if immediateCancellation {
                    continuation.resume(returning: nil)
                    return
                }
                let progress = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                    let pending = state.withLock { current -> CheckedContinuation<Data?, Never>? in
                        let resolved = current.continuation
                        current.continuation = nil
                        return resolved
                    }
                    pending?.resume(returning: data)
                }
                let cancelledDuringStart = state.withLock { current -> Bool in
                    if current.cancelled || Task.isCancelled {
                        current.cancelled = true
                        return true
                    }
                    current.progress = progress
                    return false
                }
                if cancelledDuringStart {
                    progress.cancel()
                    let pending = state.withLock { current -> CheckedContinuation<Data?, Never>? in
                        let resolved = current.continuation
                        current.continuation = nil
                        return resolved
                    }
                    pending?.resume(returning: nil)
                }
            }
        } onCancel: {
            let (progress, pending) = state.withLock { current -> (Progress?, CheckedContinuation<Data?, Never>?) in
                current.cancelled = true
                let p = current.progress
                let c = current.continuation
                current.progress = nil
                current.continuation = nil
                return (p, c)
            }
            progress?.cancel()
            pending?.resume(returning: nil)
        }
    }

    func add(data: Data) {
        guard let attachments = store.attachments else { return }
        run { try attachments.addImage(data: data, to: noteID).id } insert: { id in
            MarkdownText.reference(for: id, name: String(localized: "Bild"), isImage: true)
        }
    }

    func add(image: UIImage) {
        guard let attachments = store.attachments else { return }
        run { try attachments.addImage(image, to: noteID).id } insert: { id in
            MarkdownText.reference(for: id, name: String(localized: "Bild"), isImage: true)
        }
    }

    func addFile(_ url: URL) {
        guard let attachments = store.attachments else { return }
        run { try attachments.addFile(at: url, to: noteID, convertingImages: true) } insert: { record in
            let isImage = record.typeIdentifier == UTType.jpeg.identifier
            return MarkdownText.reference(for: record.id, name: record.fileName, isImage: isImage)
        }
    }

    /// Stores an attachment and puts its reference into the text; shows a failure as an alert.
    /// Nothing is stored while the page does not hold the note's text, so no attachment is left without its reference.
    func run<Result>(_ store: () throws -> Result, insert reference: (Result) -> String) {
        guard mayWriteImport else { return }
        do {
            let result = try store()
            insertReference(reference(result))
        } catch let failure as NoteAttachmentStore.Failure {
            failureText = Self.message(for: failure)
        } catch {
            failureText = Self.message(for: .unreadable)
        }
    }

    /// Inserts the reference at the cursor (at the end without one) and switches to writing, so the user sees where it went.
    func insertReference(_ reference: String) {
        // Never write into a text that is not loaded: it would be saved over the stored note.
        guard isLoaded, !wasDeleted else { return }
        var range: Range<String.Index>?
        if case .selection(let selected)? = selection?.indices { range = selected }
        let result = NoteInsertMenu.inserting(reference, into: text, replacing: range)
        text = result.text
        selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: result.cursorOffset))
        mode = .edit
        saveText()
    }

    // MARK: Texts

    static func message(for failure: NoteAttachmentStore.Failure) -> String {
        switch failure {
        case .tooLarge: String(localized: "Die Datei ist größer als \(NoteAttachmentStore.maximumFileBytes / 1_048_576) MB und lässt sich nicht anhängen.")
        case .notAnImage: String(localized: "Das ist kein Bild, das sich anhängen lässt.")
        case .unreadable: String(localized: "Die Datei ließ sich nicht lesen.")
        }
    }
}
