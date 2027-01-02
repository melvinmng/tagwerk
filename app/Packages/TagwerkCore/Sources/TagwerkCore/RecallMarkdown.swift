import Foundation

/// Each side is an indented code block. It can contain headings, fences and blank lines.
enum RecallMarkdown {
    private static let title = "# Tagwerk Recall v1"
    private static let indent = "    "

    private static let extendedTitle = "# Tagwerk Recall v2"

    static func write(_ rows: [RecallRow], extended: Bool = false) -> String {
        let title = extended ? extendedTitle : Self.title
        var output = title + "\n"

        func field(_ label: String, _ value: String) {
            output += "\n### " + label + "\n\n"
            let escaped = value.replacingOccurrences(of: "&", with: "&amp;", options: .literal)
                .replacingOccurrences(of: "\r", with: "&#13;", options: .literal)
            for line in escaped.split(separator: "\n", omittingEmptySubsequences: false) {
                output += indent + line + "\n"
            }
        }

        for row in rows {
            if row.kind == "deck" {
                output += "\n## Deck " + row.id + "\n"
                field("Name", row.nameOrFront)
            } else {
                output += "\n## Card " + row.id + "\n"
                field("Deck", row.deckID)
                field("Front", row.nameOrFront)
                field("Back", row.back)
                field("Source", row.source.isEmpty ? "-" : row.source)
                field("Reviews", row.reviews)
            }
            if extended { field("Metadata", row.metadata.isEmpty ? "-" : row.metadata) }
        }
        return output
    }

    static func read(_ text: String) throws -> [RecallRow] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
        var lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)[...]
        if lines.last == "" { lines.removeLast() }
        let heading = lines.popFirst()
        let extended = heading == Substring(extendedTitle)
        guard extended || heading == Substring(title) else { throw RecallExchangeError.invalidHeader }
        var rows: [RecallRow] = []
        while !lines.isEmpty {
            let error = RecallExchangeError.invalidRecord(rows.count + 1)

            func field(_ label: String) throws -> String {
                guard lines.popFirst() == "", lines.popFirst() == Substring("### " + label),
                      lines.popFirst() == "" else { throw error }
                var content: [String] = []
                while let line = lines.first, line.utf8.starts(with: indent.utf8) {
                    content.append(String(line.unicodeScalars.dropFirst(indent.count)))
                    lines.removeFirst()
                }
                guard !content.isEmpty else { throw error }
                return content.joined(separator: "\n")
                    .replacingOccurrences(of: "&#13;", with: "\r", options: .literal)
                    .replacingOccurrences(of: "&amp;", with: "&", options: .literal)
            }

            guard lines.popFirst() == "", let heading = lines.popFirst() else { throw error }
            if heading.hasPrefix("## Deck ") {
                let id = String(heading.dropFirst("## Deck ".count))
                rows.append(RecallRow(kind: "deck", id: id, nameOrFront: try field("Name")))
            } else if heading.hasPrefix("## Card ") {
                let id = String(heading.dropFirst("## Card ".count))
                let deckID = try field("Deck")
                let front = try field("Front")
                let back = try field("Back")
                let source = try field("Source")
                guard !source.isEmpty else { throw error }
                rows.append(RecallRow(kind: "card", id: id, deckID: deckID, nameOrFront: front, back: back,
                                      source: source == "-" ? "" : source, reviews: try field("Reviews")))
            } else {
                throw error
            }
            if extended {
                let metadata = try field("Metadata")
                guard !metadata.isEmpty else { throw error }
                rows[rows.count - 1].metadata = metadata == "-" ? "" : metadata
                rows[rows.count - 1].extended = true
            }
        }
        return rows
    }
}
