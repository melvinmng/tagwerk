import Foundation
import TagwerkCore
import Testing

struct LearningOutlineTests {
    private func block(_ text: String, id: UUID = UUID(), depth: Int = 0) -> LearningBlock {
        LearningBlock(id: id, depth: depth, text: text)
    }

    @Test func delimitersProduceDirectedSiblings() {
        for separator in ["==", ">>", ";;"] {
            let item = block("  Front \(separator) Back ")
            let prompts = LearningOutline.parse([item])
            #expect(prompts.map(\.blockID) == [item.id])
            #expect(prompts.map(\.direction) == [.forward])
            #expect(prompts.map(\.kind) == [.basic])
            #expect(prompts.map(\.front) == ["Front"])
            #expect(prompts.map(\.back) == ["Back"])
        }
        let reverse = LearningOutline.parse([block("A << B")])
        #expect(reverse.map(\.direction) == [.reverse])
        #expect(reverse.map(\.front) == ["B"])
        #expect(reverse.map(\.back) == ["A"])
        for separator in ["<>", "::"] {
            let item = block("A\(separator)B")
            let pair = LearningOutline.parse([item])
            #expect(pair.map(\.blockID) == [item.id, item.id])
            #expect(pair.map(\.kind) == [.bidirectional, .bidirectional])
            #expect(pair.map(\.direction) == [.forward, .reverse])
            #expect(pair.map(\.front) == ["A", "B"])
            #expect(pair.map(\.back) == ["B", "A"])
        }
    }

    @Test func escapedAndProtectedMarkupCannotCreateCards() {
        let lines = [
            #"A \== B \>> C \<< D \<> E \:: F \;; G \>>> H \{{answer}}"#,
            "`A == B` and ``a ` {{ignored}} >> b``",
            "```swift", "A >> B", "```", "~~~~", "{{x}}", "~~~", "a :: b", "~~~~",
            "$a == b$ and $$c >> d$$", #"\(a <> b\) and \[a == b\]"#,
            "$$", "x << y", "$$", #"\["#, "{{x}}", #"\]"#,
            "No answer >>", " == no question", "Q >>>", "{{}}", "{{ |hint}}"
        ]
        #expect(LearningOutline.parse(lines.map { block($0) }).isEmpty)
        let real = LearningOutline.parse([block(#"A \== B >> `a :: b` and $a == b$"#)])
        #expect(real.map(\.front) == ["A == B"])
        #expect(real.map(\.back) == ["`a :: b` and $a == b$"])
    }

    @Test func markdownPreservesSourceAndNestedAnswers() throws {
        let source = "- Parent\r\n  * List >>>\n\t  + First  \r    - Second\n      - Detail\n  2. Q == A\n\nPlain\n"
        let blocks = LearningOutline.blocks(markdown: source)
        #expect(Array(LearningOutline.markdown(blocks).utf8) == Array(source.utf8))
        let restored = try JSONDecoder().decode([LearningBlock].self, from: JSONEncoder().encode(blocks))
        #expect(restored == blocks)
        let cards = LearningOutline.parse(restored)
        #expect(cards.map(\.front) == ["List", "Q"])
        #expect(cards.map(\.kind) == [.multiLine, .basic])
        #expect(cards.map(\.breadcrumb) == [["Parent"], ["Parent"]])
        #expect(cards.first?.back == "- First\n- Second\n  - Detail")
        #expect(LearningOutline.markdown(LearningOutline.blocks(markdown: "")) == "")
    }

    @Test func gapsHideOnlyOneAnswerAndKeepHintsAndMath() {
        let item = block(#"{{a\|b|hint}} plus {{$x|y$}} and \{{literal}}"#)
        let cards = LearningOutline.parse([item])
        #expect(cards.map(\.direction) == [.cloze, .cloze])
        #expect(cards.map(\.kind) == [.cloze, .cloze])
        #expect(cards.map(\.front) == ["[hint] plus $x|y$ and {{literal}}", "a|b plus […] and {{literal}}"])
        #expect(cards.map(\.back) == ["a|b", "$x|y$"])
    }

}
