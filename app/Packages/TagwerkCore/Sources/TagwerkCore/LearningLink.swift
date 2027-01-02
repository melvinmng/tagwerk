import Foundation

/// Internal references store only an opaque identifier. Resolve the title after checking access.
public enum LearningLink {
    /// Only a single typed character can invoke reference search. The text on either
    /// side must be byte-identical so pasting or replacing a passage never consumes it.
    public static func trigger(previous: String, current: String) -> Range<String.Index>? {
        guard current.utf8.count == previous.utf8.count + 1 else { return nil }
        let prefix = current.commonPrefix(with: previous, options: .literal)
        let offset = prefix.utf8.count
        guard let start = current.utf8.index(current.utf8.startIndex, offsetBy: offset).samePosition(in: current),
              start != current.endIndex else { return nil }
        let end = current.index(after: start)
        guard previous.utf8.dropFirst(offset).elementsEqual(current[end...].utf8) else { return nil }
        switch current[start] {
        case "@" where prefix.isEmpty || prefix.last?.isWhitespace == true:
            return start..<end
        case "[" where prefix.hasSuffix("[") && !prefix.hasSuffix("\\["):
            return current.index(before: start)..<end
        default:
            return nil
        }
    }

    public static func document(_ id: UUID, label: String) -> String {
        "[\(escaped(label))](tagwerk-note:\(id.uuidString))"
    }

    public static func documentID(_ url: URL) -> UUID? {
        let value = url.absoluteString
        let prefix = "tagwerk-note:"
        guard value.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(value.dropFirst(prefix.count)))
    }

    public static func webURL(_ address: String) -> URL? {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.contains("\\"), input.rangeOfCharacter(from: .controlCharacters) == nil,
              let parts = URLComponents(string: input), ["http", "https"].contains(parts.scheme?.lowercased()),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              let url = parts.url, url.host != nil else { return nil }
        return url
    }

    public static func web(_ address: String, label: String) -> String? {
        guard let url = webURL(address), let host = url.host else { return nil }
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let destination = url.absoluteString.replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
        return "[\(escaped(name.isEmpty ? host : name))](\(destination))"
    }

    private static func escaped(_ label: String) -> String {
        var result = ""
        for character in label {
            if character.isNewline { result.append(" "); continue }
            if "\\[]*_\u{60}".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }
}
