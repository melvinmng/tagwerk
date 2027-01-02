import Foundation
import ImageIO
import Observation
import OSLog
import PDFKit
import SwiftData
import TagwerkCore
import UIKit
import UniformTypeIdentifiers

/// Pictures and files attached to notes. Metadata lies in `NoteAttachmentRecord`, the bytes in one folder on this
/// device (`Application Support/NoteAttachments/<id>.<ext>`, written with complete file protection). The file operations are also used
/// by backup and by the optional private iCloud sync.
@MainActor
@Observable
final class NoteAttachmentStore {
    /// The largest file that can be attached.
    static let maximumFileBytes = 25 * 1024 * 1024
    /// Pictures are scaled down to this edge length (in pixels) and stored as JPEG.
    nonisolated static let maximumImageEdge: CGFloat = 2048
    nonisolated static let imageQuality: CGFloat = 0.8

    enum Failure: Error, Equatable {
        case tooLarge
        case unreadable
        case notAnImage
    }

    /// What an attachment is for (`NoteAttachmentRecord.roleRaw`). A scan is a PDF with a preview of its first page, a
    /// drawing is the picture of a drawing, and its strokes are the data that make it editable again.
    enum Role: String {
        case plain = ""
        case scan
        case drawing
        case strokes
    }

    /// The note and its copied attachments must be committed through the same context.
    let context: ModelContext
    private let directory: URL
    private let now: () -> Date
    private let fileManager = FileManager.default
    private let logger = Logger(subsystem: "local.tagwerk", category: "attachments")
    private(set) var revision = 0

    /// `directory` is injectable so tests use a temporary folder.
    init(context: ModelContext, directory: URL = NoteAttachmentStore.defaultDirectory, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.directory = directory
        self.now = now
        self.thumbnails.totalCostLimit = 30 * 1024 * 1024
    }

    static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "NoteAttachments", directoryHint: .isDirectory)
    }

    // MARK: Adding

    /// Stores a picture as JPEG, at most `maximumImageEdge` pixels on its longer side. Transparency is lost.
    @discardableResult
    func addImage(_ image: UIImage, to noteID: UUID, name: String = "Foto") throws -> NoteAttachmentRecord {
        guard let data = ImageDownscaler.jpeg(from: image, maxEdge: Self.maximumImageEdge, quality: Self.imageQuality) else { throw Failure.notAnImage }
        return try store(data, fileName: Self.fileName(name, extension: "jpg"), type: UTType.jpeg, noteID: noteID)
    }

    /// Stores the picture in image data (a photo from the library, the clipboard).
    @discardableResult
    func addImage(data: Data, to noteID: UUID, name: String = "Foto") throws -> NoteAttachmentRecord {
        guard let image = UIImage(data: data) else { throw Failure.notAnImage }
        return try addImage(image, to: noteID, name: name)
    }

    /// Copies a file into the store. `url` may be outside the app (the file importer hands out security-scoped URLs).
    /// With `convertingImages`, JPEG, PNG and HEIC files go through the same JPEG encoder as photos.
    /// Throws `.tooLarge` above `maximumFileBytes`.
    @discardableResult
    func addFile(at url: URL, to noteID: UUID, convertingImages: Bool = false) throws -> NoteAttachmentRecord {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= Self.maximumFileBytes else { throw Failure.tooLarge }
        guard let data = try? Data(contentsOf: url) else { throw Failure.unreadable }
        guard data.count <= Self.maximumFileBytes else { throw Failure.tooLarge }
        let filenameType = UTType(filenameExtension: url.pathExtension.lowercased())
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType ?? filenameType
        let inlineImageTypes: [UTType] = [.jpeg, .png, .heic]
        if convertingImages, inlineImageTypes.contains(where: {
            type?.conforms(to: $0) == true || filenameType?.conforms(to: $0) == true
        }) {
            return try addImage(data: data, to: noteID, name: url.lastPathComponent)
        }
        return try store(data, fileName: url.lastPathComponent, type: type, noteID: noteID)
    }

    /// Stores generated data (a scanned PDF, the picture of a drawing, stroke data) under a name. Throws `.tooLarge` above
    /// `maximumFileBytes`. `companionOf` ties a file to the attachment it belongs to.
    @discardableResult
    func addData(_ data: Data, fileName: String, type: UTType, role: Role, to noteID: UUID, companionOf: UUID? = nil,
                 pageCount: Int = 0) throws -> NoteAttachmentRecord {
        guard data.count <= Self.maximumFileBytes else { throw Failure.tooLarge }
        return try store(data, fileName: fileName, type: type, noteID: noteID, role: role, companionOf: companionOf, pageCount: pageCount)
    }

    private func store(_ data: Data, fileName: String, type: UTType?, noteID: UUID, role: Role = .plain, companionOf: UUID? = nil,
                       pageCount: Int = 0) throws -> NoteAttachmentRecord {
        let record = NoteAttachmentRecord(noteID: noteID, fileName: fileName, typeIdentifier: type?.identifier ?? "", byteCount: data.count,
                                          createdAt: now(), roleRaw: role.rawValue, companionOfID: companionOf, pageCount: pageCount)
        try write(data, for: record)
        context.insert(record)
        save()
        return record
    }

    /// Puts a file back from a backup, with its original ID, so the references in the notes work again. Returns the URL of the
    /// written file, so a caller can clean up after a failed restore.
    @discardableResult
    func restore(id: UUID, noteID: UUID?, fileName: String, typeIdentifier: String, createdAt: Date, data: Data,
                 roleRaw: String = "", companionOfID: UUID? = nil, recognizedText: String? = nil, pageCount: Int = 0) throws -> URL {
        let record = NoteAttachmentRecord(id: id, noteID: noteID, fileName: fileName, typeIdentifier: typeIdentifier, byteCount: data.count,
                                          createdAt: createdAt, roleRaw: roleRaw, companionOfID: companionOfID,
                                          recognizedText: recognizedText, pageCount: pageCount)
        try write(data, for: record)
        context.insert(record)
        return fileURL(for: record)
    }

    /// Replaces the bytes of an attachment and keeps its ID, so the references in the text stay valid (a drawing that was
    /// edited). Throws `.unreadable` for an unknown attachment and `.tooLarge` above `maximumFileBytes`.
    func replaceData(_ data: Data, for id: UUID) throws {
        guard let record = record(id: id) else { throw Failure.unreadable }
        guard data.count <= Self.maximumFileBytes else { throw Failure.tooLarge }
        try write(data, for: record)
        record.byteCount = data.count
        thumbnails.removeAllObjects()
        versions[id, default: 0] += 1
        save()
    }

    /// Gives an attachment another name. The extension stays, because the stored file is named by ID and extension; a name
    /// without text, or one with only separators, changes nothing.
    func rename(_ id: UUID, to name: String) {
        guard let record = record(id: id) else { return }
        let ext = URL(fileURLWithPath: record.fileName).pathExtension.lowercased()
        var base = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        if !ext.isEmpty, (base as NSString).pathExtension.lowercased() == ext { base = (base as NSString).deletingPathExtension }
        // Adding an extension to an extensionless file would change its storage URL without moving its bytes.
        guard !base.isEmpty, !ext.isEmpty || URL(fileURLWithPath: base).pathExtension.isEmpty else { return }
        record.fileName = ext.isEmpty ? base : "\(base).\(ext)"
        save()
    }

    /// Stores the text recognised in a scan; the empty text says that recognition ran and found nothing.
    func setRecognizedText(_ text: String, for id: UUID) {
        guard let record = record(id: id) else { return }
        record.recognizedText = text
        save()
    }

    /// Marks a scan as not recognised yet, before a new try.
    func setRecognizedTextPending(for id: UUID) {
        guard let record = record(id: id) else { return }
        record.recognizedText = nil
        save()
    }

    /// The file of the given role that belongs to an attachment (the strokes of a drawing).
    func companion(of id: UUID, role: Role) -> NoteAttachmentRecord? {
        let roleRaw = role.rawValue
        var descriptor = FetchDescriptor<NoteAttachmentRecord>(
            predicate: #Predicate { $0.companionOfID == id && $0.roleRaw == roleRaw })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// Stage the files and their records for one save with the new note. A missing or foreign file, including the
    /// strokes of a drawing, invalidates the whole copy. Only the new files and records are discarded on failure.
    func duplicate(ids: [UUID], from sourceID: UUID, to noteID: UUID, commit: ([UUID: UUID]) -> Bool) -> Bool {
        guard sourceID != noteID, let all = try? context.fetch(FetchDescriptor<NoteAttachmentRecord>()) else { return false }
        let byID = Dictionary(grouping: all, by: \.id)
        let companions = Dictionary(grouping: all.filter(\.isCompanion), by: \.companionOfID)
        var mapping: [UUID: UUID] = [:]
        var copies: [NoteAttachmentRecord] = []
        func copyFile(_ source: NoteAttachmentRecord, parent: UUID? = nil) throws -> UUID {
            guard source.noteID == sourceID, byID[source.id]?.count == 1 else { throw Failure.unreadable }
            let data = try Data(contentsOf: fileURL(for: source))
            guard data.count == source.byteCount else { throw Failure.unreadable }
            let copy = NoteAttachmentRecord(noteID: noteID, fileName: source.fileName, typeIdentifier: source.typeIdentifier,
                                            byteCount: data.count, createdAt: source.createdAt, roleRaw: source.roleRaw,
                                            companionOfID: parent, recognizedText: source.recognizedText, pageCount: source.pageCount)
            copies.append(copy)
            try write(data, for: copy)
            return copy.id
        }

        do {
            for id in ids where mapping[id] == nil {
                guard let source = byID[id]?.first, !source.isCompanion, source.roleRaw != Role.strokes.rawValue else {
                    throw Failure.unreadable
                }
                let children = companions[id] ?? []
                if source.roleRaw == Role.drawing.rawValue, !children.contains(where: { $0.roleRaw == Role.strokes.rawValue }) {
                    throw Failure.unreadable
                }
                let newID = try copyFile(source)
                mapping[id] = newID
                for companion in children {
                    _ = try copyFile(companion, parent: newID)
                }
            }
        } catch {
            removeFiles(at: copies.map { fileURL(for: $0) })
            return false
        }
        for copy in copies { context.insert(copy) }
        guard commit(mapping) else {
            removeFiles(at: copies.map { fileURL(for: $0) })
            for copy in copies { context.delete(copy) }
            return false
        }
        revision += 1
        return true
    }

    // MARK: Reading

    func records() -> [NoteAttachmentRecord] {
        (try? context.fetch(FetchDescriptor<NoteAttachmentRecord>())) ?? []
    }

    func attachments(of noteID: UUID) -> [NoteAttachmentRecord] {
        let descriptor = FetchDescriptor<NoteAttachmentRecord>(
            predicate: #Predicate { $0.noteID == noteID },
            sortBy: [SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Name, formatted size and kind of every attachment of a note, for the rendered page. Files that belong to another
    /// attachment (the strokes of a drawing) are not shown.
    func displays(of noteID: UUID) -> [UUID: NoteAttachmentDisplay] {
        attachments(of: noteID).filter { !$0.isCompanion }.reduce(into: [:]) { result, record in
            let isImage = UTType(record.typeIdentifier)?.conforms(to: .image) == true
            let size = ByteCountFormatter.string(fromByteCount: Int64(record.byteCount), countStyle: .file)
            if record.roleRaw == Role.drawing.rawValue {
                result[record.id] = NoteAttachmentDisplay(name: record.fileName, detail: size, kind: .drawing, version: versions[record.id] ?? 0)
            } else if record.roleRaw == Role.scan.rawValue {
                result[record.id] = NoteAttachmentDisplay(name: record.fileName,
                                                          detail: Self.scanDetail(pages: record.pageCount, size: size, recognizedText: record.recognizedText),
                                                          kind: .scan(pages: record.pageCount))
            } else {
                result[record.id] = NoteAttachmentDisplay(name: record.fileName, detail: size, kind: isImage ? .image : .file)
            }
        }
    }

    /// "8 Seiten · 3,1 MB · PDF · Text erkannt": the line under the name of a scan. Recognition that has not run yet says so;
    /// recognition that found nothing (or failed) says nothing, the menu of the scan offers a new try.
    static func scanDetail(pages: Int, size: String, recognizedText: String?) -> String {
        var parts: [String] = []
        if pages == 1 { parts.append(String(localized: "1 Seite")) } else if pages > 1 { parts.append(String(localized: "\(pages) Seiten")) }
        parts.append(size)
        parts.append("PDF")
        switch recognizedText {
        case nil: parts.append(String(localized: "Text wird erkannt …"))
        case let text? where !text.isEmpty: parts.append(String(localized: "Text erkannt"))
        default: break
        }
        return parts.joined(separator: " · ")
    }

    /// The text recognised in the scans a note's text refers to, one paragraph per scan, for the app search. Empty for a note
    /// without a recognised scan. It is the attachment's text, not the note's: it never goes to the assistant.
    static func scanText(text: String, index: [UUID: NoteAttachmentRecord]) -> String {
        MarkdownText.attachmentReferences(in: text).compactMap { id -> String? in
            guard let record = index[id], record.roleRaw == Role.scan.rawValue, let recognized = record.recognizedText, !recognized.isEmpty else { return nil }
            return recognized
        }.joined(separator: "\n\n")
    }

    /// The scans of a note that recognition has not looked at yet (a run that was cut short by closing the app).
    func scansAwaitingRecognition(of noteID: UUID) -> [UUID] {
        attachments(of: noteID).filter { $0.roleRaw == Role.scan.rawValue && $0.recognizedText == nil }.map(\.id)
    }

    func record(id: UUID) -> NoteAttachmentRecord? {
        var descriptor = FetchDescriptor<NoteAttachmentRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// The file of an attachment, if the record and the file exist.
    func url(for id: UUID) -> URL? {
        guard let record = record(id: id) else { return nil }
        let url = fileURL(for: record)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    /// The pictures and files a note's text refers to, for its card in a list: the first picture and the number of files.
    /// `records` is `index()` of one fetch for the whole list.
    struct CardInfo: Equatable {
        var firstImageID: UUID?
        var fileCount = 0
    }

    func index() -> [UUID: NoteAttachmentRecord] {
        Dictionary(records().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Files that belong to another attachment are never counted; a scan counts as a picture, because its first page is its
    /// preview.
    static func cardInfo(text: String, index: [UUID: NoteAttachmentRecord]) -> CardInfo {
        var info = CardInfo()
        for id in MarkdownText.attachmentReferences(in: text) {
            guard let record = index[id], !record.isCompanion else { continue }
            if record.roleRaw == Role.scan.rawValue || UTType(record.typeIdentifier)?.conforms(to: .image) == true {
                if info.firstImageID == nil { info.firstImageID = id }
            } else {
                info.fileCount += 1
            }
        }
        return info
    }

    private let thumbnails = NSCache<NSString, UIImage>()
    /// How often the bytes of an attachment were replaced in this session; it goes into the address of the picture on the page.
    @ObservationIgnored private var versions: [UUID: Int] = [:]

    /// A small picture of an attachment for a list card; read through ImageIO, so the full picture is never decoded. For a
    /// PDF it is the first page.
    func thumbnail(for id: UUID, edge: CGFloat = 96) -> UIImage? {
        let key = "\(id.uuidString)-\(Int(edge))" as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        if let record = record(id: id), UTType(record.typeIdentifier)?.conforms(to: .pdf) == true {
            guard let url = url(for: id), let page = Self.firstPage(ofPDFAt: url, edge: edge) else { return nil }
            thumbnails.setObject(page, forKey: key, cost: Self.imageByteCost(page))
            return page
        }
        guard let url = url(for: id), let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: edge]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let result = UIImage(cgImage: image)
        thumbnails.setObject(result, forKey: key, cost: Self.imageByteCost(result))
        return result
    }

    private static func imageByteCost(_ image: UIImage) -> Int {
        Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }

    /// A copy of the file under its own name in a temporary folder, for Quick Look and the share sheet (the stored file is
    /// named by its ID). The system cleans the folder up.
    func exportURL(for id: UUID) -> URL? {
        guard let source = url(for: id), let record = record(id: id) else { return nil }
        let folder = exportsRootDirectory.appending(path: id.uuidString, directoryHint: .isDirectory)
        let candidate = URL(fileURLWithPath: record.fileName).lastPathComponent
        let safeName = (candidate.isEmpty || candidate == "." || candidate == "..") ? source.lastPathComponent : candidate
        let target = folder.appending(path: safeName).standardizedFileURL
        guard target.path.hasPrefix(folder.standardizedFileURL.path + "/") else { return nil }
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fileManager.removeItem(at: target)
        do { try fileManager.copyItem(at: source, to: target) } catch { return nil }
        return target
    }

    func hasShareableAttachments(of noteID: UUID, text: String) -> Bool {
        let referenced = MarkdownText.attachmentIDs(in: text)
        return attachments(of: noteID).contains { referenced.contains($0.id) && !$0.isCompanion }
    }

    func cleanupExports() {
        try? fileManager.removeItem(at: exportsRootDirectory)
    }

    private var exportsRootDirectory: URL {
        fileManager.temporaryDirectory.appending(path: "NoteAttachmentExports", directoryHint: .isDirectory)
    }

    func data(for id: UUID) -> Data? {
        url(for: id).flatMap { try? Data(contentsOf: $0) }
    }

    /// The first page of a PDF as a picture whose longer side is `edge` pixels.
    static func firstPage(ofPDFAt url: URL, edge: CGFloat) -> UIImage? {
        PDFDocument(url: url)?.page(at: 0).flatMap { render($0, edge: edge) }
    }

    /// One page of a PDF as a picture on white, exactly `edge` pixels on its longer side, whatever the screen scale is.
    nonisolated static func render(_ page: PDFPage, edge: CGFloat) -> UIImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = edge / max(bounds.width, bounds.height)
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        let thumbnail = page.thumbnail(of: size, for: .mediaBox)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            thumbnail.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// The files of the attachments a note's text refers to, for "Anhänge teilen", under their own names. Files that belong
    /// to another attachment (the strokes of a drawing) stay out.
    func shareableURLs(of noteID: UUID, text: String) -> [URL] {
        let referenced = MarkdownText.attachmentIDs(in: text)
        return attachments(of: noteID).filter { referenced.contains($0.id) && !$0.isCompanion }.compactMap { exportURL(for: $0.id) }
    }

    /// Number and total size of all attachments (for the backup page).
    var summary: (count: Int, bytes: Int) {
        let all = records()
        return (all.count, all.reduce(0) { $0 + $1.byteCount })
    }

    // MARK: Removing

    /// Removes attachments, their files first, and the files that belong to them (the strokes of a drawing).
    func delete(ids: some Collection<UUID>) {
        guard !ids.isEmpty else { return }
        let wanted = Set(ids)
        for record in records() where wanted.contains(record.id) || record.companionOfID.map(wanted.contains) == true {
            try? fileManager.removeItem(at: fileURL(for: record))
            context.delete(record)
        }
        save()
    }

    /// Marks attachments (and the files that belong to them) for deletion in the context without touching the disk or saving,
    /// and returns the files that go once the deletion is persisted (see `removeFiles(at:)`). A backup restore uses it so no
    /// file is lost before the replacement of the records succeeded.
    func stageDelete(ids: some Collection<UUID>) -> [URL] {
        guard !ids.isEmpty else { return [] }
        return stageDelete(ids: Set(ids), from: records())
    }

    /// Fetch once for the entire trash selection. Abort the deletion if the attachments cannot be read.
    func stageDelete(noteIDs: Set<UUID>) throws -> [URL] {
        let all = try context.fetch(FetchDescriptor<NoteAttachmentRecord>())
        let selected = all.filter { $0.noteID.map(noteIDs.contains) == true }
        return stageDelete(ids: Set(selected.map(\.id)), from: all)
    }

    private func stageDelete(ids wanted: Set<UUID>, from records: [NoteAttachmentRecord]) -> [URL] {
        guard !wanted.isEmpty else { return [] }
        var urls: [URL] = []
        for record in records where wanted.contains(record.id) || record.companionOfID.map(wanted.contains) == true {
            urls.append(fileURL(for: record))
            context.delete(record)
        }
        return urls
    }

    /// Called only after the notes and their attachment records have been deleted in one save.
    func finishTrashDeletion(at urls: [URL]) {
        guard !urls.isEmpty else { return }
        removeFiles(at: urls)
        revision += 1
    }

    /// Removes files from the store directory. A file that is already gone is not an error.
    func removeFiles(at urls: some Collection<URL>) {
        for url in urls {
            do {
                try fileManager.removeItem(at: url)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                continue
            } catch {
                logger.error("Could not remove attachment file \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Removes every attachment of a note, e.g. when the note is deleted for good.
    func deleteAll(of noteID: UUID) {
        delete(ids: attachments(of: noteID).map(\.id))
    }

    /// Removes the attachments of a note whose reference is no longer in `text`. The editor calls it when it closes, so an
    /// attachment goes only after the user deleted its reference, not while they are still editing.
    /// A file that belongs to another attachment counts as referenced exactly when that attachment is, and goes with it; one
    /// whose attachment does not exist any more goes too.
    func removeUnreferenced(noteID: UUID, text: String) {
        let referenced = MarkdownText.attachmentIDs(in: text)
        let mine = attachments(of: noteID)
        let existing = Set(mine.map(\.id))
        let unreferenced = mine.filter { record in
            if let owner = record.companionOfID { return !(existing.contains(owner) && referenced.contains(owner)) }
            return !referenced.contains(record.id)
        }
        delete(ids: unreferenced.map(\.id))
    }

    /// Removes attachments whose note does not exist any more (live or in the trash) and files without a record. Without a
    /// single note, or without a single record, it removes nothing: that looks like a store that did not load, not like
    /// orphans, and the files are the only copy.
    func purgeOrphans(existingNoteIDs: Set<UUID>) {
        guard !existingNoteIDs.isEmpty else { return }
        let orphans = records().filter { record in record.noteID.map { !existingNoteIDs.contains($0) } ?? true }.map(\.id)
        delete(ids: orphans)
        guard !records().isEmpty else { return }
        let known = Set(records().map { fileURL(for: $0).lastPathComponent })
        let files = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        for file in files where !known.contains(file) { try? fileManager.removeItem(at: directory.appending(path: file)) }
    }

    // MARK: Files

    func cloudFilesDidChange() {
        thumbnails.removeAllObjects()
        revision += 1
    }

    func fileURL(for record: NoteAttachmentRecord) -> URL {
        let ext = URL(fileURLWithPath: record.fileName).pathExtension.lowercased()
        let name = ext.isEmpty ? record.id.uuidString : "\(record.id.uuidString).\(ext)"
        return directory.appending(path: name)
    }

    func write(_ data: Data, for record: NoteAttachmentRecord) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL(for: record), options: [.atomic, .completeFileProtection])
    }

    private func save() {
        do {
            try context.save()
            revision += 1
        } catch {
            logger.error("Saving the attachment records failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// "Foto.jpg": the name without a path and with the extension of the stored file.
    private static func fileName(_ name: String, extension ext: String) -> String {
        let base = (name as NSString).deletingPathExtension
        return (base.isEmpty ? "Foto" : base) + "." + ext
    }
}
