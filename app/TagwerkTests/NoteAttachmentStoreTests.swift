import Foundation
import ImageIO
import SwiftData
import Testing
import TagwerkCore
import UIKit
import UniformTypeIdentifiers
@testable import Tagwerk

/// Pictures and files of the notes. All files are invented and live in a temporary folder.
@MainActor
struct NoteAttachmentStoreTests {
    final class Clock { var now = testNow() }
    let container: ModelContainer
    let clock = Clock()
    let directory: URL
    let attachments: NoteAttachmentStore
    let notes: NoteStore

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        directory = FileManager.default.temporaryDirectory.appending(path: "attachments-" + UUID().uuidString, directoryHint: .isDirectory)
        let clock = self.clock
        attachments = NoteAttachmentStore(context: container.mainContext, directory: directory, now: { clock.now })
        notes = NoteStore(context: container.mainContext, now: { clock.now }, attachments: attachments)
    }

    private func makeImage(width: CGFloat = 4000, height: CGFloat = 3000) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func makeFile(named name: String, bytes: Int) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "source-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func filesOnDisk() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    @Test func addImage_storesDownscaledJPEG() throws {
        let note = try #require(notes.create(text: "Foto"))
        let record = try attachments.addImage(makeImage(), to: note.id)
        #expect(record.noteID == note.id && record.fileName == "Foto.jpg" && record.typeIdentifier == "public.jpeg")
        let data = try #require(attachments.data(for: record.id))
        #expect(record.byteCount == data.count)
        let stored = try #require(UIImage(data: data))
        let longestEdge = max(stored.size.width * stored.scale, stored.size.height * stored.scale)
        #expect(longestEdge == NoteAttachmentStore.maximumImageEdge)
        #expect(filesOnDisk() == ["\(record.id.uuidString).jpg"])
        #expect(attachments.attachments(of: note.id).map(\.id) == [record.id])
    }

    @Test func displays_namesSizeAndKind() throws {
        let note = try #require(notes.create(text: "Anhänge"))
        let image = try attachments.addImage(makeImage(width: 40, height: 30), to: note.id)
        let file = try attachments.addFile(at: makeFile(named: "Rechnung.pdf", bytes: 2048), to: note.id)
        let other = try #require(notes.create(text: "Andere"))
        let foreign = try attachments.addFile(at: makeFile(named: "Fremd.pdf", bytes: 10), to: other.id)
        let displays = attachments.displays(of: note.id)
        #expect(Set(displays.keys) == [image.id, file.id])
        #expect(displays[foreign.id] == nil)
        #expect(displays[file.id]?.name == "Rechnung.pdf" && displays[file.id]?.kind == .file)
        #expect(displays[file.id]?.detail == ByteCountFormatter.string(fromByteCount: 2048, countStyle: .file))
        #expect(displays[image.id]?.kind == .image && displays[image.id]?.name == "Foto.jpg")
    }

    @Test func addImage_fromData_andFromNonImage() throws {
        let note = try #require(notes.create(text: "Foto"))
        let png = try #require(makeImage(width: 100, height: 50).pngData())
        let record = try attachments.addImage(data: png, to: note.id)
        #expect(record.fileName == "Foto.jpg")
        #expect(throws: NoteAttachmentStore.Failure.notAnImage) { try attachments.addImage(data: Data("kein Bild".utf8), to: note.id) }
    }

    @Test func addFile_copiesAndRecordsSize() throws {
        let note = try #require(notes.create(text: "Datei"))
        let source = try makeFile(named: "Rechnung.PDF", bytes: 2048)
        let record = try attachments.addFile(at: source, to: note.id)
        #expect(record.fileName == "Rechnung.PDF" && record.byteCount == 2048 && record.typeIdentifier == "com.adobe.pdf")
        let url = try #require(attachments.url(for: record.id))
        #expect(url.lastPathComponent == "\(record.id.uuidString).pdf")
        #expect(try Data(contentsOf: url).count == 2048)
        // The original stays where it was.
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(attachments.summary.count == 1 && attachments.summary.bytes == 2048)
    }

    @Test(arguments: [1000, 1])
    func addFile_convertsPNGToDownscaledJPEG(sourceHeight: Int) throws {
        let noteID = UUID()
        let source = try makeFile(named: "Recipe.PNG", bytes: 0)
        try makePNG(color: .red, size: CGSize(width: 5000, height: CGFloat(sourceHeight))).write(to: source)

        let record = try attachments.addFile(at: source, to: noteID, convertingImages: true)
        let data = try #require(attachments.data(for: record.id))
        let imageSource = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
        #expect(record.fileName == "Recipe.jpg")
        #expect(record.typeIdentifier == UTType.jpeg.identifier)
        let encodedType = try #require(CGImageSourceGetType(imageSource))
        #expect(encodedType as String == UTType.jpeg.identifier)
        #expect(image.width == Int(NoteAttachmentStore.maximumImageEdge))
        #expect(image.height == (sourceHeight == 1 ? 1 : 410))
        #expect(attachments.displays(of: noteID)[record.id]?.kind == .image)
    }

    @Test func addFile_reencodesJPEGWithoutExifAndGPS() throws {
        let source = try makeFile(named: "Photo.jpeg", bytes: 0)
        let pixels = try #require(makeImage(width: 40, height: 30).cgImage)
        let destination = try #require(CGImageDestinationCreateWithURL(source as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let metadata: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:29 12:00:00"],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 48.0, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 9.0, kCGImagePropertyGPSLongitudeRef: "E"
            ]
        ]
        CGImageDestinationAddImage(destination, pixels, metadata as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        let original = try #require(CGImageSourceCreateWithURL(source as CFURL, nil))
        let originalProperties = try #require(CGImageSourceCopyPropertiesAtIndex(original, 0, nil) as? [String: Any])
        try #require(originalProperties[kCGImagePropertyExifDictionary as String] != nil)
        try #require(originalProperties[kCGImagePropertyGPSDictionary as String] != nil)

        let record = try attachments.addFile(at: source, to: UUID(), convertingImages: true)
        let storedURL = try #require(attachments.url(for: record.id))
        let stored = try #require(CGImageSourceCreateWithURL(storedURL as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(stored, 0, nil) as? [String: Any])
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        #expect(record.fileName == "Photo.jpg")
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal as String] == nil)
        #expect(properties[kCGImagePropertyGPSDictionary as String] == nil)
    }

    @Test func addFile_convertsHEICToJPEG() throws {
        let bundle = Bundle(for: Clock.self)
        let source = try #require(bundle.url(forResource: "NoteAttachmentPhoto", withExtension: "heic"))
        let record = try attachments.addFile(at: source, to: UUID(), convertingImages: true)
        let data = try #require(attachments.data(for: record.id))
        let imageSource = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(record.fileName == "NoteAttachmentPhoto.jpg")
        let encodedType = try #require(CGImageSourceGetType(imageSource))
        #expect(encodedType as String == UTType.jpeg.identifier)
    }

    @Test(arguments: ["Document.pdf", "Readme.txt"])
    func addFile_keepsDocumentsAsFileAttachments(name: String) throws {
        let noteID = UUID()
        let source = try makeFile(named: name, bytes: 32)
        let original = name.hasSuffix(".pdf") ? makePDF(pageColors: [.red]) : Data("Plain text".utf8)
        try original.write(to: source)
        let record = try attachments.addFile(at: source, to: noteID, convertingImages: true)
        #expect(record.fileName == name)
        #expect(attachments.data(for: record.id) == original)
        #expect(attachments.displays(of: noteID)[record.id]?.kind == .file)
    }

    @Test func addFile_rejectsUnreadableImageWithoutStoringIt() throws {
        let source = try makeFile(named: "Broken.heic", bytes: 8)
        #expect(throws: NoteAttachmentStore.Failure.notAnImage) {
            try attachments.addFile(at: source, to: UUID(), convertingImages: true)
        }
        #expect(attachments.records().isEmpty && filesOnDisk().isEmpty)
    }

    @Test func addFile_over25MB_throwsTooLarge() throws {
        let note = try #require(notes.create(text: "Datei"))
        let source = try makeFile(named: "gross.bin", bytes: NoteAttachmentStore.maximumFileBytes + 1)
        #expect(throws: NoteAttachmentStore.Failure.tooLarge) { try attachments.addFile(at: source, to: note.id) }
        #expect(attachments.records().isEmpty && filesOnDisk().isEmpty)
        // Exactly the limit is fine.
        let limit = try makeFile(named: "genau.bin", bytes: NoteAttachmentStore.maximumFileBytes)
        #expect(try attachments.addFile(at: limit, to: note.id).byteCount == NoteAttachmentStore.maximumFileBytes)
    }

    @Test func addFile_missingFile_throwsUnreadable() throws {
        let note = try #require(notes.create(text: "Datei"))
        #expect(throws: NoteAttachmentStore.Failure.unreadable) {
            try attachments.addFile(at: directory.appending(path: "gibt-es-nicht.pdf"), to: note.id)
        }
    }

    @Test func removeUnreferenced_deletesOnlyDroppedOnes() throws {
        let note = try #require(notes.create(text: "Anhänge"))
        let other = try #require(notes.create(text: "Andere Notiz"))
        let kept = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 10), to: note.id)
        let dropped = try attachments.addFile(at: makeFile(named: "b.pdf", bytes: 10), to: note.id)
        let foreign = try attachments.addFile(at: makeFile(named: "c.pdf", bytes: 10), to: other.id)
        let text = "Siehe " + MarkdownText.reference(for: kept.id, name: "a.pdf", isImage: false)
        attachments.removeUnreferenced(noteID: note.id, text: text)
        #expect(attachments.url(for: kept.id) != nil)
        #expect(attachments.url(for: dropped.id) == nil && attachments.record(id: dropped.id) == nil)
        // Another note's attachment is never touched.
        #expect(attachments.url(for: foreign.id) != nil)
        #expect(filesOnDisk().count == 2)
    }

    @Test func trash_keepsAttachments() throws {
        let note = try #require(notes.create(text: "Anhang"))
        let record = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 10), to: note.id)
        notes.trash(note.id)
        #expect(attachments.url(for: record.id) != nil)
        notes.restore(note.id)
        #expect(attachments.url(for: record.id) != nil)
        // Deleting a folder only moves its notes to the trash.
        let folder = try notes.createFolder(name: "Ordner")
        notes.move(noteIDs: [note.id], to: folder.id)
        try notes.deleteFolder(folder.id)
        #expect(attachments.url(for: record.id) != nil && note.deletedAt != nil)
    }

    @Test func moveOpenNote_savesPendingTextAndKeepsNoteAndAttachmentIDs() throws {
        let settings = try AppSettings.current(in: container.mainContext)
        let lock = NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        let destination = try notes.createFolder(name: "Archiv")
        let note = try #require(notes.create(text: "Text"))
        let id = note.id
        let file = try attachments.addFile(at: makeFile(named: "Datei.txt", bytes: 10), to: id)
        let pendingText = "Neue Zeile\n" + MarkdownText.reference(for: file.id, name: file.fileName, isImage: false)

        notes.moveOpenNote(id, to: destination.id, lock: lock) {
            #expect(note.folderID == nil)
            notes.updateText(id, text: pendingText)
        }

        let reader = NoteStore(context: ModelContext(container))
        #expect(reader.notes(.folder(destination.id)).map(\.id) == [id])
        #expect(reader.note(id: id)?.text == pendingText)
        #expect(reader.notes(.own).isEmpty)
        #expect(attachments.attachments(of: id).map(\.id) == [file.id])
        #expect(attachments.data(for: file.id) == Data(repeating: 7, count: 10))
    }

    @Test func emptyTrash_deletesAttachments() throws {
        let trashed = try #require(notes.create(text: "Weg"))
        let live = try #require(notes.create(text: "Bleibt"))
        let goneID = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 10), to: trashed.id).id
        let keptID = try attachments.addFile(at: makeFile(named: "b.pdf", bytes: 10), to: live.id).id
        notes.trash(trashed.id)
        let lock = NoteLock(settings: try AppSettings.current(in: container.mainContext), authenticator: FakeDeviceOwnerAuthenticator())
        let deletion = try #require(NoteTrashDeletion(notes: notes.notes(.trash), scope: .all, isSearching: false))
        notes.trash(live.id)
        let revision = attachments.revision
        notes.deleteFromTrash(deletion, lock: lock)
        #expect(attachments.url(for: goneID) == nil && attachments.url(for: keptID) != nil)
        #expect(filesOnDisk() == ["\(keptID.uuidString).pdf"])
        #expect(attachments.revision == revision + 1)
    }

    @Test func rollingBackStagedTrashDeletion_keepsAttachmentFileAndRecord() throws {
        let note = try #require(notes.create(text: "Keep until saved"))
        let id = try attachments.addFile(at: makeFile(named: "receipt.pdf", bytes: 10), to: note.id).id
        notes.trash(note.id)
        let url = try #require(attachments.url(for: id))
        let files = try attachments.stageDelete(noteIDs: [note.id])
        #expect(files == [url])
        #expect(FileManager.default.fileExists(atPath: url.path))
        container.mainContext.rollback()
        #expect(attachments.url(for: id) == url)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func purgeExpired_deletesAttachments() throws {
        let note = try #require(notes.create(text: "Alt"))
        let record = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 10), to: note.id)
        notes.trash(note.id)
        #expect(notes.purgeExpired(now: clock.now.addingTimeInterval(10 * 86_400)) == 0)
        #expect(attachments.url(for: record.id) != nil)
        #expect(notes.purgeExpired(now: clock.now.addingTimeInterval(31 * 86_400)) == 1)
        #expect(attachments.url(for: record.id) == nil && filesOnDisk().isEmpty)
    }

    @Test func delete_andDeleteIfEmpty_deleteAttachments() throws {
        let first = try #require(notes.create(text: "Eins"))
        let second = try #require(notes.create(text: "Zwei"))
        let a = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 10), to: first.id)
        let b = try attachments.addFile(at: makeFile(named: "b.pdf", bytes: 10), to: second.id)
        notes.delete(first.id)
        #expect(attachments.url(for: a.id) == nil)
        notes.updateText(second.id, text: "  ")
        notes.deleteIfEmpty(second.id)
        #expect(attachments.url(for: b.id) == nil && filesOnDisk().isEmpty)
    }

    @Test func purgeOrphans_removesFilesWithoutNote() throws {
        let live = try #require(notes.create(text: "Lebt"))
        let kept = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 10), to: live.id)
        let lost = try attachments.addFile(at: makeFile(named: "b.pdf", bytes: 10), to: UUID())
        // A file in the folder that no record knows.
        try Data("x".utf8).write(to: directory.appending(path: "\(UUID().uuidString).bin"))
        attachments.purgeOrphans(existingNoteIDs: [live.id])
        #expect(attachments.url(for: kept.id) != nil && attachments.record(id: lost.id) == nil)
        #expect(filesOnDisk() == ["\(kept.id.uuidString).pdf"])
    }

    @Test func purgeOrphans_withoutAnyNote_removesNothing() throws {
        let record = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 10), to: UUID())
        attachments.purgeOrphans(existingNoteIDs: [])
        #expect(attachments.url(for: record.id) != nil)
    }

    @Test func schema_containsNoteAttachmentRecord() {
        #expect(ModelContainerFactory.schema.entities.contains { $0.name == "NoteAttachmentRecord" })
    }

    // MARK: Duplicating

    @Test func duplicateAttachments_newRecordsNewFiles() throws {
        let source = try #require(notes.create(text: "Original"))
        let file = try attachments.addFile(at: makeFile(named: "Rechnung.pdf", bytes: 64), to: source.id)
        let image = try attachments.addImage(makeImage(width: 40, height: 30), to: source.id)
        let link = MarkdownText.reference(for: file.id, name: "Rechnung", isImage: false)
        let photo = MarkdownText.reference(for: image.id, name: "Foto", isImage: true)
        notes.updateText(source.id, text: "    Original\n\(link)\n\(photo)\n\(link)\n")
        clock.now = clock.now.addingTimeInterval(3_600)
        let target = try #require(notes.duplicate(source.id))
        let ids = MarkdownText.attachmentReferences(in: target.text)
        try #require(ids.count == 2)
        #expect(Set(ids).isDisjoint(with: [file.id, image.id]))
        let copiedFileID = ids[0]
        let copiedImageID = ids[1]
        #expect(target.text == MarkdownText.replacingAttachmentIDs(in: source.text, with: [file.id: copiedFileID, image.id: copiedImageID]))
        let copiedFile = try #require(attachments.record(id: copiedFileID))
        #expect(copiedFile.noteID == target.id && copiedFile.fileName == "Rechnung.pdf" && copiedFile.typeIdentifier == "com.adobe.pdf")
        #expect(copiedFile.byteCount == 64 && copiedFile.createdAt == file.createdAt)
        #expect(attachments.data(for: copiedFile.id) == attachments.data(for: file.id))
        let copiedImage = try #require(attachments.record(id: copiedImageID))
        #expect(copiedImage.fileName == "Foto.jpg" && copiedImage.noteID == target.id)
        #expect(attachments.attachments(of: target.id).count == 2 && filesOnDisk().count == 4)
    }

    @Test func duplicate_missingFileRollsBackEarlierFilesAndNote() throws {
        let source = try #require(notes.create(text: "Original"))
        let kept = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 8), to: source.id)
        let lost = try attachments.addFile(at: makeFile(named: "b.pdf", bytes: 8), to: source.id)
        let text = [kept, lost].map { MarkdownText.reference(for: $0.id, name: $0.fileName, isImage: false) }.joined(separator: "\n")
        notes.updateText(source.id, text: text)
        let lostURL = try #require(attachments.url(for: lost.id))
        try FileManager.default.removeItem(at: lostURL)
        let before = filesOnDisk()
        let revision = notes.revision
        #expect(notes.duplicate(source.id) == nil)
        #expect(notes.count == 1 && source.text == text && notes.revision == revision)
        #expect(filesOnDisk() == before && attachments.records().count == 2)
    }

    @Test func duplicate_rejectsForeignMissingAndCompanionReferences() throws {
        let source = try #require(notes.create(text: "Original"))
        let other = try #require(notes.create(text: "Privat", folderID: notes.ensureJournalFolder().id))
        let foreign = try attachments.addFile(at: makeFile(named: "Privat.pdf", bytes: 8), to: other.id)
        let drawing = try addDrawing(to: source)
        let before = filesOnDisk()
        for id in [foreign.id, UUID(), drawing.strokes.id] {
            notes.updateText(source.id, text: MarkdownText.reference(for: id, name: "Datei", isImage: false))
            #expect(notes.duplicate(source.id) == nil)
        }
        notes.updateText(source.id, text: "<a href=\"attachment&#58;\(foreign.id)\">Datei</a>")
        #expect(notes.duplicate(source.id) == nil)
        notes.updateText(source.id, text: "<img src=\"attachment&#58;\(drawing.picture.id)\">")
        #expect(notes.duplicate(source.id) == nil)
        #expect(notes.count == 2 && filesOnDisk() == before && attachments.records().count == 3)
    }

    @Test func duplicate_rejectsForeignOrUnreadableDrawingStrokes() throws {
        let source = try #require(notes.create(text: "Original"))
        let other = try #require(notes.create(text: "Andere"))
        let drawing = try addDrawing(to: source)
        notes.updateText(source.id, text: MarkdownText.reference(for: drawing.picture.id, name: "Bild", isImage: true))
        drawing.strokes.noteID = other.id
        let before = filesOnDisk()
        #expect(notes.duplicate(source.id) == nil && filesOnDisk() == before)
        drawing.strokes.noteID = source.id
        try FileManager.default.removeItem(at: attachments.fileURL(for: drawing.strokes))
        #expect(notes.duplicate(source.id) == nil)
        attachments.delete(ids: [drawing.strokes.id])
        #expect(notes.duplicate(source.id) == nil)
        #expect(notes.count == 2 && filesOnDisk().count == 1 && attachments.records().count == 1)
    }

    @Test func duplicate_failedCommitDiscardsOnlyStagedCopies() throws {
        let source = try #require(notes.create(text: "Original"))
        let drawing = try addDrawing(to: source)
        let before = filesOnDisk()
        let revision = attachments.revision
        var attempted = false
        let saved = attachments.duplicate(ids: [drawing.picture.id], from: source.id, to: UUID()) { mapping in
            attempted = mapping[drawing.picture.id] != nil
            return false
        }
        #expect(attempted && !saved && attachments.revision == revision)
        try container.mainContext.save()
        #expect(filesOnDisk() == before && attachments.records().count == 2)
    }

    @Test func duplicate_createsNoteInSameFolderWithRewrittenReferences() throws {
        let folder = try notes.createFolder(name: "Rezepte")
        let original = try #require(notes.create(text: "Curry", folderID: folder.id))
        let image = try attachments.addImage(makeImage(width: 40, height: 30), to: original.id)
        let file = try attachments.addFile(at: makeFile(named: "Quelle.pdf", bytes: 16), to: original.id)
        let text = "# Curry\n\n" + MarkdownText.reference(for: image.id, name: "Foto", isImage: true)
            + "\n" + MarkdownText.reference(for: file.id, name: "Quelle.pdf", isImage: false) + "\n"
        notes.updateText(original.id, text: text)
        original.isPinned = true
        let copy = try #require(notes.duplicate(original.id, text: "# Rotes Curry\n\n" + text.components(separatedBy: "\n\n")[1]))
        #expect(copy.id != original.id && copy.folderID == folder.id && copy.kind == .free && !copy.isPinned)
        let ids = MarkdownText.attachmentIDs(in: copy.text)
        #expect(ids.count == 2 && ids.isDisjoint(with: [image.id, file.id]))
        #expect(Set(attachments.attachments(of: copy.id).map(\.id)) == ids)
        #expect(copy.text.hasPrefix("# Rotes Curry"))
        // The original is untouched.
        #expect(original.text == text)
    }

    @Test func duplicate_copySurvivesDeletingTheOriginal() throws {
        let original = try #require(notes.create(text: "Curry"))
        let image = try attachments.addImage(makeImage(width: 40, height: 30), to: original.id)
        notes.updateText(original.id, text: "# Curry\n" + MarkdownText.reference(for: image.id, name: "Foto", isImage: true))
        let copy = try #require(notes.duplicate(original.id))
        notes.trash(original.id)
        let imageID = image.id
        let lock = NoteLock(settings: try AppSettings.current(in: container.mainContext), authenticator: FakeDeviceOwnerAuthenticator())
        let deletion = try #require(NoteTrashDeletion(notes: notes.notes(.trash), scope: .all, isSearching: false))
        notes.deleteFromTrash(deletion, lock: lock)
        #expect(attachments.url(for: imageID) == nil)
        let copiedID = try #require(MarkdownText.attachmentReferences(in: copy.text).first)
        #expect(attachments.url(for: copiedID) != nil)
        // Closing the copy's editor must not remove its pictures either.
        attachments.removeUnreferenced(noteID: copy.id, text: copy.text)
        #expect(attachments.url(for: copiedID) != nil)
    }

    @Test func duplicate_originalKeepsItsAttachments() throws {
        let original = try #require(notes.create(text: "Curry"))
        let image = try attachments.addImage(makeImage(width: 40, height: 30), to: original.id)
        notes.updateText(original.id, text: "# Curry\n" + MarkdownText.reference(for: image.id, name: "Foto", isImage: true))
        let copy = try #require(notes.duplicate(original.id))
        notes.delete(copy.id)
        #expect(attachments.url(for: image.id) != nil)
        #expect(attachments.attachments(of: original.id).map(\.id) == [image.id])
        #expect(MarkdownText.attachmentIDs(in: original.text) == [image.id])
    }

    // MARK: Generated data, roles and companions

    private func makePDF(pageColors: [UIColor], size: CGSize = CGSize(width: 200, height: 300)) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
            for color in pageColors {
                context.beginPage()
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
        }
    }

    private func makePNG(color: UIColor, size: CGSize = CGSize(width: 40, height: 30)) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// The colour of the middle pixel of a picture.
    private func centerPixel(of image: UIImage) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let cgImage = image.cgImage,
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return pixel }
        context.draw(cgImage, in: CGRect(x: -CGFloat(cgImage.width) / 2, y: -CGFloat(cgImage.height) / 2,
                                         width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
        return pixel
    }

    private func addDrawing(to note: NoteRecord) throws -> (picture: NoteAttachmentRecord, strokes: NoteAttachmentRecord) {
        let picture = try attachments.addData(makePNG(color: .white), fileName: "Zeichnung.png", type: .png, role: .drawing, to: note.id)
        let strokes = try attachments.addData(Data([1, 2, 3]), fileName: "Zeichnung.strokes", type: .data, role: .strokes, to: note.id,
                                              companionOf: picture.id)
        return (picture, strokes)
    }

    @Test func addData_storesRoleAndPageCount() throws {
        let note = try #require(notes.create(text: "Scan"))
        let pdf = makePDF(pageColors: [.red, .blue])
        let record = try attachments.addData(pdf, fileName: "Scan 20.11.2026.pdf", type: .pdf, role: .scan, to: note.id, pageCount: 2)
        #expect(record.roleRaw == "scan" && record.pageCount == 2 && record.companionOfID == nil && record.recognizedText == nil)
        #expect(record.fileName == "Scan 20.11.2026.pdf" && record.typeIdentifier == "com.adobe.pdf" && record.byteCount == pdf.count)
        #expect(attachments.data(for: record.id) == pdf)
        #expect(filesOnDisk() == ["\(record.id.uuidString).pdf"])
        // A picture or file that was added the usual way has no role.
        let plain = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 10), to: note.id)
        #expect(plain.roleRaw == "" && plain.pageCount == 0 && plain.companionOfID == nil)
    }

    @Test func addData_tooLargeThrows() throws {
        let note = try #require(notes.create(text: "Scan"))
        #expect(throws: NoteAttachmentStore.Failure.tooLarge) {
            try attachments.addData(Data(count: NoteAttachmentStore.maximumFileBytes + 1), fileName: "gross.pdf", type: .pdf, role: .scan, to: note.id)
        }
        #expect(attachments.records().isEmpty && filesOnDisk().isEmpty)
    }

    @Test func replaceData_keepsID() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        let record = try attachments.addData(makePNG(color: .red), fileName: "Zeichnung.png", type: .png, role: .drawing, to: note.id)
        let before = try #require(attachments.thumbnail(for: record.id))
        #expect(centerPixel(of: before)[0] > 200 && centerPixel(of: before)[2] < 60)
        let bigger = makePNG(color: .blue, size: CGSize(width: 80, height: 60))
        try attachments.replaceData(bigger, for: record.id)
        #expect(record.id == attachments.records().first?.id && attachments.records().count == 1)
        #expect(attachments.data(for: record.id) == bigger)
        #expect(attachments.record(id: record.id)?.byteCount == bigger.count)
        #expect(filesOnDisk() == ["\(record.id.uuidString).png"])
        // The cached small picture is not the old one.
        let after = try #require(attachments.thumbnail(for: record.id))
        #expect(centerPixel(of: after)[2] > 200 && centerPixel(of: after)[0] < 60)
        #expect(throws: NoteAttachmentStore.Failure.unreadable) { try attachments.replaceData(bigger, for: UUID()) }
        #expect(throws: NoteAttachmentStore.Failure.tooLarge) {
            try attachments.replaceData(Data(count: NoteAttachmentStore.maximumFileBytes + 1), for: record.id)
        }
    }

    @Test func companion_isFoundByParentAndRole() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        let drawing = try addDrawing(to: note)
        #expect(attachments.companion(of: drawing.picture.id, role: .strokes)?.id == drawing.strokes.id)
        #expect(attachments.companion(of: drawing.picture.id, role: .drawing) == nil)
        #expect(attachments.companion(of: UUID(), role: .strokes) == nil)
    }

    @Test func removeUnreferenced_takesCompanionWithParent() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        let drawing = try addDrawing(to: note)
        attachments.removeUnreferenced(noteID: note.id, text: "Kein Verweis mehr")
        #expect(attachments.records().isEmpty && filesOnDisk().isEmpty)
        #expect(attachments.record(id: drawing.strokes.id) == nil)
    }

    @Test func removeUnreferenced_keepsCompanionWhileParentReferenced() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        let drawing = try addDrawing(to: note)
        let text = MarkdownText.reference(for: drawing.picture.id, name: "Zeichnung", isImage: true)
        attachments.removeUnreferenced(noteID: note.id, text: text)
        #expect(attachments.record(id: drawing.picture.id) != nil && attachments.record(id: drawing.strokes.id) != nil)
        #expect(filesOnDisk().count == 2)
    }

    @Test func removeUnreferenced_dropsCompanionWhoseParentIsGone() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        let stray = try attachments.addData(Data([9]), fileName: "Rest.strokes", type: .data, role: .strokes, to: note.id, companionOf: UUID())
        attachments.removeUnreferenced(noteID: note.id, text: "Text")
        #expect(attachments.record(id: stray.id) == nil && filesOnDisk().isEmpty)
    }

    @Test func delete_takesCompanionsAlong() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        let drawing = try addDrawing(to: note)
        let other = try attachments.addFile(at: makeFile(named: "b.pdf", bytes: 10), to: note.id)
        attachments.delete(ids: [drawing.picture.id])
        #expect(attachments.records().map(\.id) == [other.id])
        #expect(filesOnDisk() == ["\(other.id.uuidString).pdf"])
    }

    @Test func purgeOrphans_keepsCompanionFile() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        let drawing = try addDrawing(to: note)
        attachments.purgeOrphans(existingNoteIDs: [note.id])
        #expect(attachments.url(for: drawing.picture.id) != nil && attachments.url(for: drawing.strokes.id) != nil)
        // With the note gone, both go.
        attachments.purgeOrphans(existingNoteIDs: [UUID()])
        #expect(attachments.records().isEmpty && filesOnDisk().isEmpty)
    }

    @Test func deleteNote_deletesDrawingWithItsCompanion() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        _ = try addDrawing(to: note)
        notes.delete(note.id)
        #expect(attachments.records().isEmpty && filesOnDisk().isEmpty)
    }

    @Test func cardInfo_ignoresCompanions() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        let drawing = try addDrawing(to: note)
        let text = MarkdownText.reference(for: drawing.picture.id, name: "Zeichnung", isImage: true) + "\n"
            + MarkdownText.reference(for: drawing.strokes.id, name: "Striche", isImage: false)
        let info = NoteAttachmentStore.cardInfo(text: text, index: attachments.index())
        #expect(info.firstImageID == drawing.picture.id && info.fileCount == 0)
    }

    @Test func cardInfo_scanCountsAsImage() throws {
        let note = try #require(notes.create(text: "Scan"))
        let scan = try attachments.addData(makePDF(pageColors: [.red]), fileName: "Scan.pdf", type: .pdf, role: .scan, to: note.id, pageCount: 1)
        let plain = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 10), to: note.id)
        let text = [scan.id, plain.id].map { MarkdownText.reference(for: $0, name: "x", isImage: false) }.joined(separator: "\n")
        let info = NoteAttachmentStore.cardInfo(text: text, index: attachments.index())
        #expect(info.firstImageID == scan.id && info.fileCount == 1)
    }

    @Test func thumbnail_ofPDFIsFirstPage() throws {
        let note = try #require(notes.create(text: "Scan"))
        let scan = try attachments.addData(makePDF(pageColors: [.red, .blue]), fileName: "Scan.pdf", type: .pdf, role: .scan, to: note.id, pageCount: 2)
        let thumbnail = try #require(attachments.thumbnail(for: scan.id))
        let pixel = centerPixel(of: thumbnail)
        #expect(pixel[0] > 200 && pixel[2] < 60)
        #expect(max(thumbnail.size.width, thumbnail.size.height) * thumbnail.scale <= 96 * 3)
    }

    @Test func exportURLs_skipCompanions() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        let drawing = try addDrawing(to: note)
        let file = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 10), to: note.id)
        let text = [drawing.picture.id, drawing.strokes.id, file.id].map { MarkdownText.reference(for: $0, name: "x", isImage: false) }.joined(separator: "\n")
        let urls = attachments.shareableURLs(of: note.id, text: text)
        #expect(urls.map(\.lastPathComponent).sorted() == ["Zeichnung.png", "a.pdf"])
    }

    @Test func displays_skipCompanions() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        let drawing = try addDrawing(to: note)
        #expect(Set(attachments.displays(of: note.id).keys) == [drawing.picture.id])
    }

    @Test func duplicate_copiesCompanionAndFields() throws {
        let note = try #require(notes.create(text: "Zeichnung"))
        let scan = try attachments.addData(makePDF(pageColors: [.red, .blue]), fileName: "Scan.pdf", type: .pdf, role: .scan, to: note.id, pageCount: 2)
        attachments.setRecognizedText("Kündigungsfrist", for: scan.id)
        let drawing = try addDrawing(to: note)
        let text = [scan, drawing.picture].map { MarkdownText.reference(for: $0.id, name: $0.fileName, isImage: true) }.joined(separator: "\n")
        notes.updateText(note.id, text: text)
        let target = try #require(notes.duplicate(note.id))
        let ids = MarkdownText.attachmentReferences(in: target.text)
        try #require(ids.count == 2)
        let copiedScan = try #require(attachments.record(id: ids[0]))
        #expect(copiedScan.roleRaw == "scan" && copiedScan.pageCount == 2 && copiedScan.recognizedText == "Kündigungsfrist" && copiedScan.noteID == target.id)
        let copiedPicture = try #require(attachments.record(id: ids[1]))
        let copiedStrokes = try #require(attachments.companion(of: copiedPicture.id, role: .strokes))
        #expect(copiedStrokes.id != drawing.strokes.id && copiedStrokes.noteID == target.id)
        #expect(attachments.data(for: copiedStrokes.id) == Data([1, 2, 3]))
        // The original keeps its own companion.
        #expect(attachments.companion(of: drawing.picture.id, role: .strokes)?.id == drawing.strokes.id)
    }

    @Test func attachmentMenu_offersActionsByRoleAndFileType() throws {
        let note = try #require(notes.create(text: "Anhänge"))
        let editor = NoteEditorView(noteID: note.id, store: notes)
        let drawing = try attachments.addData(Data(), fileName: "Skizze.png", type: .png, role: .drawing, to: note.id)
        let scan = try attachments.addData(Data(), fileName: "Scan.pdf", type: .pdf, role: .scan, to: note.id)
        let image = try attachments.addData(Data(), fileName: "Foto.jpg", type: .jpeg, role: .plain, to: note.id)
        let file = try attachments.addData(Data(), fileName: "Plan.pdf", type: .pdf, role: .plain, to: note.id)
        let strokes = try attachments.addData(Data(), fileName: "Skizze.strokes", type: .data, role: .strokes, to: note.id)
        let open = String(localized: "Öffnen")
        let rename = String(localized: "Umbenennen")
        let share = String(localized: "Teilen")
        let delete = String(localized: "Löschen")

        @MainActor func checkMenu(_ record: NoteAttachmentRecord, titles: [String]) throws {
            let url = try #require(URL(string: "attachment:\(record.id.uuidString)"))
            let menu = try #require(editor.attachmentMenu(for: url))
            let actions = menu.children.compactMap { $0 as? UIAction }
            let destructive = actions.filter { $0.attributes.contains(.destructive) }
            #expect(actions.map { $0.title } == titles)
            #expect(destructive.map { $0.title } == [delete])
        }

        try checkMenu(drawing, titles: [String(localized: "Bearbeiten"), share, delete])
        try checkMenu(scan, titles: [open, rename, share, delete])
        attachments.setRecognizedText("Text", for: scan.id)
        try checkMenu(scan, titles: [open, String(localized: "Erkannten Text einfügen"), String(localized: "Erkannten Text kopieren"),
                                     rename, share, delete])
        try checkMenu(image, titles: [open, share, delete])
        try checkMenu(file, titles: [open, rename, share, delete])
        let strokesURL = try #require(URL(string: "attachment:\(strokes.id.uuidString)"))
        #expect(editor.attachmentMenu(for: strokesURL) == nil)
        let fileURL = try #require(URL(string: "attachment:\(file.id.uuidString)"))
        let otherEditor = NoteEditorView(noteID: UUID(), store: notes)
        #expect(otherEditor.attachmentMenu(for: fileURL) == nil)
    }

    @Test func rename_plainFileKeepsItsStorageURL() throws {
        let note = try #require(notes.create(text: "Dateien"))
        let file = try attachments.addData(Data([1]), fileName: "Entwurf.PDF", type: .pdf, role: .plain, to: note.id)
        let url = try #require(attachments.url(for: file.id))
        attachments.rename(file.id, to: "Plan [neu].pdf")
        #expect(file.fileName == "Plan [neu].pdf")
        #expect(attachments.url(for: file.id) == url)

        let readme = try attachments.addData(Data([2]), fileName: "README", type: .data, role: .plain, to: note.id)
        attachments.rename(readme.id, to: "Hinweise.txt")
        #expect(readme.fileName == "README")
        attachments.rename(readme.id, to: "Hinweise")
        #expect(readme.fileName == "Hinweise")
        #expect(attachments.data(for: readme.id) == Data([2]))
    }

    @Test func rename_keepsExtensionAndFile() throws {
        let note = try #require(notes.create(text: "Scan"))
        let scan = try attachments.addData(makePDF(pageColors: [.red]), fileName: "Scan 20.11.2026.pdf", type: .pdf, role: .scan, to: note.id, pageCount: 1)
        attachments.rename(scan.id, to: "Mietvertrag")
        #expect(attachments.record(id: scan.id)?.fileName == "Mietvertrag.pdf")
        #expect(attachments.url(for: scan.id) != nil && filesOnDisk() == ["\(scan.id.uuidString).pdf"])
        attachments.rename(scan.id, to: "Anlage 2.PDF")
        #expect(attachments.record(id: scan.id)?.fileName == "Anlage 2.pdf")
        attachments.rename(scan.id, to: "  ")
        attachments.rename(scan.id, to: "a/b")
        #expect(attachments.record(id: scan.id)?.fileName == "a-b.pdf")
    }

    @Test func setRecognizedText_isStoredOnTheRecord() throws {
        let note = try #require(notes.create(text: "Scan"))
        let scan = try attachments.addData(makePDF(pageColors: [.red]), fileName: "Scan.pdf", type: .pdf, role: .scan, to: note.id, pageCount: 1)
        #expect(scan.recognizedText == nil)
        attachments.setRecognizedText("Hallo Welt", for: scan.id)
        #expect(attachments.record(id: scan.id)?.recognizedText == "Hallo Welt")
        attachments.setRecognizedText("", for: scan.id)
        #expect(attachments.record(id: scan.id)?.recognizedText == "")
    }

    @Test func displays_scanHasPagesAndDetail() throws {
        let note = try #require(notes.create(text: "Scan"))
        let scan = try attachments.addData(makePDF(pageColors: [.red, .blue]), fileName: "Scan.pdf", type: .pdf, role: .scan, to: note.id, pageCount: 2)
        let one = try attachments.addData(makePDF(pageColors: [.red]), fileName: "Eins.pdf", type: .pdf, role: .scan, to: note.id, pageCount: 1)
        let plain = try attachments.addFile(at: makeFile(named: "a.pdf", bytes: 10), to: note.id)
        let displays = attachments.displays(of: note.id)
        #expect(displays[scan.id]?.kind == .scan(pages: 2))
        #expect(displays[scan.id]?.detail.hasPrefix("2 Seiten · ") == true && displays[scan.id]?.detail.hasSuffix(" · PDF · Text wird erkannt …") == true)
        #expect(displays[one.id]?.detail.hasPrefix("1 Seite · ") == true)
        attachments.setRecognizedText("Wort", for: scan.id)
        #expect(attachments.displays(of: note.id)[scan.id]?.detail.hasSuffix(" · PDF · Text erkannt") == true)
        // A PDF that was attached as a file stays a file.
        #expect(displays[plain.id]?.kind == .file)
    }
}
