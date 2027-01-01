import Foundation
import TagwerkCore

enum RecallPrefill {
    /// Keep a one-line note as the answer so the user can supply a question.
    static func note(_ markdown: String) -> (front: String, back: String)? {
        let plain = MarkdownText.plainText(markdown).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty, MarkdownText.attachmentIDs(in: plain).isEmpty else { return nil }
        guard let newline = plain.firstIndex(where: \.isNewline) else { return ("", plain) }
        return (String(plain[..<newline]), String(plain[newline...]).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func reference(_ source: RecallSource, includePage: Bool) throws -> RecallSource {
        guard source.kind == .book, !includePage else { return source }
        return try RecallSource(kind: .book, id: source.id)
    }
}
