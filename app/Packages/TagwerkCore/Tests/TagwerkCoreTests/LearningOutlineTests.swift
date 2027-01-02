import Foundation
import TagwerkCore
import Testing

struct LearningOutlineTests {
    private func block(_ text: String, id: UUID = UUID(), depth: Int = 0) -> LearningBlock {
        LearningBlock(id: id, depth: depth, text: text)
    }

    @Test func referenceShortcutsPreserveSurroundingTextAndIgnoreAddresses() throws {
        for (before, after) in [("🌍 [ und Text", "🌍 [[ und Text"), ("Siehe  hier", "Siehe @ hier"), ("", "@")] {
            let trigger = try #require(LearningLink.trigger(previous: before, current: after))
            #expect(["[[", "@"].contains(String(after[trigger])))
            #expect(after.replacingCharacters(in: trigger, with: "Link").contains("Link"))
        }
        #expect(LearningLink.trigger(previous: "name", current: "name@") == nil)
        #expect(LearningLink.trigger(previous: "\\[", current: "\\[[") == nil)
        #expect(LearningLink.trigger(previous: "x", current: "x[[") == nil)
        #expect(LearningLink.trigger(previous: "x", current: "y@") == nil)
    }

    @Test func linksPreserveLabelsAndDoNotCreateAccidentalCards() throws {
        let id = UUID()
        let internalLink = LearningLink.document(id, label: "Document")
        let reference = try #require(URL(string: "tagwerk-note:" + id.uuidString))
        #expect(LearningLink.documentID(reference) == id)
        #expect(LearningLink.documentID(reference.appending(path: "extra")) == nil)
        let link = try #require(LearningLink.web("https://example.org/a(b)?token=abc==", label: "A == B [sample]"))
        #expect(link.contains("a%28b%29"))
        #expect(LearningOutline.parse([block(link), block("https://example.org/?test==x")]).isEmpty)
        let prompt = try #require(LearningOutline.parse([block(link + " == " + internalLink)]).first)
        #expect(prompt.front == link)
        #expect(prompt.back == internalLink)
        for value in ["javascript:alert(1)", "file:///tmp/x", "https://a@sample.org", "https://", "data:abc"] {
            #expect(LearningLink.webURL(value) == nil)
        }
    }

    @Test func expansionBudgetAccountsForRepeatedAnswersAndBreadcrumbsBeforeParsing() {
        let repeated = String(repeating: "{{abc}} ", count: 3_900)
        #expect(!LearningOutline.canExpand([block(repeated)]))
        let parent = block(String(repeating: "a", count: 32_000))
        let children = (0..<800).map { block("Q == " + String($0), depth: 1) }
        #expect(!LearningOutline.canExpand([parent] + children))
        #expect(LearningOutline.canExpand((0..<250).map { block("Heading", depth: $0) }))
        #expect(!LearningOutline.canExpand([block("Invalid", depth: Int.max)]))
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

    @Test func clearingLastPlainLineKeepsItsBlockAfterReopening() {
        var lines = LearningOutline.blocks(markdown: "One == 1\nTwo")
        lines[1].text = ""
        let text = LearningOutline.markdown(lines)
        #expect(text == "One == 1\n\n")
        #expect(LearningOutline.blocks(markdown: text).map(\.text) == ["One == 1", ""])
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

    @Test func editedAndReorderedBlocksKeepOnlyTheirOwnCardIDs() throws {
        let first = block("Q <> A")
        let second = block("Q <> A")
        let old = LearningOutline.reconcile([first, second], previous: []).active
        let changed = block("Question <> Answer", id: first.id)
        let result = LearningOutline.reconcile([second, changed], previous: old)
        #expect(result.active.map(\.cardID) == Array(old.suffix(2) + old.prefix(2)).map(\.cardID))
        #expect(result.active.map(\.prompt.back) == ["A", "Q", "Answer", "Question"])
        #expect(result.unresolved.isEmpty)
        #expect(result.suspended.isEmpty)
        let data = try JSONEncoder().encode(result)
        #expect(try JSONDecoder().decode(LearningReconciliation.self, from: data) == result)
    }

    @Test func removalAndPasteNeverReassignTheOriginal() {
        let first = block("Q >> A")
        let second = block("R == B")
        let old = LearningOutline.reconcile([first, second], previous: []).active
        let result = LearningOutline.reconcile([block("Q A", id: first.id), block(second.text)], previous: old)
        #expect(result.suspended == old)
        #expect(result.active.count == 1)
        #expect(Set(result.active.map(\.cardID)).isDisjoint(with: old.map(\.cardID)))
        let collision = LearningOutline.reconcile([first, first], previous: old)
        #expect(collision.active.isEmpty)
        #expect(collision.unresolved.count == 2)
        #expect(collision.suspended == old)
    }

    @Test func externalReplacementRequiresUniqueExactEvidenceInBothSnapshots() {
        let old = LearningOutline.reconcile([block("Q >> A"), block("R >> B")], previous: []).active
        let replacement = LearningOutline.blocks(markdown: "- R >> B\n- Q >> A!")
        let result = LearningOutline.reconcile(replacement, previous: old, mode: .external)
        #expect(result.active.map(\.cardID) == old.suffix(1).map(\.cardID))
        #expect(result.unresolved.map(\.front) == ["Q"])
        #expect(result.suspended == Array(old.prefix(1)))
        let copies = [block("Q >> A"), block("Q >> A")]
        let duplicate = LearningOutline.reconcile(copies, previous: old, mode: .external)
        #expect(duplicate.active.isEmpty)
        #expect(duplicate.unresolved.count == 2)
        #expect(duplicate.suspended == old)
        let priorCopies = LearningOutline.reconcile(copies, previous: []).active
        let reduced = LearningOutline.reconcile([copies[0]], previous: priorCopies, mode: .external)
        #expect(reduced.active.isEmpty)
        #expect(reduced.unresolved.count == 1)
        #expect(reduced.suspended == priorCopies)
    }

    @Test func repeatedMovedAndChangedGapsAreNeverMatchedByOrdinal() {
        for (before, after) in [
            ("{{a}} {{b}}", "{{b}} {{a}}"),
            ("{{a}} {{a}}", "{{a}} {{a}}"),
            ("{{a}} {{a}}", "{{a}}"),
            ("{{a}}", "prefix {{a}}"),
            ("{{a}}", "{{b}}")
        ] {
            let item = block(before)
            let old = LearningOutline.reconcile([item], previous: []).active
            #expect(!old.isEmpty)
            let edited = block(after, id: item.id)
            let result = LearningOutline.reconcile([edited], previous: old)
            #expect(result.active.isEmpty)
            #expect(result.suspended == old)
            #expect(result.unresolved == LearningOutline.parse([edited]))
        }
    }

    @Test func exactDistinctGapsOrEditorAnchorsCanPreserveHistory() {
        let item = block("{{a}} {{b}}")
        let old = LearningOutline.reconcile([item], previous: []).active
        #expect(LearningOutline.reconcile([item], previous: old).active == old)
        let first = UUID()
        let second = UUID()
        var line = block("{{a}} {{a}}")
        line.gapIDsByUTF16Offset = [0: first, 6: second]
        let anchored = LearningOutline.reconcile([line], previous: []).active
        line.text = "{{b}} {{a}}"
        #expect(line.gapIDsByUTF16Offset.isEmpty)
        line.gapIDsByUTF16Offset = [0: second, 6: first]
        let edited = LearningOutline.reconcile([line], previous: anchored)
        #expect(edited.active.map(\.cardID) == anchored.reversed().map(\.cardID))
        line.gapIDsByUTF16Offset = [0: first, 6: first]
        let collision = LearningOutline.reconcile([line], previous: anchored)
        #expect(collision.active.isEmpty)
        #expect(collision.unresolved.count == 2)
        #expect(collision.suspended == anchored)
    }

    @Test func duplicatePriorCardIDsAndForeignAnchorsCannotTransferHistory() {
        let pair = block("Q <> A")
        let prompts = LearningOutline.parse([pair])
        let id = UUID()
        let corrupt = prompts.map { LearningBinding(cardID: id, prompt: $0) }
        let result = LearningOutline.reconcile([pair], previous: corrupt)
        #expect(result.suspended == corrupt)
        #expect(result.unresolved == prompts)
        #expect(result.active.isEmpty)

        var original = block("{{answer}}")
        original.gapIDsByUTF16Offset = [0: UUID()]
        var paste = block(original.text)
        paste.gapIDsByUTF16Offset = original.gapIDsByUTF16Offset
        let prior = LearningOutline.reconcile([original], previous: []).active
        let moved = LearningOutline.reconcile([paste], previous: prior)
        #expect(moved.suspended == prior)
        #expect(moved.active.isEmpty)
        #expect(moved.unresolved == LearningOutline.parse([paste]))
    }

    @Test func externalMatchRequiresUnchangedContextAndCompleteAnswer() {
        let lines = [block("Chapter"), block("Q >>>", depth: 1), block("A", depth: 2)]
        let previous = LearningOutline.reconcile(lines, previous: []).active
        for index in [0, 2] {
            var changed = lines
            changed[index].text += "!"
            let result = LearningOutline.reconcile(changed, previous: previous, mode: .external)
            #expect(result.suspended == previous)
            #expect(result.active.isEmpty)
            #expect(result.unresolved.count == 1)
        }
    }
}
