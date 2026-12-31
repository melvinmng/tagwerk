import CryptoKit
import Foundation
import PDFKit
import TagwerkCore

enum BookPDF {
    enum Failure: LocalizedError {
        case unreadable, protected, noText, damaged
        var errorDescription: String? {
            switch self {
            case .unreadable: String(localized: "Das PDF lässt sich nicht öffnen. Prüfe die Datei und den freien Speicher.")
            case .protected: String(localized: "Geschützte PDFs werden nicht unterstützt.")
            case .noText: String(localized: "Mindestens eine Seite hat keinen lesbaren Text. Wähle einen Textabschnitt ohne Scan.")
            case .damaged: String(localized: "Die Buchdatei ist unvollständig. Lade sie erneut.")
            }
        }
    }

    static func digest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let block = try file.read(upToCount: 1 << 20), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func allowsStudyLink(_ url: URL) -> Bool { (try? document(url)) != nil }

    static func document(_ url: URL) throws -> PDFDocument {
        try checked(PDFDocument(url: url))
    }

    private static func checked(_ document: PDFDocument?) throws -> PDFDocument {
        guard let pdf = document else { throw Failure.unreadable }
        guard !pdf.isLocked, !pdf.isEncrypted, pdf.allowsCopying else { throw Failure.protected }
        guard pdf.pageCount > 0 else { throw Failure.unreadable }
        return pdf
    }

    /// Check the same PDF restrictions as import and extraction without reading page text.
    static func accessiblePageCount(_ url: URL) throws -> Int {
        try document(url).pageCount
    }

    static func scan(_ source: URL, to copy: URL, day: PlanDay) throws -> ReadingBook {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        try FileManager.default.copyItem(at: source, to: copy)
        try protect(copy)
        let pdf = try document(copy)
        let name = source.deletingPathExtension().lastPathComponent
        let title = pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String ?? name
        var found: [Int: ReadingBook.Chapter] = [:]
        if let root = pdf.outlineRoot {
            for index in 0..<root.numberOfChildren {
                guard let node = root.child(at: index), let page = node.destination?.page,
                      let label = node.label, !label.isEmpty else { continue }
                let index = pdf.index(for: page)
                guard index >= 0, index < pdf.pageCount else { continue }
                found[index + 1] = .init(title: label, start: index + 1)
            }
        }
        for index in 0..<pdf.pageCount where found[index + 1] == nil {
            try Task.checkCancellation()
            let line = autoreleasepool {
                pdf.page(at: index)?.string?.split(whereSeparator: \.isNewline).first.map(String.init)
            }
            if let line, line.range(of: #"(?i)^\s*(kapitel|chapter|teil|part)\s+(\d+|[ivxlcdm]+)\b"#, options: .regularExpression) != nil {
                found[index + 1] = .init(title: line, start: index + 1, inferred: true)
            }
        }
        if found[1] == nil { found[1] = .init(title: name, start: 1, inferred: true) }
        return ReadingBook(id: try digest(copy), title: title, pages: pdf.pageCount, last: pdf.pageCount,
                           chapters: found.values.sorted { $0.start < $1.start }, position: .init(read: 0, next: day))
    }

    static func protect(_ url: URL) throws {
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = url
        try target.setResourceValues(values)
    }

    static func text(_ url: URL, pages: ClosedRange<Int>) throws -> String {
        try text(document(url), pages: pages)
    }

    /// Use exactly the bytes whose identity was checked, even if a download replaces the file.
    static func studyText(_ url: URL, bookID: String, pages: ClosedRange<Int>) throws -> String {
        try Task.checkCancellation()
        let bytes = try Data(contentsOf: url)
        guard SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == bookID else { throw Failure.damaged }
        try Task.checkCancellation()
        return try text(checked(PDFDocument(data: bytes)), pages: pages)
    }

    private static func text(_ pdf: PDFDocument, pages: ClosedRange<Int>) throws -> String {
        guard pages.lowerBound > 0, pages.upperBound <= pdf.pageCount else { throw Failure.damaged }
        var text = ""
        for page in pages {
            try Task.checkCancellation()
            guard let part = pdf.page(at: page - 1)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !part.isEmpty else { throw Failure.noText }
            text += part + "\n"
        }
        return text
    }
}
