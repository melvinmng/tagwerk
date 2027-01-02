import SwiftMath
import UIKit

/// Only the preview interprets delimiters. Keep the exact source for failed and incomplete formulas.
struct LearningFormula: Equatable {
    let source: String
    let latex: String
    let block: Bool

    enum Part: Equatable {
        case markdown(String)
        case literal(String)
        case formula(LearningFormula)
    }

    static func parts(in text: String) -> [Part] {
        guard text.contains("$") || text.contains(#"\("#) || text.contains(#"\["#) else {
            return [.markdown(text)]
        }
        guard text.utf8.count <= 16_384 else { return [.literal(text)] }

        var parts = [Part]()
        var remaining = text[...]
        var start = remaining.startIndex
        var count = 0
        while let first = remaining.first {
            if first == "`" || remaining.hasPrefix("~~~") {
                skipCode(in: &remaining, marker: first)
                continue
            }
            if first == "[" {
                skipGroup(in: &remaining, open: "[", close: "]")
                if remaining.first == "(" { skipGroup(in: &remaining, open: "(", close: ")") }
                continue
            }
            if remaining.hasPrefix("://") || remaining.hasPrefix("www.") || remaining.hasPrefix("<mailto:") ||
                remaining.hasPrefix("<tagwerk-note:") {
                remaining = remaining.drop(while: { !$0.isWhitespace && $0 != ">" })
                continue
            }

            let closing: String
            if remaining.hasPrefix(#"\("#) { closing = #"\)"# }
            else if remaining.hasPrefix(#"\["#) { closing = #"\]"# }
            else if remaining.hasPrefix("$$") { closing = "$$" }
            else if first == "$" { closing = "$" }
            else {
                remaining = remaining.dropFirst(first == "\\" ? 2 : 1)
                continue
            }

            let opening = remaining.startIndex
            if start != opening { parts.append(.markdown(String(text[start..<opening]))) }
            guard count < 12 else {
                parts.append(.literal(String(remaining)))
                return parts
            }
            count += 1
            let block = closing == "$$" || closing == #"\]"#
            remaining = remaining.dropFirst(closing.count)
            let body = remaining.startIndex
            while let next = remaining.first, !remaining.hasPrefix(closing) {
                if !block && next.isNewline { break }
                if next == "`" || remaining.hasPrefix("://") || remaining.hasPrefix("~~~") { break }
                if next == "[", let bracket = remaining.prefix(256).firstIndex(of: "]"),
                   remaining[bracket...].hasPrefix("](") { break }
                remaining = remaining.dropFirst(next == "\\" ? 2 : 1)
            }
            let end = remaining.startIndex
            guard remaining.hasPrefix(closing) else {
                parts.append(.literal(String(text[opening..<end])))
                start = end
                continue
            }
            // Two dollar prices in prose must not consume the next opening delimiter.
            if closing == "$", end > body, text[..<end].last?.isWhitespace == true,
               remaining.dropFirst().first?.isWhitespace == false {
                parts.append(.literal(String(text[opening..<end])))
                start = end
                continue
            }
            remaining = remaining.dropFirst(closing.count)
            start = remaining.startIndex
            let raw = String(text[opening..<start])
            let latex = text[body..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            parts.append(.formula(Self(source: raw, latex: latex, block: block)))
        }
        if start != text.endIndex { parts.append(.markdown(String(text[start...]))) }
        return parts
    }

    private static func skipCode(in text: inout Substring, marker: Character) {
        let length = text.prefix(while: { $0 == marker }).count
        text = text.dropFirst(length)
        while let first = text.first {
            guard first == marker else { text.removeFirst(); continue }
            let run = text.prefix(while: { $0 == marker }).count
            text = text.dropFirst(run)
            if run == length || (length >= 3 && run > length) { return }
        }
    }

    private static func skipGroup(in text: inout Substring, open: Character, close: Character) {
        var depth = 0
        while let first = text.first {
            text = text.dropFirst(first == "\\" ? 2 : 1)
            if first == open { depth += 1 }
            if first == close {
                depth -= 1
                if depth == 0 { return }
            }
        }
    }
}

extension LearningFormula {
    // Limit recursion, including commands that consume an unbraced argument. In particular,
    // never pass tables, user-defined commands, dimensions or external resources to the typesetter.
    private static let commands: Set<String> = [
        "frac", "dfrac", "tfrac", "binom", "sqrt", "left", "right", "overline", "underline",
        "hat", "bar", "vec", "dot", "ddot", "text", "mathrm", "mathbf", "mathbb", "mathcal",
        "sum", "prod", "int", "iint", "oint", "lim", "log", "ln", "exp", "sin", "cos", "tan",
        "arcsin", "arccos", "arctan", "min", "max", "infty", "partial", "nabla", "forall",
        "exists", "in", "notin", "subset", "subseteq", "cup", "cap", "emptyset", "land", "lor",
        "pm", "mp", "times", "cdot", "div", "le", "leq", "ge", "geq", "ne", "neq", "approx",
        "equiv", "propto", "to", "rightarrow", "leftarrow", "Rightarrow", "Leftrightarrow",
        "ldots", "cdots", "dots", "quad", "qquad", "alpha", "beta", "gamma", "delta", "epsilon",
        "varepsilon", "zeta", "eta", "theta", "vartheta", "iota", "kappa", "lambda", "mu", "nu",
        "xi", "pi", "rho", "sigma", "tau", "upsilon", "phi", "varphi", "chi", "psi", "omega",
        "Gamma", "Delta", "Theta", "Lambda", "Xi", "Pi", "Sigma", "Upsilon", "Phi", "Psi", "Omega"
    ]

    // SwiftMath accepts some missing arguments as empty lists. Require explicit groups for
    // these commands so a half-typed fraction or radical cannot silently lose its arguments.
    private static func hasArguments(_ count: Int, in suffix: Substring) -> Bool {
        var rest = suffix
        for _ in 0..<count {
            rest = rest.drop(while: \.isWhitespace)
            guard rest.first == "{" else { return false }
            skipGroup(in: &rest, open: "{", close: "}")
        }
        return true
    }

    var isSupported: Bool {
        guard !latex.isEmpty, latex.utf8.count <= 256 else { return false }
        var rest = latex[...]
        var depth = 0
        var operators = 0
        while let character = rest.first {
            rest.removeFirst()
            switch character {
            case "\\":
                operators += 1
                guard let next = rest.first else { return false }
                if "{},;! %_|".contains(next) { rest.removeFirst(); continue }
                let command = String(rest.prefix(while: { $0.isLetter }))
                guard Self.commands.contains(command) else { return false }
                rest = rest.dropFirst(command.count)
                switch command {
                case "frac", "dfrac", "tfrac", "binom":
                    guard Self.hasArguments(2, in: rest) else { return false }
                case "sqrt", "text", "mathrm", "mathbf", "mathbb", "mathcal", "overline", "underline",
                     "hat", "bar", "vec", "dot", "ddot":
                    var suffix = rest
                    if command == "sqrt", suffix.first == "[" {
                        Self.skipGroup(in: &suffix, open: "[", close: "]")
                    }
                    guard Self.hasArguments(1, in: suffix) else { return false }
                default: break
                }
            case "{":
                depth += 1
                guard depth <= 8, rest.drop(while: \.isWhitespace).first != "}" else { return false }
            case "}":
                depth -= 1
                guard depth >= 0 else { return false }
            case "^", "_":
                operators += 1
                guard let next = rest.first, !next.isWhitespace, !"^_}".contains(next) else { return false }
            default:
                guard (character.isASCII && (character.isLetter || character.isNumber)) ||
                        " \n\t+-*/=,.()[]<>:;!?|'".contains(character) ||
                        "αβγδεζηθικλμνξπρστυφχψωΓΔΘΛΞΠΣΥΦΨΩ±×÷≤≥≠∞".contains(character) else { return false }
            }
        }
        return depth == 0 && operators <= 24
    }

    /// Draw the native display list as a template attachment so the formula flows with SwiftUI
    /// text and inherits its foreground style. Check geometry before allocating any bitmap.
    @MainActor
    func render(fontSize: CGFloat, width: CGFloat) -> (image: UIImage, baseline: CGFloat)? {
        guard isSupported, (8...96).contains(fontSize), width > 0 else { return nil }
        let label = MTMathUILabel(frame: .zero)
        label.displayErrorInline = false
        label.labelMode = block ? .display : .text
        label.fontSize = fontSize
        label.latex = latex
        guard label.error == nil, label.mathList != nil, label.font != nil else { return nil }
        let size = label.intrinsicContentSize
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        let bounds = CGSize(width: ceil(size.width) + 4, height: ceil(size.height) + 4)
        guard bounds.width <= min(width, 768), bounds.height <= 256,
              bounds.width * bounds.height <= 65_536 else { return nil }
        label.contentInsets = UIEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
        label.bounds.size = bounds
        label.layoutIfNeeded()
        guard let display = label.displayList else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(format.scale, 3)
        let image = UIGraphicsImageRenderer(size: bounds, format: format).image { context in
            context.cgContext.translateBy(x: 0, y: bounds.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            display.draw(context.cgContext)
        }
        return (image, -(display.descent + 2))
    }
}
