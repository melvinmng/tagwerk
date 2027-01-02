import CoreFoundation
import Foundation
import SQLite3
import TagwerkCore

/// Packaged decks with schema 11 (legacy) or 18 (version 3).
/// https://docs.ankiweb.net/manual/exporting
/// https://github.com/ankidroid/Anki-Android/wiki/Database-Structure
/// https://github.com/ankitects/anki/tree/main/rslib/src/import_export/package
enum AnkiReader {
    private typealias Failure = LearningImport.Failure
    private typealias Object = [String: Any]

    static let maximumDatabaseBytes = 64 * 1024 * 1024

    static func read(entries: [String: Data], timeZone: TimeZone = .current) throws -> LearningImportPreview {
        var files = try LearningImport.validated(entries)
        let modern = files["collection.anki21b"] != nil
        let data: Data
        let media: [String: Data]
        if modern {
            let package = try AnkiModernPackage(files: &files)
            data = package.database
            media = package.media
        } else {
            (data, media) = try legacyPackage(files: &files)
        }
        var result = LearningPreviewBuilder(format: .anki)
        result.reportUnused(Array(files.keys))
        try AnkiDatabase.withReader(data, modern: modern) { db in
            try readCollection(db, modern: modern, media: media, timeZone: timeZone, result: &result)
        }
        result.reportUnused(Array(media.keys))
        return try result.finish()
    }

    private static func legacyPackage(files: inout [String: Data]) throws -> (Data, [String: Data]) {
        let name = files["collection.anki21"] == nil ? "collection.anki2" : "collection.anki21"
        // PackageMetadata.version is protobuf field 1, varint 1 or 2 for the two schema 11 layouts.
        if let meta = files.removeValue(forKey: "meta") {
            let version: UInt8 = name == "collection.anki21" ? 2 : 1
            guard meta == Data([8, version]) else { throw Failure.unsupportedVersion }
        }
        guard let data = files.removeValue(forKey: name) else { throw Failure.unsupportedFormat }
        files.removeValue(forKey: "collection.anki2")
        var media: [String: Data] = [:]
        if let manifest = files.removeValue(forKey: "media") {
            guard let map = try LearningImport.json(manifest) as? [String: String],
                  map.count <= LearningArchive.Limits().maximumEntries else { throw Failure.invalidData }
            for (index, filename) in map {
                guard let number = Int(index), number >= 0, String(number) == index else { throw Failure.invalidData }
                guard LearningImport.validPath(filename), !filename.utf8.contains(47) else {
                    throw LearningArchive.ReadError.unsafePath
                }
                guard media[filename] == nil else { throw LearningArchive.ReadError.duplicatePath }
                media[filename] = files.removeValue(forKey: index) ?? Data()
            }
            media = try LearningImport.validated(media)
        }
        return (data, media)
    }

    private struct Note {
        let guid: String
        let model: Int
        let fields: [String]
    }

    private static func readCollection(_ db: AnkiDatabase, modern: Bool, media: [String: Data], timeZone: TimeZone,
                                       result: inout LearningPreviewBuilder) throws {
        var tables: Set<String> = []
        try db.rows("SELECT name, type, rootpage FROM main.sqlite_schema", limit: 256) { row in
            let type = try row.text(1)
            guard type == "index" || type == "table", try row.integer(2) > 0 else { throw Failure.invalidDatabase }
            if type == "table" { tables.insert(try row.text(0)) }
        }
        guard tables.isSuperset(of: ["col", "notes", "cards"]) else { throw Failure.invalidDatabase }
        var version: Int?
        try db.rows("SELECT ver FROM main.col", limit: 1) { version = try $0.integer(0) }
        guard version == (modern ? 18 : 11) else { throw Failure.unsupportedVersion }
        let decks: [String: Object]
        let models: [String: Object]
        if modern {
            guard tables.isSuperset(of: ["decks", "notetypes", "fields", "templates"]) else {
                throw Failure.invalidDatabase
            }
            (decks, models) = try modernMetadata(db)
        } else {
            var metadata: ([String: Object], [String: Object])?
            try db.rows("SELECT decks, models FROM main.col", limit: 1) { row in
                guard let names = try LearningImport.json(Data(row.text(0).utf8)) as? [String: Object],
                      let types = try LearningImport.json(Data(row.text(1).utf8)) as? [String: Object] else {
                    throw Failure.invalidData
                }
                metadata = (names, types)
            }
            guard let metadata else { throw Failure.invalidData }
            (decks, models) = metadata
        }
        guard !decks.isEmpty, !models.isEmpty else { throw Failure.invalidData }

        var notes: [Int: Note] = [:]
        var guids: Set<String> = []
        var duplicates: Set<String> = []
        var remaining = 32 * 1024 * 1024
        try db.rows("SELECT id, guid, mid, flds FROM main.notes", limit: 100_000) { row in
            let id = try row.integer(0)
            let guid = try row.text(1)
            let text = try row.text(3)
            remaining -= text.utf8.count + guid.utf8.count
            guard remaining >= 0, text.utf8.count <= 131_072, guid.utf8.count <= 256,
                  text.utf8.count(where: { $0 == 31 }) < 128 else { throw LearningArchive.ReadError.limitExceeded }
            guard id > 0, notes[id] == nil, !guid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Failure.invalidData
            }
            if !guids.insert(guid).inserted { duplicates.insert(guid) }
            notes[id] = Note(guid: guid, model: try row.integer(2), fields: text.components(separatedBy: "\u{1f}"))
        }

        var history: [Int: [RecallReview]] = [:]
        var invalid: Set<Int> = []
        var stamps: Set<Int> = []
        if tables.contains("revlog") {
            try db.rows("SELECT id, cid, ease, time, type FROM main.revlog", limit: 250_000) { row in
                let stamp = try row.integer(0)
                let cid = try row.integer(1)
                let grade = try row.integer(2)
                let duration = try row.integer(3)
                let type = try row.integer(4)
                guard stamps.insert(stamp).inserted else { throw Failure.invalidData }
                // Learning/relearning buttons differ across scheduler versions. Never guess.
                let ratings: [RecallRating] = [.again, .hard, .good, .easy]
                guard type == 1, (1...4).contains(grade),
                      let event = LearningImport.review(key: "anki", milliseconds: stamp,
                                                        rating: ratings[grade - 1], duration: duration, timeZone: timeZone)
                else { invalid.insert(cid); return }
                history[cid, default: []].append(event)
            }
        }

        // Count raw rows before validation so an invalid sibling cannot disambiguate a duplicate.
        struct Direction: Hashable { let note: Int; let ordinal: Int }
        var directions: [Direction: Int] = [:]
        try db.rows("SELECT nid, ord FROM main.cards", limit: 100_000) { row in
            let direction = try Direction(note: row.integer(0), ordinal: row.integer(1))
            directions[direction, default: 0] += 1
        }
        var images: [Int: ImageNote] = [:]
        var invalidImages = Set<Int>()
        var seen: Set<Int> = []
        var renderBudget = 32 * 1024 * 1024
        try db.rows("SELECT id, nid, did, ord, type, queue, due, reps FROM main.cards", limit: 100_000) { row in
            let cid = try row.integer(0)
            let nid = try row.integer(1)
            let did = try row.integer(2)
            let ord = try row.integer(3)
            let type = try row.integer(4)
            let queue = try row.integer(5)
            _ = try row.integer(6)
            let reps = try row.integer(7)
            guard cid > 0, seen.insert(cid).inserted, (0...65_535).contains(ord) else { throw Failure.invalidData }
            guard let note = notes[nid], let model = models[String(note.model)],
                  let name = decks[String(did)]?["name"] as? String else {
                result.issue(.missingParent, LearningImport.identity("anki-row", [String(cid)]))
                return
            }
            let key = LearningImport.identity("anki", [note.guid, String(ord)])
            guard !duplicates.contains(note.guid), directions[Direction(note: nid, ordinal: ord)] == 1 else {
                result.issue(.duplicateIdentity, key)
                return
            }
            guard (0...3).contains(type), (-3...4).contains(queue), reps >= 0 else {
                result.issue(.invalidRecord, key)
                return
            }
            renderBudget -= name.utf8.count + note.fields.reduce(0) { $0 + $1.utf8.count }
            guard renderBudget >= 0, name.utf8.count <= 4096 else { throw LearningArchive.ReadError.limitExceeded }
            let path = name.components(separatedBy: "::")
            guard path.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                result.issue(.invalidRecord, key)
                return
            }
            let sides: Sides
            var owner: String?
            var occlusion: RecallOcclusion?
            if integer(model["originalStockKind"]) == 6 ||
                (model["name"] as? String)?.localizedCaseInsensitiveContains("image occlusion") == true ||
                note.fields.contains(where: { $0.contains("::image-occlusion:") }) {
                // Preview-only cards do not establish an active study direction.
                guard queue != 4 else { result.issue(.unsupportedRecord, key); return }
                if images[nid] == nil, !invalidImages.contains(nid) {
                    images[nid] = imageNote(note, model: model)
                    if images[nid] == nil { invalidImages.insert(nid) }
                }
                guard let image = images[nid], let target = image.targets[ord + 1] else {
                    result.issue(.unsupportedMask, key)
                    return
                }
                guard !image.image.isEmpty else { result.issue(.missingMedia, key); return }
                guard let file = try result.occlusionImage(image.image, owner: image.owner, files: media) else { return }
                owner = image.owner
                occlusion = RecallOcclusion(attachmentID: file.id, digest: file.digest, masks: image.masks,
                                            targetID: target.id, hideAll: image.hideAll)
                sides = Sides(front: image.front, back: image.back, kind: .cloze)
            } else {
                guard let rendered = try render(note, model: model, ord: ord) else {
                    result.issue(.unsupportedTemplate, key)
                    return
                }
                sides = rendered
                try result.scanMedia(sides.front + "\n" + sides.back, source: key, base: [], files: media)
            }
            let deck = try result.deck(key: LearningImport.identity("anki-deck", path), path: path)
            var card = LearningPreviewBuilder.Card(key: key, deck: deck, front: sides.front, back: sides.back,
                                                  kind: sides.kind, documentID: owner, occlusion: occlusion,
                                                  suspended: queue == -1 || (occlusion != nil && queue < 0))
            if invalid.contains(cid) {
                result.issue(.invalidHistory, key)
            } else if let events = history[cid] {
                card.reviews = events.sorted { ($0.reviewedAtMilliseconds ?? 0) < ($1.reviewedAtMilliseconds ?? 0) }
            }
            // Anki's due field is overloaded. Only the local scheduler can derive a Tagwerk due day.
            if type != 0 || reps != 0 || queue < -1 { result.issue(.scheduleNotImported, key) }
            try result.add(card)
        }
        for cid in Set(history.keys).union(invalid).subtracting(seen).sorted() {
            result.issue(.orphanReview, LearningImport.identity("anki-orphan", [String(cid)]))
        }
    }

    /// Adapt the normalized tables to the same validated rendering path as schema 11.
    /// https://github.com/ankitects/anki/blob/main/rslib/src/storage/upgrades/schema15_upgrade.sql
    /// https://github.com/ankitects/anki/blob/main/proto/anki/notetypes.proto
    private static func modernMetadata(_ db: AnkiDatabase) throws -> ([String: Object], [String: Object]) {
        var decks: [String: Object] = [:]
        try db.rows("SELECT id, name FROM main.decks", limit: 20_000) { row in
            let id = String(try row.integer(0))
            let name = try row.text(1)
            guard name.utf8.count <= 4096 else { throw LearningArchive.ReadError.limitExceeded }
            guard decks[id] == nil, !name.contains("::") else { throw Failure.invalidData }
            decks[id] = ["name": name.replacingOccurrences(of: "\u{1f}", with: "::")]
        }

        // Ordinals, not row order or localized names, bind fields to note values and cards to templates.
        var fields: [Int: [Int: Object]] = [:]
        try db.rows("SELECT ntid, ord, name, config FROM main.fields", limit: 20_000) { row in
            let id = try row.integer(0)
            let ord = try row.integer(1)
            let name = try row.text(2)
            guard (0..<128).contains(ord), name.utf8.count <= 256 else { throw LearningArchive.ReadError.limitExceeded }
            let config = try AnkiProtobuf(row.blob(3), retaining: [10])
            var field: Object = ["ord": ord, "name": name]
            if let tag = try config.integer(10) { field["tag"] = tag }
            guard fields[id, default: [:]].updateValue(field, forKey: ord) == nil else { throw Failure.invalidData }
        }
        var templates: [Int: [Int: Object]] = [:]
        try db.rows("SELECT ntid, ord, config FROM main.templates", limit: 20_000) { row in
            let id = try row.integer(0)
            let ord = try row.integer(1)
            guard (0..<128).contains(ord) else { throw LearningArchive.ReadError.limitExceeded }
            let config = try AnkiProtobuf(row.blob(2), retaining: [1, 2])
            let template: Object = ["ord": ord, "qfmt": try config.string(1) ?? "", "afmt": try config.string(2) ?? ""]
            guard templates[id, default: [:]].updateValue(template, forKey: ord) == nil else { throw Failure.invalidData }
        }
        var models: [String: Object] = [:]
        try db.rows("SELECT id, name, config FROM main.notetypes", limit: 10_000) { row in
            let id = try row.integer(0)
            let name = try row.text(1)
            guard name.utf8.count <= 4096 else { throw LearningArchive.ReadError.limitExceeded }
            guard models[String(id)] == nil else { throw Failure.invalidData }
            let config = try AnkiProtobuf(row.blob(2), retaining: [1, 9])
            let orderedFields = fields[id] ?? [:]
            let orderedTemplates = templates[id] ?? [:]
            models[String(id)] = [
                "name": name, "type": try config.integer(1) ?? 0,
                "originalStockKind": try config.integer(9) ?? 0,
                "flds": orderedFields.keys.sorted().compactMap { orderedFields[$0] },
                "tmpls": orderedTemplates.keys.sorted().compactMap { orderedTemplates[$0] }
            ]
        }
        return (decks, models)
    }

    private struct Sides {
        let front: String
        let back: String
        var kind: LearningPrompt.Kind = .basic
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number.doubleValue)
    }

    /// Match a small grammar of exact field substitutions. No HTML renderer, script or template engine.
    private static func render(_ note: Note, model: Object, ord: Int) throws -> Sides? {
        guard let type = integer(model["type"]), let fields = model["flds"] as? [Object],
              let templates = model["tmpls"] as? [Object], fields.count == note.fields.count,
              templates.count <= 128 else { return nil }
        var values: [String: String] = [:]
        for (index, field) in fields.enumerated() {
            guard integer(field["ord"]) == index, let name = field["name"] as? String,
                  !name.isEmpty, name.utf8.count <= 256, name.rangeOfCharacter(from: CharacterSet(charactersIn: "{}:#/^")) == nil,
                  values[name] == nil, name != "FrontSide" else { return nil }
            values[name] = note.fields[index]
        }
        let matching = templates.filter { integer($0["ord"]) == (type == 1 ? 0 : ord) }
        guard matching.count == 1, let q = matching.first?["qfmt"] as? String,
              let a = matching.first?["afmt"] as? String, q.utf8.count <= 1024, a.utf8.count <= 2048 else { return nil }
        let question = q.trimmingCharacters(in: .whitespacesAndNewlines)
        var answer = a.trimmingCharacters(in: .whitespacesAndNewlines)
        if type == 0 {
            if answer.hasPrefix("{{FrontSide}}") {
                answer = String(answer.dropFirst("{{FrontSide}}".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let rule = ["<hr id=answer>", "<hr id=\"answer\">", "<hr>"].first(where: { answer.hasPrefix($0) })
                else { return nil }
                answer = String(answer.dropFirst(rule.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let front = values.first(where: { question == "{{\($0.key)}}" })?.value,
                  let back = values.first(where: { answer == "{{\($0.key)}}" })?.value else { return nil }
            return Sides(front: front, back: back)
        }
        guard type == 1, let raw = values.first(where: { question == "{{cloze:\($0.key)}}" })?.value,
              answer.hasPrefix(question) else { return nil }
        var suffix = String(answer.dropFirst(question.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        if suffix.hasPrefix("<br>") { suffix = String(suffix.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines) }
        var extra = ""
        if !suffix.isEmpty {
            guard let field = values.first(where: { suffix == "{{\($0.key)}}" })?.value else { return nil }
            if !field.isEmpty { extra = "\n" + field }
        }
        return try cloze(raw, target: ord + 1, extra: extra)
    }

    private static func cloze(_ text: String, target: Int, extra: String) throws -> Sides? {
        let regex = try NSRegularExpression(pattern: #"\{\{c([1-9][0-9]*)::([^{}]+)\}\}"#)
        let raw = text as NSString
        var offset = 0
        var front = ""
        var back = ""
        var found = false
        for match in regex.matches(in: text, range: NSRange(location: 0, length: raw.length)) {
            let prefix = raw.substring(with: NSRange(location: offset, length: match.range.location - offset))
            let parts = raw.substring(with: match.range(at: 2)).components(separatedBy: "::")
            guard let index = Int(raw.substring(with: match.range(at: 1))), parts.count <= 2,
                  !parts[0].isEmpty, !prefix.contains("{{"), !prefix.contains("}}") else { return nil }
            let hint = parts.count == 2 ? parts[1] : "…"
            found = found || index == target
            front += prefix + (index == target ? "[\(hint)]" : parts[0])
            back += prefix + parts[0]
            offset = NSMaxRange(match.range)
        }
        let tail = raw.substring(from: offset)
        guard found, !tail.contains("{{"), !tail.contains("}}") else { return nil }
        return Sides(front: front + tail, back: back + tail + extra, kind: .cloze)
    }
}

private extension AnkiReader {
    // Schema 11 preserves originalStockKind and the localized field roles as numeric tags.
    // https://github.com/ankitects/anki/blob/main/proto/anki/notetypes.proto
    // https://github.com/ankitects/anki/blob/main/ts/routes/image-occlusion/shapes/to-cloze.ts
    // Read data fields only. Stock templates contain JavaScript and are never evaluated or copied.
    struct ImageNote {
        let owner: String
        let image: String
        let front: String
        let back: String
        let targets: [Int: RecallOcclusion.Mask]
        let masks: [RecallOcclusion.Mask]
        let hideAll: Bool
    }

    private static func imageNote(_ note: Note, model: Object) -> ImageNote? {
        guard integer(model["type"]) == 1, let fields = model["flds"] as? [Object],
              fields.count == note.fields.count, (4...5).contains(fields.count) else { return nil }
        let stock = integer(model["originalStockKind"])
        let names = ["Occlusion", "Image", "Header", "Back Extra", "Comments"]
        let tagged = fields.contains { $0["tag"] != nil && !($0["tag"] is NSNull) }
        guard stock == 6 || (model["originalStockKind"] == nil && model["name"] as? String == "Image Occlusion")
        else { return nil }
        var values: [Int: String] = [:]
        var seen = Set<String>()
        for (index, field) in fields.enumerated() {
            guard integer(field["ord"]) == index, let name = field["name"] as? String,
                  !name.isEmpty, name.utf8.count <= 256, seen.insert(name).inserted,
                  let role = tagged ? integer(field["tag"]) : names.firstIndex(of: name),
                  names.indices.contains(role), values[role] == nil,
                  names.firstIndex(of: name).map({ $0 == role }) ?? true else { return nil }
            values[role] = note.fields[index]
        }
        guard let raw = values[0], let tag = values[1],
              let header = values[2].flatMap(plainLabel), let extra = values[3].flatMap(plainLabel) else { return nil }
        let markup = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let image: String
        if markup.isEmpty {
            image = ""
        } else {
            guard let match = markup.wholeMatch(of: #/<img\s+src="([^"<>]*)"\s*/?>/#) else { return nil }
            image = String(match.1)
        }

        let owner = LearningImport.identity("anki-image", [note.guid])
        let pieces = raw.components(separatedBy: "}}")
        guard (2...65).contains(pieces.count), let end = pieces.last, separator(end) else { return nil }
        var targets: [Int: RecallOcclusion.Mask] = [:]
        var hideAll: Bool?
        for piece in pieces.dropLast() {
            guard let start = piece.range(of: "{{c"), separator(String(piece[..<start.lowerBound])),
                  let marker = piece.range(of: "::image-occlusion:rect:", range: start.upperBound..<piece.endIndex)
            else { return nil }
            let number = String(piece[start.upperBound..<marker.lowerBound])
            guard let ordinal = Int(number), (1...65_535).contains(ordinal), String(ordinal) == number,
                  targets[ordinal] == nil else { return nil }
            var attributes: [String: String] = [:]
            for part in piece[marker.upperBound...].split(separator: ":", omittingEmptySubsequences: false) {
                let pair = part.split(separator: "=", omittingEmptySubsequences: false)
                guard pair.count == 2, attributes.updateValue(String(pair[1]), forKey: String(pair[0])) == nil
                else { return nil }
            }
            guard let left = units(attributes.removeValue(forKey: "left")),
                  let top = units(attributes.removeValue(forKey: "top")),
                  let width = units(attributes.removeValue(forKey: "width")),
                  let height = units(attributes.removeValue(forKey: "height")),
                  (attributes.removeValue(forKey: "angle") ?? "0") == "0" else { return nil }
            let mode = attributes.removeValue(forKey: "oi") ?? "0"
            guard attributes.isEmpty, mode == "0" || mode == "1",
                  hideAll == nil || hideAll == (mode == "1") else { return nil }
            hideAll = mode == "1"
            let id = LearningImport.uuid(LearningImport.identity("anki-mask", [owner, number]))
            targets[ordinal] = .init(id: id, left: left, top: top, right: left + width, bottom: top + height)
        }
        let masks = targets.keys.sorted().compactMap { targets[$0] }
        guard let hideAll, RecallOcclusion.accepts(masks) else { return nil }
        return ImageNote(owner: owner, image: image,
                         front: header.isEmpty ? "Identify the hidden area." : header,
                         back: extra.isEmpty ? "See the revealed area." : extra,
                         targets: targets, masks: masks, hideAll: hideAll)
    }

    static func separator(_ text: String) -> Bool {
        ["", "<br>", "<br/>", "<br />"].contains(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func plainLabel(_ text: String) -> String? {
        let label = text.replacingOccurrences(of: "<br>", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard label.rangeOfCharacter(from: CharacterSet(charactersIn: "<>[]{}")) == nil,
              !label.localizedCaseInsensitiveContains("attachment:"),
              !label.localizedCaseInsensitiveContains("://") else { return nil }
        return label
    }

    // Anki emits up to four decimal places, including ".0000" and "1.". Never clamp or round.
    static func units(_ text: String?) -> Int? {
        guard let text, !text.isEmpty, text != "." else { return nil }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, ["", "0", "1"].contains(String(parts[0])) else { return nil }
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard fraction.utf8.count <= 4, fraction.utf8.allSatisfy({ (48...57).contains($0) }),
              let digits = Int(fraction + String(repeating: "0", count: 4 - fraction.utf8.count)) else { return nil }
        if parts[0] == "1" { return digits == 0 ? RecallOcclusion.Mask.scale : nil }
        return digits
    }
}

/// https://www.sqlite.org/security.html and https://www.sqlite.org/c3ref/deserialize.html
/// The schema and all rows are untrusted. No filename is ever passed to SQLite.
private struct AnkiDatabase {
    private static let invalid = LearningImport.Failure.invalidDatabase
    private let handle: OpaquePointer

    static func withReader(_ data: Data, modern: Bool, read: (Self) throws -> Void) throws {
        guard data.count <= AnkiReader.maximumDatabaseBytes else { throw LearningArchive.ReadError.limitExceeded }
        guard data.count >= 512, data.starts(with: "SQLite format 3\0".utf8),
              data.dropFirst(18).starts(with: [1, 1]) || (modern && data.dropFirst(18).starts(with: [2, 2]))
        else { throw invalid }
        // Anki closes schema 18 exports in WAL mode. SQLite documents switching the two header bytes
        // on a standalone snapshot before deserialization, and padding untrusted input by 20 bytes.
        var copy = data
        copy[copy.startIndex + 18] = 1
        copy[copy.startIndex + 19] = 1
        copy.append(Data(repeating: 0, count: 20))
        try copy.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            var connection: OpaquePointer?
            let status = sqlite3_open_v2(":memory:", &connection,
                                         SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_PRIVATECACHE, nil)
            defer { sqlite3_close(connection) }
            guard status == SQLITE_OK, let db = connection else { throw invalid }
            let length = Int64(data.count)
            guard sqlite3_deserialize(db, "main", bytes.bindMemory(to: UInt8.self).baseAddress, length, Int64(bytes.count),
                                      UInt32(SQLITE_DESERIALIZE_READONLY)) == SQLITE_OK else { throw invalid }
            sqlite3_limit(db, SQLITE_LIMIT_ATTACHED, 0)
            sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 4_194_304)
            sqlite3_limit(db, SQLITE_LIMIT_SQL_LENGTH, 65_536)
            sqlite3_limit(db, SQLITE_LIMIT_COLUMN, 64)
            sqlite3_limit(db, SQLITE_LIMIT_EXPR_DEPTH, 16)
            sqlite3_limit(db, SQLITE_LIMIT_TRIGGER_DEPTH, 0)
            sqlite3_limit(db, SQLITE_LIMIT_VDBE_OP, 25_000)
            let settings = """
                PRAGMA trusted_schema=OFF;
                PRAGMA temp_store=MEMORY;
                PRAGMA cell_size_check=ON;
                PRAGMA query_only=ON;
                """
            guard sqlite3_exec(db, settings, nil, nil, nil) == SQLITE_OK else { throw invalid }
            let authorization = sqlite3_set_authorizer(db, { _, action, table, _, database, source in
                guard source == nil else { return SQLITE_DENY }
                if action == SQLITE_SELECT { return SQLITE_OK }
                guard action == SQLITE_READ, let database, String(cString: database) == "main",
                      let table, ["sqlite_master", "sqlite_schema", "col", "notes", "cards", "revlog",
                                  "decks", "notetypes", "fields", "templates"]
                        .contains(String(cString: table)) else { return SQLITE_DENY }
                return SQLITE_OK
            }, nil)
            guard authorization == SQLITE_OK else { throw invalid }
            var budget = 20_000
            try withUnsafeMutablePointer(to: &budget) { pointer in
                sqlite3_progress_handler(db, 1000, { context in
                    guard let context else { return 1 }
                    let remaining = context.assumingMemoryBound(to: Int.self)
                    remaining.pointee -= 1
                    return remaining.pointee > 0 ? 0 : 1
                }, pointer)
                defer { sqlite3_progress_handler(db, 0, nil, nil) }
                try read(Self(handle: db))
            }
        }
    }

    func rows(_ sql: StaticString, limit: Int, visit: (Row) throws -> Void) throws {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v3(handle, sql.description, -1, UInt32(SQLITE_PREPARE_NO_VTAB), &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard status == SQLITE_OK, let statement, sqlite3_stmt_readonly(statement) != 0 else { throw Self.invalid }
        var count = 0
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return
            case SQLITE_ROW:
                count += 1
                guard count <= limit else { throw LearningArchive.ReadError.limitExceeded }
                try visit(Row(statement: statement))
            default: throw Self.invalid
            }
        }
    }

    struct Row {
        let statement: OpaquePointer

        func integer(_ index: Int32) throws -> Int {
            guard sqlite3_column_type(statement, index) == SQLITE_INTEGER,
                  let value = Int(exactly: sqlite3_column_int64(statement, index)) else { throw AnkiDatabase.invalid }
            return value
        }

        func blob(_ index: Int32) throws -> Data {
            guard sqlite3_column_type(statement, index) == SQLITE_BLOB else { throw AnkiDatabase.invalid }
            let length = Int(sqlite3_column_bytes(statement, index))
            if length == 0 { return Data() }
            guard let bytes = sqlite3_column_blob(statement, index) else { throw AnkiDatabase.invalid }
            return Data(bytes: bytes, count: length)
        }

        func text(_ index: Int32) throws -> String {
            guard sqlite3_column_type(statement, index) == SQLITE_TEXT,
                  let bytes = sqlite3_column_text(statement, index) else { throw AnkiDatabase.invalid }
            let buffer = UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, index)))
            guard !buffer.contains(0), let value = String(bytes: buffer, encoding: .utf8) else { throw AnkiDatabase.invalid }
            return value
        }
    }
}
