import PDFKit
import SwiftData
import SwiftUI
import TagwerkCore
import UniformTypeIdentifiers

extension RecallStore {
    /// Stage the cropped bytes and commit both rows together. The original PDF stays in Books.
    func saveExcerpt(_ image: UIImage, source: RecallSource) throws -> UUID {
        guard let sources, sources.settings.notesModuleEnabled != false, let files = sources.notes.attachments,
              files.context === context, let page = source.page, source.kind == .book,
              case .book(let id, _) = try target(for: source), let book = sources.books.book(id),
              try BookPDF.digest(sources.books.file(id)) == id, !ChatRegistry.containsCredential(book.title),
              let data = image.jpegData(compressionQuality: NoteAttachmentStore.imageQuality),
              data.count <= NoteAttachmentStore.maximumFileBytes else { throw Failure.sourceUnavailable }
        let attachment = UUID()
        let title = String(localized: "PDF-Ausschnitt · Seite \(page)")
        let reference = MarkdownText.reference(for: attachment, name: title, isImage: true)
        let text = title + "\n" + reference
        let note = NoteRecord(text: text)
        let lines = LearningOutline.blocks(markdown: text).map { LearningDocument.Line(id: $0.id, gaps: [:]) }
        let document = LearningDocument(digest: CloudSnapshot.digest(Data(text.utf8)), deckID: UUID(),
                                        lines: lines, folded: [], pdfSource: source)
        note.learningData = try JSONEncoder().encode(document)
        if context.hasChanges { try context.save() }
        let url = try files.restore(id: attachment, noteID: note.id, fileName: "Excerpt.jpg",
                                    typeIdentifier: UTType.jpeg.identifier, createdAt: .now, data: data)
        context.insert(note)
        do { try context.save() }
        catch {
            context.rollback()
            files.removeFiles(at: [url])
            throw error
        }
        files.cloudFilesDidChange()
        sources.notes.noteExternalInsert()
        noteExternalChange()
        return note.id
    }

    func pdfSource(for noteID: UUID) -> RecallSource? {
        guard let data = availableDocument(noteID)?.learningData,
              let value = try? JSONDecoder().decode(LearningDocument.self, from: data),
              value.version == 1, let source = value.pdfSource, source.kind == .book, source.page != nil,
              canDetach(source) else { return nil }
        return source
    }
}

struct LearningPDF: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let book: ReadingBook
    let page: Int
    @State private var rendered: UIImage?
    @State private var crop = RecallOcclusion.Mask(left: 0, top: 0, right: 10_000, bottom: 10_000)
    @State private var failure = false
    @State private var noteID: UUID?
    @State private var masking = false

    var body: some View {
        NavigationStack {
            Group {
                if let noteID {
                    if environment.recall.availableDocument(noteID) != nil {
                        List {
                            Text("Der Ausschnitt ist als Lerndokument gespeichert.")
                            Button("Image occlusion") { masking = true }
                                .accessibilityIdentifier("learning.excerpt.masks")
                        }
                        .sheet(isPresented: $masking) { LearningMediaEditor(noteID: noteID) }
                    } else { Text("Quelle oder Karte nicht verfügbar") }
                } else if let rendered, let source = try? book.recallSource(page: page),
                          environment.recall.canDetach(source) {
                    Form {
                        Section {
                            LearningMaskedImage(image: rendered, masks: [crop], target: crop.id,
                                                hideAll: false, revealed: true, draw: { crop = $0 })
                            LearningEdges(rect: $crop)
                        } footer: {
                            Text("Ziehe einen Rahmen über die Seite oder passe die Ränder an.")
                        }
                        Button("Ausschnitt als Lerndokument sichern") {
                            do {
                                guard let image = Self.crop(rendered, area: crop) else { throw BookPDF.Failure.unreadable }
                                noteID = try environment.recall.saveExcerpt(image, source: source)
                            } catch { failure = true }
                        }
                        .accessibilityIdentifier("learning.excerpt.save")
                    }
                } else {
                    ProgressView().onAppear { load() }
                }
            }
            .navigationTitle("PDF-Ausschnitt erstellen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.close) { dismiss() } }
            }
        }
        .privacySensitive()
        .alert("PDF nicht verfügbar", isPresented: $failure) { Button("OK") { dismiss() } }
    }

    static func crop(_ image: UIImage, area: RecallOcclusion.Mask) -> UIImage? {
        guard area.valid, image.imageOrientation == .up, let cg = image.cgImage else { return nil }
        let size = CGSize(width: cg.width, height: cg.height)
        let rect = area.frame(in: size).integral.intersection(CGRect(origin: .zero, size: size))
        guard let result = cg.cropping(to: rect) else { return nil }
        return UIImage(cgImage: result)
    }

    private func load() {
        do {
            let url = environment.books.file(book.id)
            let pdf = try BookPDF.document(url)
            guard environment.modules.isEnabled(.notes), let source = try? book.recallSource(page: page),
                  environment.recall.canDetach(source), try BookPDF.digest(url) == book.id,
                  let item = pdf.page(at: page - 1) else { throw BookPDF.Failure.damaged }
            let bounds = item.bounds(for: .mediaBox)
            let edge = NoteAttachmentStore.maximumImageEdge
            guard bounds.width.isFinite, bounds.height.isFinite, min(bounds.width, bounds.height) > 0,
                  max(bounds.width, bounds.height) / min(bounds.width, bounds.height) <= edge,
                  let image = NoteAttachmentStore.render(item, edge: edge) else { throw BookPDF.Failure.unreadable }
            rendered = image
        } catch { failure = true }
    }
}

/// PDF text never inherits permission to send note selections to a cloud model.
struct LearningBookDrafts: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    let excerpt: BookExcerpt
    @State private var text: String?
    @State private var failed = false

    private var available: Bool {
        guard phase == .active, environment.modules.isEnabled(.books), environment.modules.isEnabled(.recall),
              let book = environment.books.book(excerpt.book.id), book.valid, environment.books.stored(book.id),
              let source = try? book.recallSource(page: excerpt.pages.lowerBound),
              excerpt.pages.upperBound <= book.pages, environment.recall.canDetach(source) else { return false }
        if let selection = excerpt.selection { return selection.pages == excerpt.pages }
        return book.chapters == excerpt.book.chapters && book.schedule?.chapters.contains(excerpt.pages) == true
    }

    var body: some View {
        Group {
            if available, let text, let source = try? excerpt.book.recallSource(page: excerpt.pages.lowerBound) {
                LearningDrafts(passage: text, available: { available }, pdfSource: source)
            } else if failed || !available {
                VStack {
                    Text("Der ausgewählte PDF-Text ist nicht verfügbar.")
                    Button("Schließen") { dismiss() }
                }
            } else {
                ProgressView()
            }
        }
        .privacySensitive()
        .task(id: phase) {
            guard available, text == nil else { return }
            if let selection = excerpt.selection {
                text = selection.text
                return
            }
            let id = excerpt.book.id
            let url = environment.books.file(id)
            let pages = excerpt.pages
            let worker = Task.detached { try BookPDF.studyText(url, bookID: id, pages: pages) }
            do {
                let content = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, available else { return }
                text = content
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
