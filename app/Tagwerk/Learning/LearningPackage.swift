import Foundation
import TagwerkCore

/// A self-contained, plaintext learning archive. No settings, keys, paths, or journal before-images.
struct LearningPackage: Codable, Equatable, Sendable {
    enum Format: String, CaseIterable, Sendable {
        case json = "json", markdown = "md", csv = "csv"
    }

    enum Failure: Error, Equatable { case unsupportedVersion, invalid, integrity }

    var folders: [NoteFolderBackup] = []
    var notes: [NoteBackup] = []
    var attachments: [NoteAttachmentBackup] = []
    var recall = RecallArchive()
    var goals: [StudyGoalBackup] = []
    /// A single flag avoids publishing names, identifiers or counts of inaccessible sources.
    var excluded = false

    private struct Header: Codable {
        let format: String
        let version: Int
    }

    private struct Envelope: Codable {
        let header: Header
        let sha256: Data
        let payload: LearningPackage
    }

    private static let header = Header(format: "tagwerk.learning", version: 1)
    private static let markdown = "# Tagwerk Learning\n\n"
    private static let csv = "Tagwerk Learning,ID,Text,Answer\r\n"
    private static let markdownMarker = "\n\n    tagwerk.learning:"
    private static let csvMarker = "\r\nArchive,,,tagwerk.learning:"

    static func recognizes(_ data: Data) -> Bool {
        data.starts(with: markdown.utf8) || data.starts(with: csv.utf8)
            || data.prefix(128).range(of: Data(#""format":"tagwerk.learning""#.utf8)) != nil
            || data.range(of: Data(markdownMarker.utf8)) != nil
    }

    /// Check the version before decoding rows. Require the exact wire representation, including
    /// the human-readable portion, so editing just one representation cannot silently lose edits.
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= LearningArchive.Limits().maximumInputBytes else { throw LearningArchive.ReadError.limitExceeded }
        let format: Format
        let json: Data
        if data.starts(with: markdown.utf8) || data.starts(with: csv.utf8) {
            format = data.starts(with: markdown.utf8) ? .markdown : .csv
            let marker = format == .markdown ? markdownMarker : csvMarker
            guard let range = data.range(of: Data(marker.utf8), options: .backwards),
                  let decoded = Data(base64Encoded: data[range.upperBound...]) else { throw Failure.invalid }
            json = decoded
        } else {
            format = .json
            json = data
        }
        let decoder = JSONDecoder()
        struct Prefix: Decodable { let header: Header }
        let info = try decoder.decode(Prefix.self, from: json).header
        guard info.format == header.format else { throw Failure.invalid }
        guard info.version == header.version else { throw Failure.unsupportedVersion }
        let value = try decoder.decode(Envelope.self, from: json)
        guard try value.payload.encode(as: format) == data else { throw Failure.integrity }
        return value.payload
    }

    func encode(as format: Format) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payload = try encoder.encode(self)
        let digest = CloudSnapshot.digest(payload)
        let json = try encoder.encode(Envelope(header: Self.header, sha256: digest, payload: self))
        let limit = LearningArchive.Limits().maximumInputBytes
        guard json.count <= limit else { throw LearningArchive.ReadError.limitExceeded }
        if format == .json { return json }

        var text = format == .markdown ? Self.markdown : Self.csv
        func field(_ value: String) -> String {
            let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first
            let prefix = first.map { "=+-@".contains($0) } == true ? "'" : ""
            return "\"" + prefix + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        func row(_ type: String, _ id: UUID, _ value: String, _ answer: String = "") {
            if format == .csv {
                text += [type, id.uuidString, field(value), field(answer)].joined(separator: ",") + "\r\n"
            } else {
                // Indent literal text to prevent HTML, remote images or injected links from rendering.
                text += "## " + type + " " + id.uuidString + "\n\n"
                for side in [value, answer] where !side.isEmpty {
                    text += "    " + side.components(separatedBy: .newlines).joined(separator: "\n    ") + "\n\n"
                }
            }
        }
        for item in folders { row("Folder", item.id, item.name) }
        for item in notes { row("Note", item.id, item.text) }
        for item in recall.decks { row("Deck", item.id, item.name) }
        for item in recall.cards {
            let card = try JSONDecoder().decode(RecallCardBackup.Content.self, from: item.content)
            row("Card", item.id, card.front, card.back)
        }
        for item in goals { row("Exam", item.id, try item.archive().goal.title) }
        for item in attachments { row("Attachment", item.id, item.fileName) }
        text += format == .markdown ? Self.markdownMarker : Self.csvMarker
        guard text.utf8.count + ((json.count + 2) / 3) * 4 <= limit else { throw LearningArchive.ReadError.limitExceeded }
        var result = Data(text.utf8)
        result.append(json.base64EncodedData())
        return result
    }
}
