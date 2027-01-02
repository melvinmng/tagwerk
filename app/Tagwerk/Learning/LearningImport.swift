import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import TagwerkCore

/// In-memory values only. The caller owns source authorization, destination matching and staging.
struct LearningImportPreview: Sendable {
    enum Format: String, Sendable { case markdown, remNote, anki }
    enum Code: String, Codable, Sendable {
        case missingCardMetadata, missingHistory, invalidHistory, scheduleNotImported, orphanReview
        case duplicateIdentity, duplicatePath, missingParent, invalidRecord, unsupportedRecord
        case unsupportedTemplate, unsupportedMask, portal, query, unsupportedFormatting
        case missingMedia, remoteMedia, unsafeMedia, unusedEntry
    }

    struct Issue: Codable, Equatable, Sendable {
        let code: Code
        /// Opaque record identifier. Do not include note contents, URLs or local paths in reports.
        let sourceID: String
    }

    struct Document: Sendable {
        let externalID: String
        let path: [String]
        let text: String
        let back: String?
        let parentID: String?
    }

    let format: Format
    let library: RecallLibrary
    /// Includes the leaf deck name. No foreign folder or note IDs enter the library.
    let deckPaths: [UUID: [String]]
    let documents: [Document]
    let documentIDByCard: [UUID: String]
    let kindCounts: [LearningPrompt.Kind: Int]
    let media: [String: Data]
    let mediaPathsBySource: [String: Set<String>]
    let issues: [Issue]

    var issueCounts: [Code: Int] {
        issues.reduce(into: [:]) { $0[$1.code, default: 0] += 1 }
    }
    var cardsWithHistory: Int { library.cards.count { !$0.reviews.isEmpty } }
    var newCards: Int { library.cards.count - cardsWithHistory }

    /// Returns incoming IDs. Never select one of several target matches for an update.
    func conflicts(in existing: RecallLibrary) -> Set<UUID> {
        let known = Set(existing.cards.compactMap { $0.learning?.externalID })
        return Set(library.cards.compactMap { card in
            guard let key = card.learning?.externalID else { return nil }
            return known.contains(key) || existing.card(id: card.id) != nil ? card.id : nil
        })
    }

    func exportIssues() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(issues)
    }
}

enum LearningImport {
    enum Failure: Error, Equatable {
        case unsupportedFormat, ambiguousPackage, invalidData, unsupportedVersion, invalidDatabase
    }

    static func markdown(_ entries: [String: Data]) throws -> LearningImportPreview {
        let files = try validated(entries)
        let names = files.keys.filter(isMarkdown).sorted()
        guard !names.isEmpty else { throw Failure.unsupportedFormat }
        var result = LearningPreviewBuilder(format: .markdown)
        var remaining = 16 * 1024 * 1024
        var lineBudget = 100_000
        var contextBudget = 32 * 1024 * 1024
        for name in names {
            guard let data = files[name], data.count <= remaining else { throw LearningArchive.ReadError.limitExceeded }
            remaining -= data.count
            guard !LearningPackage.recognizes(data) else { throw Failure.ambiguousPackage }
            guard let body = String(data: data, encoding: .utf8), !body.utf8.contains(0) else { throw Failure.invalidData }
            var path = components(name)
            let title = (path.removeLast() as NSString).deletingPathExtension
            guard !title.isEmpty else { throw Failure.invalidData }
            let documentID = identity("markdown", [name])
            path.append(title)
            result.documents.append(.init(externalID: documentID, path: path, text: body, back: nil, parentID: nil))
            lineBudget -= body.unicodeScalars.count { CharacterSet.newlines.contains($0) } + 1
            guard lineBudget >= 0 else { throw LearningArchive.ReadError.limitExceeded }
            let blocks = LearningOutline.blocks(markdown: body)
            // Bound the cost of expanding one prompt per cloze and copying nested breadcrumbs.
            var expansion = 0
            for block in blocks {
                let length = block.text.utf8.count
                guard length <= 32_768 else { throw LearningArchive.ReadError.limitExceeded }
                let prompts = 2 + block.text.utf8.count { $0 == 123 }
                expansion += (length + block.depth * 16) * prompts
                guard expansion <= 16 * 1024 * 1024 else { throw LearningArchive.ReadError.limitExceeded }
            }
            try result.scanMedia(body, source: documentID, base: Array(path.dropLast()), files: files)
            let prompts = LearningOutline.parse(blocks)
            guard !prompts.isEmpty else { continue }
            let deck = try result.deck(key: documentID, path: path)
            for prompt in prompts {
                contextBudget -= prompt.breadcrumb.reduce(0) { $0 + $1.utf8.count }
                guard contextBudget >= 0 else { throw LearningArchive.ReadError.limitExceeded }
                let key = identity("markdown", [documentID, prompt.kind.rawValue, prompt.direction.rawValue,
                                                prompt.front, prompt.back] + prompt.breadcrumb)
                try result.add(.init(key: key, deck: deck, front: prompt.front, back: prompt.back,
                                     kind: prompt.kind, documentID: documentID))
            }
        }
        result.reportUnused(files.keys.filter { !isMarkdown($0) })
        return try result.finish()
    }

    static func isMarkdown(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".md") || lower.hasSuffix(".markdown")
    }

    // Length framing makes keys independent of delimiters in source IDs, paths and text.
    static func identity(_ namespace: String, _ parts: [String]) -> String {
        var hash = SHA256()
        for part in parts {
            let bytes = Data(part.precomposedStringWithCanonicalMapping.utf8)
            hash.update(data: Data("\(bytes.count):".utf8))
            hash.update(data: bytes)
        }
        return namespace + ":" + Data(hash.finalize()).base64EncodedString()
    }

    static func mediaID(_ external: String, _ path: String) -> UUID {
        uuid(identity("learning-media", [external, path]))
    }

    static func uuid(_ key: String) -> UUID {
        var b = Array(SHA256.hash(data: Data(key.utf8)).prefix(16))
        b[6] = (b[6] & 15) | 128
        b[8] = (b[8] & 63) | 128
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                            b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    static func components(_ path: String) -> [String] {
        path.utf8.split(separator: 47, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
    }

    static func validPath(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 4096, !name.utf8.contains(92), !name.utf8.contains(58),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        let parts = components(name)
        return parts.allSatisfy { !$0.isEmpty && $0.utf8.last != 46 && $0.utf8.last != 32 }
    }

    /// Loose directory selections and the Anki media manifest bypass archive name checks.
    static func validated(_ entries: [String: Data]) throws -> [String: Data] {
        let limits = LearningArchive.Limits()
        guard entries.count <= limits.maximumEntries else { throw LearningArchive.ReadError.limitExceeded }
        var remaining = limits.maximumExpandedBytes
        var files: [String: Data] = [:]
        var folded: [String] = []
        for (raw, bytes) in entries {
            guard bytes.count <= remaining else { throw LearningArchive.ReadError.limitExceeded }
            remaining -= bytes.count
            let name = raw.precomposedStringWithCanonicalMapping
            guard validPath(name) else { throw LearningArchive.ReadError.unsafePath }
            folded.append(name.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
                .precomposedStringWithCanonicalMapping + "/")
            files[name] = bytes
        }
        folded.sort { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        for (a, b) in zip(folded, folded.dropFirst()) where b.utf8.starts(with: a.utf8) {
            throw LearningArchive.ReadError.duplicatePath
        }
        return files
    }
}

struct LearningPreviewBuilder {
    struct Card {
        let key: String
        let deck: UUID
        let front: String
        let back: String
        var kind: LearningPrompt.Kind = .basic
        var documentID: String? = nil
        var occlusion: RecallOcclusion? = nil
        var suspended = false
        var reviews: [RecallReview] = []
    }

    let format: LearningImportPreview.Format
    var documents: [LearningImportPreview.Document] = []
    private var library = RecallLibrary()
    private var paths: [UUID: [String]] = [:]
    private var usedPaths: Set<[String]> = []
    private var cards: [Card] = []
    private var issues: [LearningImportPreview.Issue] = []
    private var media: [String: Data] = [:]
    private var references: [String: Set<String>] = [:]
    private var imageDigests: [String: Data] = [:]
    private var rejectedImages = Set<String>()
    private var pixelBudget = 500_000_000
    private var mediaBudget = 50_000
    private var textBudget = 32 * 1024 * 1024

    init(format: LearningImportPreview.Format) {
        self.format = format
    }

    mutating func issue(_ code: LearningImportPreview.Code, _ key: String) {
        issues.append(.init(code: code, sourceID: key))
    }

    mutating func deck(key: String, path: [String]) throws -> UUID {
        guard let name = path.last else { throw LearningImport.Failure.invalidData }
        let id = LearningImport.uuid("deck:" + key)
        if let prior = paths[id] {
            guard prior == path else { throw LearningImport.Failure.ambiguousPackage }
            return id
        }
        for part in path {
            textBudget -= 16 + part.utf8.count
            guard textBudget >= 0 else { throw LearningArchive.ReadError.limitExceeded }
        }
        if !usedPaths.insert(path).inserted { issue(.duplicatePath, key) }
        paths[id] = path
        return try library.addDeck(id: id, name: name)
    }

    mutating func add(_ card: Card) throws {
        textBudget -= card.front.utf8.count + card.back.utf8.count
        guard textBudget >= 0, cards.count < 100_000 else { throw LearningArchive.ReadError.limitExceeded }
        cards.append(card)
    }

    mutating func finish() throws -> LearningImportPreview {
        let counts = cards.reduce(into: [String: Int]()) { $0[$1.key, default: 0] += 1 }
        let rejectedHistory = Set(issues.filter { $0.code == .invalidHistory }.map(\.sourceID))
        var links: [UUID: String] = [:]
        var kinds: [LearningPrompt.Kind: Int] = [:]
        for card in cards {
            guard counts[card.key] == 1 else { issue(.duplicateIdentity, card.key); continue }
            let id = LearningImport.uuid("card:" + card.key)
            let source: RecallSource?
            if let value = card.occlusion {
                guard let owner = card.documentID, let paths = references[owner], paths.count == 1,
                      let path = paths.first, LearningImport.mediaID(owner, path) == value.attachmentID,
                      imageDigests[path] == value.digest else { throw LearningImport.Failure.invalidData }
                source = try RecallSource(kind: .note, id: LearningImport.uuid("note:" + owner))
            } else { source = nil }
            let learning = RecallLearning(suspended: card.suspended, occlusion: card.occlusion, externalID: card.key)
            do {
                try library.addCard(id: id, deckID: card.deck, front: card.front, back: card.back,
                                    source: source, learning: learning)
            } catch RecallLibraryError.emptySide {
                issue(.invalidRecord, card.key)
                continue
            }
            links[id] = card.documentID
            if card.reviews.isEmpty && !rejectedHistory.contains(card.key) { issue(.missingHistory, card.key) }
            for event in card.reviews { try library.review(cardID: id, event: event) }
            kinds[card.kind, default: 0] += 1
        }
        return .init(format: format, library: library, deckPaths: paths, documents: documents,
                     documentIDByCard: links, kindCounts: kinds, media: media, mediaPathsBySource: references, issues: issues)
    }

    mutating func reportUnused(_ entries: [String]) {
        for name in entries.sorted() where media[name] == nil {
            issue(.unusedEntry, LearningImport.identity(format.rawValue, [name]))
        }
    }

    /// Anki stores one flat manifest name. Never substitute another image by basename or extension.
    mutating func occlusionImage(_ raw: String, owner: String, files: [String: Data]) throws -> (id: UUID, digest: Data)? {
        mediaBudget -= 1
        guard mediaBudget >= 0 else { throw LearningArchive.ReadError.limitExceeded }
        guard raw.utf8.count <= 4096, let decoded = raw.removingPercentEncoding else {
            issue(.unsafeMedia, owner)
            return nil
        }
        let name = decoded.precomposedStringWithCanonicalMapping
        if name.contains("://") || name.hasPrefix("//") {
            issue(.remoteMedia, owner)
            return nil
        }
        guard LearningImport.validPath(name), !name.utf8.contains(47),
              !raw.contains("&"), !raw.contains("?"), !raw.contains("#"),
              raw == name || files[raw] == nil else {
            issue(.unsafeMedia, owner)
            return nil
        }
        guard let data = files[name], !data.isEmpty else { issue(.missingMedia, owner); return nil }
        if imageDigests[name] == nil {
            guard !rejectedImages.contains(name), try acceptsImage(data, name: name) else {
                rejectedImages.insert(name)
                issue(.unsafeMedia, owner)
                return nil
            }
            imageDigests[name] = Data(SHA256.hash(data: data))
        }
        guard let digest = imageDigests[name] else { throw LearningImport.Failure.invalidData }
        media[name] = data
        references[owner, default: []].insert(name)
        return (LearningImport.mediaID(owner, name), digest)
    }

    /// Check the exact static raster and orientation before interpreting normalized coordinates.
    private mutating func acceptsImage(_ data: Data, name: String) throws -> Bool {
        guard data.count <= 25 * 1024 * 1024,
              let expected = UTType(filenameExtension: (name as NSString).pathExtension),
              expected == .png || expected == .jpeg,
              let input = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(input), type as String == expected.identifier,
              CGImageSourceGetCount(input) == 1, CGImageSourceGetStatus(input) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any],
              (properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1,
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...16_384).contains(width), (1...16_384).contains(height), width * height <= 40_000_000
        else { return false }
        pixelBudget -= width * height
        guard pixelBudget >= 0 else { throw LearningArchive.ReadError.limitExceeded }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceThumbnailMaxPixelSize: 64]
        return CGImageSourceCreateThumbnailAtIndex(input, 0, options as CFDictionary) != nil &&
            CGImageSourceGetStatusAtIndex(input, 0) == .statusComplete
    }

    /// References are resolved against the in-memory manifest only. Media bytes remain opaque.
    mutating func scanMedia(_ text: String, source: String, base: [String], files: [String: Data]) throws {
        let pattern = #"(?i)!\[[^\[\]\r\n]*\]\(([^()\r\n]+)\)|\[[^\[\]\r\n]*\]\(([^()\r\n]+\.pdf)\)|\[sound:([^\[\]\r\n]+)\]|<img\s++[^<>]*?\bsrc\s*=\s*["']([^"'<>]+)["']"#
        let regex = try NSRegularExpression(pattern: pattern)
        let string = text as NSString
        var offset = 0
        while let match = regex.firstMatch(in: text, range: NSRange(location: offset, length: string.length - offset)) {
            offset = NSMaxRange(match.range)
            for index in 1..<match.numberOfRanges where match.range(at: index).location != NSNotFound {
                let raw = string.substring(with: match.range(at: index))
                try reference(raw, source: source, base: base, files: files)
            }
        }
    }

    mutating func reference(_ raw: String, source: String, base: [String], files: [String: Data],
                            record: Bool = true) throws {
        mediaBudget -= 1
        guard mediaBudget >= 0 else { throw LearningArchive.ReadError.limitExceeded }
        guard raw.utf8.count <= 4096, let target = raw.removingPercentEncoding else {
            issue(.unsafeMedia, source)
            return
        }
        if target.contains("://") || target.hasPrefix("//") {
            issue(.remoteMedia, source)
            return
        }
        var path = base
        var safe = true
        for part in LearningImport.components(target) {
            if part.isEmpty { safe = false; break }
            if part == "." { continue }
            if part == ".." {
                if path.popLast() == nil { safe = false; break }
            } else { path.append(part) }
        }
        let name = path.joined(separator: "/").precomposedStringWithCanonicalMapping
        guard safe, LearningImport.validPath(name) else { issue(.unsafeMedia, source); return }
        let allowed = ["png", "jpg", "jpeg", "gif", "webp", "heic", "pdf", "mp3", "m4a", "wav", "ogg", "mp4", "mov"]
        guard allowed.contains((name as NSString).pathExtension.lowercased()) else {
            issue(.unsafeMedia, source)
            return
        }
        guard let bytes = files[name], !bytes.isEmpty else {
            issue(.missingMedia, source)
            return
        }
        guard record else { return }
        media[name] = bytes
        references[source, default: []].insert(name)
    }
}

extension LearningImport {
    // Foundation accepts repeated object keys. Check decoded names before allowing it to choose a value.
    static func json(_ data: Data) throws -> Any {
        guard data.count <= 16 * 1024 * 1024 else { throw LearningArchive.ReadError.limitExceeded }
        guard !data.contains(0), String(data: data, encoding: .utf8) != nil else { throw Failure.invalidData }
        var keys: [Set<String>] = []
        var budget = 1_000_000
        var i = data.startIndex
        while i < data.endIndex {
            let byte = data[i]
            i += 1
            switch byte {
            case 123, 91:
                keys.append([])
                guard keys.count <= 64 else { throw LearningArchive.ReadError.limitExceeded }
            case 125, 93:
                guard keys.popLast() != nil else { throw Failure.invalidData }
            case 44: budget -= 1
            case 34:
                let start = i - 1
                while i < data.endIndex && data[i] != 34 {
                    if data[i] == 92 { i += 1 }
                    i += 1
                }
                guard i < data.endIndex else { throw Failure.invalidData }
                i += 1
                let end = i
                while i < data.endIndex && [9, 10, 13, 32].contains(data[i]) { i += 1 }
                if i < data.endIndex && data[i] == 58 {
                    guard !keys.isEmpty, end - start <= 4096,
                          let key = try? JSONDecoder().decode(String.self, from: data[start..<end]),
                          keys[keys.count - 1].insert(key).inserted else { throw Failure.invalidData }
                }
            default: break
            }
            guard budget >= 0 else { throw LearningArchive.ReadError.limitExceeded }
        }
        guard keys.isEmpty, let object = try? JSONSerialization.jsonObject(with: data) else { throw Failure.invalidData }
        return object
    }

    static func review(key: String, milliseconds: Int, rating: RecallRating,
                       duration: Int? = nil, timeZone: TimeZone) -> RecallReview? {
        // Require an epoch in milliseconds. Reject second-scale values and unsupported civil dates.
        guard (1_000_000_000_000...9_999_999_999_999).contains(milliseconds),
              (duration ?? 0) >= 0 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        return RecallReview(id: uuid("review:" + key + ":\(milliseconds)"),
                            day: PlanDay(date: date, calendar: calendar), rating: rating,
                            reviewedAtMilliseconds: milliseconds, durationMilliseconds: duration)
    }
}

extension LearningImport {
    static func preview(_ data: Data, filename: String, timeZone: TimeZone = .current) throws -> LearningImportPreview {
        guard data.count <= LearningArchive.Limits().maximumInputBytes else { throw LearningArchive.ReadError.limitExceeded }
        guard validPath(filename) else { throw LearningArchive.ReadError.unsafePath }
        let lower = filename.lowercased()
        if isMarkdown(lower) { return try markdown([filename: data]) }
        if lower.hasSuffix(".apkg") {
            guard data.starts(with: [80, 75, 3, 4]) else { throw Failure.invalidData }
            return try AnkiReader.read(entries: LearningArchive.read(data), timeZone: timeZone)
        }
        let rem = lower.hasSuffix(".rem") || lower.hasSuffix(".json")
        if rem, let first = data.first(where: { ![9, 10, 13, 32].contains($0) }), first == 123 || first == 91 {
            return try RemNoteReader.read(data, timeZone: timeZone)
        }
        guard rem || [".zip", ".tar", ".gz", ".tgz"].contains(where: { lower.hasSuffix($0) }) else {
            throw Failure.unsupportedFormat
        }
        let entries = try LearningArchive.read(data)
        if rem, entries.count == 1, let content = entries["content"] {
            return try RemNoteReader.read(content, timeZone: timeZone)
        }
        if rem { return try RemNoteReader.read(entries: entries, timeZone: timeZone) }
        return try preview(entries: entries, timeZone: timeZone)
    }

    /// The caller supplies only regular files from an authorized selection, keyed by relative path.
    static func preview(entries: [String: Data], timeZone: TimeZone = .current) throws -> LearningImportPreview {
        let files = try validated(entries)
        let anki = files.keys.contains { ["collection.anki2", "collection.anki21", "collection.anki21b"].contains($0) }
        let rem = files.keys.contains { ["rem.json", "docs.json"].contains(components($0).last ?? "") }
        let notes = files.keys.contains(where: isMarkdown)
        guard [anki, rem, notes].count(where: { $0 }) <= 1 else { throw Failure.ambiguousPackage }
        if anki { return try AnkiReader.read(entries: files, timeZone: timeZone) }
        if rem { return try RemNoteReader.read(entries: files, timeZone: timeZone) }
        return try markdown(files)
    }
}
