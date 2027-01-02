import CoreFoundation
import Foundation
import TagwerkCore

/// Complete has no published stable schema. Accept only explicit card links and directions.
/// Field references: @remnote/plugin-sdk 0.0.46, interfaces.d.ts and name_spaces/card.d.ts.
/// https://help.remnote.com/en/articles/7898019-exporting-and-printing-notes
enum RemNoteReader {
    private typealias Object = [String: Any]
    private typealias Failure = LearningImport.Failure

    static func read(_ data: Data, timeZone: TimeZone = .current) throws -> LearningImportPreview {
        try read(entries: ["rem.json": data], timeZone: timeZone)
    }

    static func read(entries: [String: Data], timeZone: TimeZone = .current) throws -> LearningImportPreview {
        var files = try LearningImport.validated(entries)
        let roots = files.keys.filter { ["rem.json", "docs.json"].contains(LearningImport.components($0).last ?? "") }
        guard roots.count <= 1 else { throw Failure.ambiguousPackage }
        guard let root = roots.first, let data = files.removeValue(forKey: root) else { throw Failure.unsupportedFormat }
        let base = Array(LearningImport.components(root).dropLast())
        let companion = (base + ["cards.json"]).joined(separator: "/")
        let object = try LearningImport.json(data)
        let docs: [Object]
        let cards: [Object]
        if let envelope = object as? Object, let rows = envelope["docs"] as? [Object] {
            guard envelope["version"] == nil, envelope["schemaVersion"] == nil else { throw Failure.unsupportedVersion }
            guard files[companion] == nil else { throw Failure.ambiguousPackage }
            docs = rows
            if let raw = envelope["cards"] {
                guard let records = raw as? [Object] else { throw Failure.invalidData }
                cards = records
            } else { cards = [] }
        } else if let rows = object as? [Object] {
            docs = rows
            if let data = files.removeValue(forKey: companion) {
                guard let records = try LearningImport.json(data) as? [Object] else { throw Failure.invalidData }
                cards = records
            } else { cards = [] }
        } else { throw Failure.invalidData }
        guard docs.count <= 100_000, cards.count <= 100_000 else { throw LearningArchive.ReadError.limitExceeded }
        var result = LearningPreviewBuilder(format: .remNote)
        if cards.isEmpty && docs.contains(where: { $0["value"] != nil || $0["backText"] != nil }) {
            result.issue(.missingCardMetadata, LearningImport.identity("remnote", [root]))
        }
        var nodes: [String: Node] = [:]
        let docIDs = counts(docs)
        for (index, row) in docs.enumerated() {
            let id = identifier(row["_id"])
            let key = documentKey(id ?? "invalid:\(index)")
            guard let id else { result.issue(.invalidRecord, key); continue }
            guard docIDs[id] == 1 else { result.issue(.duplicateIdentity, key); continue }
            let parent = identifier(row["parent"])
            if row["parent"] != nil && !(row["parent"] is NSNull) && parent == nil {
                result.issue(.missingParent, key)
                continue
            }
            if row["query"] != nil { result.issue(.query, key); continue }
            if row["portal"] != nil || number(row["type"]) == 6 { result.issue(.portal, key); continue }
            if row["type"] != nil && ![0.0, 1, 2, 4].contains(number(row["type"]) ?? -1) {
                result.issue(.unsupportedRecord, key)
                continue
            }
            guard row["key"] == nil || row["text"] == nil, row["value"] == nil || row["backText"] == nil else {
                result.issue(.invalidRecord, key)
                continue
            }
            let front = try text(row["key"] ?? row["text"], key, base, files, &result)
            let rawBack = row["value"] ?? row["backText"]
            let back = try text(rawBack, key, base, files, &result)
            guard let front, !front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  rawBack == nil || rawBack is NSNull || back != nil else {
                result.issue(.unsupportedRecord, key)
                continue
            }
            nodes[id] = Node(parent: parent, front: front, back: back)
        }

        var paths: [String: [String]] = [:]
        var pathBudget = 32 * 1024 * 1024
        var rootsByID: [String: String] = [:]
        for row in docs {
            guard let id = identifier(row["_id"]), let node = nodes[id] else { continue }
            var chain: [String] = []
            var next: String? = id
            var seen: Set<String> = []
            while let current = next, let item = nodes[current], seen.insert(current).inserted {
                pathBudget -= 32 + item.front.utf8.count + current.utf8.count
                guard pathBudget >= 0 else { throw LearningArchive.ReadError.limitExceeded }
                chain.append(current)
                next = item.parent
            }
            let key = documentKey(id)
            guard next == nil, let rootID = chain.last else { result.issue(.missingParent, key); continue }
            let path = chain.reversed().compactMap { nodes[$0]?.front }
            paths[id] = path
            rootsByID[id] = rootID
            result.documents.append(.init(externalID: key, path: path, text: node.front, back: node.back,
                                          parentID: node.parent.map(documentKey)))
        }

        let cardIDs = counts(cards)
        var directions: [Direction: Int] = [:]
        for row in cards {
            if let direction = direction(row) { directions[direction, default: 0] += 1 }
        }
        for (index, row) in cards.enumerated() {
            let id = identifier(row["_id"])
            let key = LearningImport.identity("remnote-card", [id ?? "invalid:\(index)"])
            guard let id else { result.issue(.invalidRecord, key); continue }
            guard cardIDs[id] == 1 else { result.issue(.duplicateIdentity, key); continue }
            guard let rem = identifier(row["remId"]), let node = nodes[rem],
                  let rootID = rootsByID[rem], let rootPath = paths[rootID] else {
                result.issue(.missingParent, key)
                continue
            }
            guard let direction = direction(row) else { result.issue(.unsupportedRecord, key); continue }
            guard directions[direction] == 1 else { result.issue(.duplicateIdentity, key); continue }
            let reversed = direction.reversed
            guard let back = node.back else { result.issue(.invalidRecord, key); continue }
            let deck = try result.deck(key: documentKey(rootID), path: rootPath)
            var card = LearningPreviewBuilder.Card(key: key, deck: deck,
                                                  front: reversed ? back : node.front, back: reversed ? node.front : back,
                                                  documentID: documentKey(rem))
            if let raw = row["history"] ?? row["repetitionHistory"] {
                if row["history"] != nil && row["repetitionHistory"] != nil {
                    result.issue(.invalidHistory, key)
                } else if let events = history(raw, key: key, timeZone: timeZone) {
                    card.reviews = events
                } else { result.issue(.invalidHistory, key) }
            }
            if row["nextTime"] != nil || row["nextRepetitionTime"] != nil { result.issue(.scheduleNotImported, key) }
            try result.add(card)
        }
        result.reportUnused(Array(files.keys))
        return try result.finish()
    }

    private struct Direction: Hashable {
        let rem: String
        let reversed: Bool
    }

    private static func direction(_ row: Object) -> Direction? {
        guard let rem = identifier(row["remId"]) else { return nil }
        switch (row["cardType"] as? String, row["type"] as? String) {
        case ("f", nil) where row["type"] == nil, (nil, "forward") where row["cardType"] == nil:
            return Direction(rem: rem, reversed: false)
        case ("b", nil) where row["type"] == nil, (nil, "backward") where row["cardType"] == nil:
            return Direction(rem: rem, reversed: true)
        default: return nil
        }
    }

    private struct Node {
        let parent: String?
        let front: String
        let back: String?
    }

    private static func documentKey(_ id: String) -> String { LearningImport.identity("remnote-doc", [id]) }

    private static func identifier(_ value: Any?) -> String? {
        guard let id = value as? String, !id.isEmpty, id.utf8.count <= 256,
              id.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else { return nil }
        return id
    }

    private static func counts(_ rows: [Object]) -> [String: Int] {
        rows.reduce(into: [:]) { counts, row in
            if let id = identifier(row["_id"]) { counts[id, default: 0] += 1 }
        }
    }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.doubleValue
    }

    private static func history(_ raw: Any, key: String, timeZone: TimeZone) -> [RecallReview]? {
        guard let rows = raw as? [Object] else { return nil }
        let grades: [Double: RecallRating] = [0: .again, 0.5: .hard, 1: .good, 1.5: .easy]
        var seen: Set<Int> = []
        var events: [RecallReview] = []
        for row in rows {
            if let value = row["isCram"] {
                guard let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID(),
                      !flag.boolValue else { return nil }
            }
            guard let date = number(row["date"]), let ms = Int(exactly: date), seen.insert(ms).inserted,
                  let score = number(row["score"]), let grade = grades[score],
                  let event = LearningImport.review(key: key, milliseconds: ms, rating: grade, timeZone: timeZone)
            else { return nil }
            events.append(event)
        }
        return events.sorted { ($0.reviewedAtMilliseconds ?? 0) < ($1.reviewedAtMilliseconds ?? 0) }
    }

    private static func text(_ value: Any?, _ key: String, _ base: [String], _ files: [String: Data],
                             _ result: inout LearningPreviewBuilder) throws -> String? {
        guard let value, !(value is NSNull) else { return nil }
        let parts = value as? [Any] ?? [value]
        var text = ""
        for part in parts {
            if let plain = part as? String { text += plain; continue }
            guard let item = part as? Object, let tag = item["i"] as? String else { return nil }
            switch tag {
            case "m":
                guard let plain = item["text"] as? String else { return nil }
                if item.count > 2 { result.issue(.unsupportedFormatting, key) }
                text += plain
            case "i", "a":
                // The SDK exposes block coordinates and cId but no coordinate units or export
                // mapping for the reveal mode. Never turn these into ordinary forward cards.
                let masked = ["blocks", "clozeOrder"].contains { field in
                    guard let value = item[field] else { return false }
                    return (value as? [Any])?.isEmpty != true
                }
                if masked { result.issue(.unsupportedMask, key) }
                guard let url = item["url"] as? String, !url.isEmpty else {
                    result.issue(.missingMedia, key)
                    return nil
                }
                try result.reference(url, source: key, base: base, files: files, record: !masked)
                guard !masked else { return nil }
                text += tag == "i" ? "[Image]" : "[Audio]"
            default: return nil
            }
        }
        return text
    }
}
