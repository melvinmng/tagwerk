import Foundation

/// One physical line. Keep the ID for an edit or move, issue a fresh one for a paste.
public struct LearningBlock: Identifiable, Codable, Equatable, Sendable {
    public private(set) var id: UUID
    public var depth: Int
    public var text: String {
        didSet { gapIDsByUTF16Offset.removeAll() }
    }

    /// Editor-provided identities at the opening braces in the current text.
    /// Offsets only locate attributes within this revision. Never copy offsets across edits.
    public var gapIDsByUTF16Offset: [Int: UUID] = [:]
    fileprivate var prefix: String?
    fileprivate var originalDepth: Int?
    fileprivate var ending: String?

    /// Reapply saved identities only after verifying the complete document revision.
    public mutating func restoreIdentity(_ id: UUID, gaps: [Int: UUID]) {
        self.id = id
        gapIDsByUTF16Offset = gaps
    }

    public init(id: UUID = UUID(), depth: Int, text: String) {
        self.id = id
        self.depth = depth
        self.text = text
    }
}

public struct LearningPrompt: Codable, Equatable, Sendable {
    public enum Direction: String, Codable, Sendable {
        case forward, reverse, cloze
    }

    public enum Kind: String, Codable, Sendable {
        case basic, bidirectional, multiLine, cloze
    }

    public let blockID: UUID
    public let direction: Direction
    public let front: String
    public let back: String
    public let breadcrumb: [String]
    public let kind: Kind
    public let gapID: UUID?
    public let gapUTF16Offset: Int?

    // Preserve the actual markup for exact comparisons even when rendering hides a difference.
    fileprivate let source: String
    fileprivate let gapToken: String?
}

public struct LearningBinding: Codable, Equatable, Sendable {
    public let cardID: UUID
    public let prompt: LearningPrompt

    public init(cardID: UUID = UUID(), prompt: LearningPrompt) {
        self.cardID = cardID
        self.prompt = prompt
    }
}

public struct LearningReconciliation: Codable, Equatable, Sendable {
    /// Includes fresh cards. Only a proven match reuses an existing card ID.
    public let active: [LearningBinding]
    /// Keep these cards and their reviews until explicit reattachment or deletion.
    public let suspended: [LearningBinding]
    /// No card has been assigned to these prompts. Present them for manual review.
    public let unresolved: [LearningPrompt]

    public init(active: [LearningBinding], suspended: [LearningBinding], unresolved: [LearningPrompt]) {
        self.active = active
        self.suspended = suspended
        self.unresolved = unresolved
    }
}

public enum LearningOutline {
    public enum Mode: String, Codable, Sendable {
        /// The editor preserved block identities, including during moves.
        case identified
        /// A replacement document without trusted block or gap identities.
        case external
    }

    private enum Identity: Hashable {
        case side(UUID, LearningPrompt.Direction)
        case anchor(UUID, UUID)
        case gap(UUID, String, String?)
        case exact(String, LearningPrompt.Kind, LearningPrompt.Direction, [String], String, String, String?)
    }

    /// Keep a one-to-one binding or suspend it. Never break ties by document order.
    public static func reconcile(_ blocks: [LearningBlock], previous: [LearningBinding],
                                 mode: Mode = .identified) -> LearningReconciliation {
        let prompts = parse(blocks)
        func identity(_ prompt: LearningPrompt) -> Identity {
            if mode == .external {
                return .exact(prompt.source, prompt.kind, prompt.direction, prompt.breadcrumb,
                              prompt.kind == .cloze ? "" : prompt.front, prompt.back, prompt.gapToken)
            }
            if prompt.kind != .cloze { return .side(prompt.blockID, prompt.direction) }
            if let anchor = prompt.gapID { return .anchor(prompt.blockID, anchor) }
            return .gap(prompt.blockID, prompt.source, prompt.gapToken)
        }

        func counts<Key: Hashable>(_ keys: [Key]) -> [Key: Int] {
            keys.reduce(into: [:]) { $0[$1, default: 0] += 1 }
        }
        let old = Dictionary(grouping: previous) { identity($0.prompt) }
        let occurrences = counts(prompts.map(identity))
        let blockCounts = counts(blocks.map(\.id))
        let cardCounts = counts(previous.map(\.cardID))
        let anchorCounts = counts(prompts.compactMap(\.gapID))
        let priorAnchors = counts(previous.compactMap(\.prompt.gapID))
        let priorGapBlocks = Set(previous.filter { $0.prompt.kind == .cloze }.map(\.prompt.blockID))
        var reused = Set<UUID>()
        var active: [LearningBinding] = []
        var unresolved: [LearningPrompt] = []
        for prompt in prompts {
            let key = identity(prompt)
            let candidates = old[key] ?? []
            let anchorCollision = prompt.gapID.map {
                anchorCounts[$0] != 1 || (priorAnchors[$0] ?? 0) != candidates.count
            } ?? false
            if mode == .identified && (blockCounts[prompt.blockID] != 1 || anchorCollision) {
                unresolved.append(prompt)
            } else if let match = candidates.first {
                guard candidates.count == 1, occurrences[key] == 1, cardCounts[match.cardID] == 1 else {
                    unresolved.append(prompt)
                    continue
                }
                reused.insert(match.cardID)
                active.append(LearningBinding(cardID: match.cardID, prompt: prompt))
            } else if mode == .external && !previous.isEmpty ||
                        mode == .identified && prompt.kind == .cloze && priorGapBlocks.contains(prompt.blockID) {
                unresolved.append(prompt)
            } else {
                active.append(LearningBinding(prompt: prompt))
            }
        }
        return LearningReconciliation(active: active, suspended: previous.filter { !reused.contains($0.cardID) },
                                      unresolved: unresolved)
    }

    /// Imported Markdown has no identity. Keep the original line endings and list prefixes
    /// on the blocks so that editing a single line does not rewrite the rest of the note.
    public static func blocks(markdown: String) -> [LearningBlock] {
        var result: [LearningBlock] = []
        var start = markdown.startIndex
        while start < markdown.endIndex {
            let end = markdown[start...].firstIndex(where: \.isNewline) ?? markdown.endIndex
            let line = markdown[start..<end]
            let indent = line.prefix { $0 == " " || $0 == "\t" }
            let columns = indent.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
            var content = line[indent.endIndex...]
            let digits = content.prefix { $0.isASCII && $0.isNumber }
            let marker = content[digits.endIndex...]
            if let first = marker.first, (digits.isEmpty ? "-*+" : ".)").contains(first),
               let space = marker.dropFirst().first, space == " " || space == "\t" {
                content = marker.dropFirst(2)
            }
            var block = LearningBlock(depth: columns / 2, text: String(content))
            block.prefix = String(line[..<content.startIndex])
            block.originalDepth = block.depth
            block.ending = end == markdown.endIndex ? "" : String(markdown[end])
            result.append(block)
            start = end == markdown.endIndex ? end : markdown.index(after: end)
        }
        return result
    }

    public static func markdown(_ blocks: [LearningBlock]) -> String {
        var output = ""
        for (index, block) in blocks.enumerated() {
            if let prefix = block.prefix, block.depth == block.originalDepth {
                output += prefix
            } else {
                output += String(repeating: "  ", count: max(0, block.depth)) + "- "
            }
            output += block.text
            if let ending = block.ending, !ending.isEmpty {
                output += ending
            } else if index + 1 < blocks.count || (block.text.isEmpty && block.prefix == "" && block.depth == block.originalDepth) {
                output += "\n"
            }
        }
        return output
    }

    /// Bound duplicated cloze text, breadcrumbs and nested multiline answers before materializing
    /// any cards. A rejected document is still editable. Callers must never persist a partial parse.
    public static func canExpand(_ blocks: [LearningBlock]) -> Bool {
        var remaining = 32 * 1024 * 1024
        var context = 0
        var answers = 0
        var stack: [(depth: Int, bytes: Int, multiline: Bool)] = []
        for block in blocks {
            let bytes = block.text.utf8.count
            guard bytes <= 32_768, block.depth >= 0, block.depth <= remaining / 2 else { return false }
            while let last = stack.last, last.depth >= block.depth {
                stack.removeLast()
                context -= last.bytes
                if last.multiline { answers -= 1 }
            }
            let size = bytes + 32 + block.depth * 2
            let gaps = block.text.utf8.count { $0 == 123 } / 2
            let possible = gaps > 0 ? max(gaps, 2) : (
                [">>", "<<", "<>", "==", "::", ";;"].contains(where: block.text.contains) ? 2 : 0
            )
            remaining -= size * (1 + answers) + (context + bytes * 2 + 192) * possible
            guard remaining >= 0 else { return false }
            let multiline = block.text.contains(">>>")
            stack.append((block.depth, bytes + 24, multiline))
            context += bytes + 24
            if multiline { answers += 1 }
        }
        return true
    }

    public static func parse(_ blocks: [LearningBlock]) -> [LearningPrompt] {
        var prompts: [LearningPrompt] = []
        var parents: [(depth: Int, label: String)] = []
        var scanner = OutlineScanner()
        for (index, block) in blocks.enumerated() {
            guard let line = scanner.scan(block.text) else { continue }
            while let last = parents.last, last.depth >= block.depth { parents.removeLast() }
            let label = line.left ?? line.text
            defer { parents.append((block.depth, label)) }

            func emit(_ kind: LearningPrompt.Kind, _ direction: LearningPrompt.Direction,
                      _ front: String, _ back: String, gap: OutlineScanner.Gap? = nil) {
                guard !front.isEmpty, !back.isEmpty else { return }
                prompts.append(LearningPrompt(
                    blockID: block.id, direction: direction, front: front, back: back,
                    breadcrumb: parents.map(\.label), kind: kind,
                    gapID: gap.flatMap { block.gapIDsByUTF16Offset[$0.offset] },
                    gapUTF16Offset: gap?.offset, source: block.text, gapToken: gap?.token
                ))
            }

            if let left = line.left {
                let right = line.text
                switch line.separator {
                case "==", ">>", ";;":
                    emit(.basic, .forward, left, right)
                case "<<":
                    emit(.basic, .reverse, right, left)
                case "<>", "::":
                    emit(.bidirectional, .forward, left, right)
                    emit(.bidirectional, .reverse, right, left)
                case ">>>" where right.isEmpty:
                    var answer: [String] = []
                    for child in blocks[(index + 1)...] {
                        let content = child.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if content.isEmpty { continue }
                        guard child.depth > block.depth else { break }
                        let level = child.depth - block.depth - 1
                        answer.append(String(repeating: "  ", count: level) + "- " + content)
                    }
                    emit(.multiLine, .forward, left, answer.joined(separator: "\n"))
                default:
                    break
                }
            } else {
                for gap in line.gaps {
                    emit(.cloze, .cloze, line.hiding(gap), gap.answer, gap: gap)
                }
            }
        }
        return prompts
    }
}

/// Scans each line once, keeping fenced code and display math state between blocks.
/// Escapes are removed only for outline punctuation. Markdown and math stay intact.
private struct OutlineScanner {
    struct Gap {
        let offset: Int
        let token: String
        let answer: String
        let hint: String?
        let range: Range<Int>
    }

    struct Line {
        var left: String?
        var separator = ""
        var text = ""
        var gaps: [Gap] = []

        func hiding(_ gap: Gap) -> String {
            let bytes = text.utf8
            let start = bytes.index(bytes.startIndex, offsetBy: gap.range.lowerBound)
            let end = bytes.index(start, offsetBy: gap.range.count)
            let mask = "[\(gap.hint ?? "…")]"
            return String(decoding: bytes[..<start], as: UTF8.self) + mask
                + String(decoding: bytes[end...], as: UTF8.self)
        }
    }

    private var fence: (marker: Character, length: Int)?
    private var displayEnd: String?
    private static let separators = [">>>", ">>", "<<", "<>", "==", "::", ";;"]
    private static let escapes = separators + ["{{", "}}", "|", "\\"]

    mutating func scan(_ source: String) -> Line? {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let fence {
            let run = trimmed.prefix { $0 == fence.marker }
            if run.count >= fence.length && run.endIndex == trimmed.endIndex { self.fence = nil }
            return nil
        }
        if displayEnd == nil, let first = trimmed.first, first == "`" || first == "~" {
            let count = trimmed.prefix { $0 == first }.count
            if count >= 3 && (first == "~" || !trimmed.dropFirst(count).contains("`")) {
                fence = (first, count)
                return nil
            }
        }

        var line = Line()
        var rest = source[...]
        var opening: String.Index?
        var answer: String?
        var buffer = ""
        while !rest.isEmpty {
            if let end = displayEnd {
                guard let close = rest.range(of: end, options: .literal) else { return nil }
                buffer += rest[..<close.upperBound]
                rest = rest[close.upperBound...]
                displayEnd = nil
            } else if rest.hasPrefix("\\"), let token = Self.escapes.first(where: { rest.dropFirst().hasPrefix($0) }) {
                buffer += token
                rest = rest.dropFirst(1 + token.count)
            } else if let span = protectedSpan(in: rest) {
                buffer += rest[..<span]
                rest = rest[span...]
            } else if rest.hasPrefix("\\"), !rest.dropFirst().isEmpty {
                buffer += rest.prefix(2)
                rest = rest.dropFirst(2)
            } else if opening == nil && line.left == nil && rest.hasPrefix("{{") {
                opening = rest.startIndex
                line.text += buffer
                buffer = ""
                rest = rest.dropFirst(2)
            } else if opening != nil && answer == nil && rest.first == "|" {
                answer = buffer
                buffer = ""
                rest.removeFirst()
            } else if let start = opening, rest.hasPrefix("}}") {
                rest = rest.dropFirst(2)
                let token = String(source[start..<rest.startIndex])
                let value = (answer ?? buffer).trimmingCharacters(in: .whitespaces)
                let hint = answer == nil ? "" : buffer.trimmingCharacters(in: .whitespaces)
                if value.isEmpty {
                    line.text += token
                } else {
                    let lower = line.text.utf8.count
                    line.text += value
                    line.gaps.append(Gap(
                        offset: start.utf16Offset(in: source), token: token, answer: value,
                        hint: hint.isEmpty ? nil : hint, range: lower..<line.text.utf8.count
                    ))
                }
                opening = nil
                answer = nil
                buffer = ""
            } else if opening == nil && line.left == nil && line.gaps.isEmpty,
                      let separator = Self.separators.first(where: { rest.hasPrefix($0) }) {
                line.left = (line.text + buffer).trimmingCharacters(in: .whitespaces)
                line.separator = separator
                rest = rest.dropFirst(separator.count)
                buffer = ""
                line.text = ""
            } else {
                buffer.append(rest.removeFirst())
            }
        }
        if let opening {
            line.text += source[opening...]
        } else {
            line.text += buffer
        }
        if line.gaps.isEmpty { line.text = line.text.trimmingCharacters(in: .whitespaces) }
        return line
    }

    private func linkEnd(in text: Substring) -> String.Index? {
        var tail = text.dropFirst()
        while let character = tail.first {
            if character == "[" { return nil }
            if character == "]" {
                guard tail.hasPrefix("](") else { return nil }
                tail = tail.dropFirst(2)
                var depth = 1
                while let next = tail.first {
                    if next == "(" { depth += 1 }
                    if next == ")" { depth -= 1 }
                    tail = tail.dropFirst(next == "\\" ? 2 : 1)
                    if depth == 0 { return tail.startIndex }
                }
                return nil
            }
            tail = tail.dropFirst(character == "\\" ? 2 : 1)
        }
        return nil
    }

    private mutating func protectedSpan(in text: Substring) -> String.Index? {
        if text.hasPrefix("https://") || text.hasPrefix("http://") {
            return text.prefix { !$0.isWhitespace }.endIndex
        }
        if text.first == "[", let end = linkEnd(in: text) {
            return end
        }
        if text.first == "`" {
            let run = text.prefix { $0 == "`" }
            var tail = text[run.endIndex...]
            while let next = tail.firstIndex(of: "`") {
                let close = tail[next...].prefix { $0 == "`" }
                if close.count == run.count { return close.endIndex }
                tail = tail[close.endIndex...]
            }
            return run.endIndex
        }
        let end: String
        if text.hasPrefix("$$") { end = "$$" }
        else if text.hasPrefix("$") { end = "$" }
        else if text.hasPrefix("\\(") { end = "\\)" }
        else if text.hasPrefix("\\[") { end = "\\]" }
        else { return nil }

        var tail = text.dropFirst(end.count)
        while !tail.isEmpty {
            if tail.hasPrefix(end) { return tail.dropFirst(end.count).startIndex }
            tail = tail.dropFirst(tail.first == "\\" ? 2 : 1)
        }
        if end == "$$" || end == "\\]" {
            displayEnd = end
            return text.endIndex
        }
        return nil
    }
}
