import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct ChatMarkdownCacheTests {
    @Test func prefixesUseTheSameRendererWithoutEnteringHistory() {
        var parsed: [String] = []
        let cache = ChatMarkdownCache { text in
            parsed.append(text)
            return ChatMarkdown.blocks(text)
        }
        let history = "## History\n\n**Complete**"
        let answer = "- One\n- Two"
        let previous = cache.blocks(for: history, isStreaming: false)
        let preview = cache.blocks(for: answer, isStreaming: true)
        let final = cache.blocks(for: answer, isStreaming: false)
        #expect(preview == final)
        #expect(cache.blocks(for: answer, isStreaming: false) == final)
        #expect(cache.blocks(for: history, isStreaming: false) == previous)
        #expect(parsed == [history, answer, answer])
    }
}
