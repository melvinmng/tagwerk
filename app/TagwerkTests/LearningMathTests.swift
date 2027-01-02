import Foundation
import Testing
import TagwerkCore
import UIKit
@testable import Tagwerk

@MainActor
struct LearningMathTests {
    private func formulas(_ text: String) -> [LearningFormula] {
        LearningFormula.parts(in: text).compactMap {
            if case .formula(let formula) = $0 { return formula }
            return nil
        }
    }

    @Test func mixedMarkdownAndAllFourDelimitersKeepTheirSources() throws {
        let input = "**A** $x^2$ und \\(\\alpha\\) $$\n\\frac{1}{2}\n$$ \\[\\sqrt{9}\\]"
        let values = formulas(input)
        #expect(values.map(\.latex) == ["x^2", #"\alpha"#, #"\frac{1}{2}"#, #"\sqrt{9}"#])
        #expect(values.map(\.block) == [false, false, true, true])
        #expect(values.map(\.source) == ["$x^2$", #"\(\alpha\)"#, "$$\n\\frac{1}{2}\n$$", #"\[\sqrt{9}\]"#])
        for formula in values {
            let result = try #require(formula.render(fontSize: 17, width: 320))
            #expect(result.image.size.width > 4)
            #expect(result.image.size.height > 4)
            #expect(result.baseline.isFinite)
        }
    }

    @Test func liveReferenceTitlesRespectAccessAndNeverChangeTheStoredLabel() {
        let id = UUID()
        let generic = LearningLink.document(id, label: "Dokument")
        let manual = LearningLink.document(id, label: "Quelle")
        let input = LearningText.formatted(generic + " / " + manual)
        let visible = LearningText.resolvingTitles(in: input) { $0 == id ? "Chapter" : nil }
        #expect(String(visible.characters) == "Chapter / Quelle")
        #expect(visible.runs.first?.link.flatMap(LearningLink.documentID) == id)
        let hidden = LearningText.resolvingTitles(in: input) { _ in nil }
        #expect(String(hidden.characters) == "Dokument / Quelle")
        #expect(String(input.characters) == "Dokument / Quelle")
    }

    @Test func markdownSpansFormulasAndRetainsLinks() throws {
        let fragments = LearningText.fragments("**Before $x$ after** [site](https://example.org/$abc$)")
        try #require(fragments.count == 3)
        guard case .text(let prefix) = fragments[0], case .formula(let math) = fragments[1],
              case .text(let suffix) = fragments[2] else {
            Issue.record("Expected styled text on both sides of the formula")
            return
        }
        #expect(String(prefix.characters) == "Before ")
        #expect(prefix.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        #expect(math.latex == "x")
        #expect(String(suffix.characters) == " after site")
        #expect(suffix.runs.last?.link?.host == "example.org")
    }

    @Test func codeAndLinksNeverBecomeMath() {
        let protected = [
            #"`$a$` ``\(b\) ` $c$``"#,
            "```swift\n$$x$$\n```", "~~~\n$y$\n~~~",
            #"[cost $x$](https://example.org/a($y$))"#,
            #"![alt $x$](https://example.org/$y$)"#,
            #"[a \(b\)](tagwerk-note:01234567-89AB-CDEF-0123-456789ABCDEF)"#,
            #"<https://example.org/$x$> https://example.org/$y$"#,
            #"\$5 and \$10"#, #"\\(x\\)"#
        ]
        for value in protected {
            #expect(LearningFormula.parts(in: value) == [.markdown(value)])
            #expect(formulas(value + " $z$").map(\.latex) == ["z"])
        }
        let link = "[site](https://example.org/$abc$)"
        #expect(LearningText.formatted(link).runs.first?.link?.host == "example.org")
        #expect(formulas("$5 and $10").isEmpty)
    }

    @Test func malformedAndUnsupportedExpressionsPreserveRawSyntax() throws {
        for input in [#"\(a_b * c"#, "$$x", #"\[x"#, "$x^"] {
            #expect(LearningFormula.parts(in: input) == [.literal(input)])
        }
        for input in [#"\(\unknown{a_b} * c\)"#, #"\[\input{file}\]"#, "$x^$", #"$\sqrt$"#,
                      #"$\frac{1}$"#, #"$\left(x$"#, "$x{y$", "$a\u{0000}b$", "$$$$", "$🧪$",
                      #"$\begin{matrix}1&2\end{matrix}$"#, "$" + String(repeating: "x", count: 257) + "$",
                      "$" + String(repeating: #"\sqrt"#, count: 30) + "{x}$",
                      "$" + String(repeating: "{", count: 9) + "x" + String(repeating: "}", count: 9) + "$"] {
            let formula = try #require(formulas(input).first)
            #expect(formula.source == input)
            #expect(formula.render(fontSize: 17, width: 320) == nil)
        }
    }

    @Test func previewBoundsWorkAndImageSize() throws {
        let input = String(repeating: "$x$ ", count: 20)
        #expect(formulas(input).count == 12)
        #expect(LearningFormula.parts(in: input).last == .literal(String(repeating: "$x$ ", count: 8)))
        let oversized = String(repeating: "a", count: 16_384) + "$x$"
        #expect(LearningFormula.parts(in: oversized) == [.literal(oversized)])
        let formula = try #require(formulas("$x^2$").first)
        #expect(formula.render(fontSize: 17, width: 1) == nil)
        #expect(formula.render(fontSize: .infinity, width: 320) == nil)
    }

    @Test func formattingUsesCharacterOffsetsAndLeavesTheSelectionInside() {
        let text = "🧪 ä + x"
        let bold = RecallCardStyle.bold.apply(to: text, selection: 2..<3)
        #expect(bold.text == "🧪 **ä** + x")
        #expect(RecallCardStyle.bold.apply(to: bold.text, selection: bold.selection).text == text)
        #expect(RecallCardStyle.italic.apply(to: text, selection: 2..<3).text == "🧪 *ä* + x")
        #expect(RecallCardStyle.code.apply(to: text, selection: 2..<3).text == "🧪 `ä` + x")
        let inline = RecallCardStyle.inlineMath.apply(to: text, selection: 6..<7)
        #expect(inline.text == "🧪 ä + $x$")
        #expect(inline.selection == 7..<8)
        let block = RecallCardStyle.blockMath.apply(to: "", selection: 0..<0)
        #expect(block.text == "$$$$")
        #expect(block.selection == 2..<2)
    }
}
