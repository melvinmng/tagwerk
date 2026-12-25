import Foundation
import Testing
@testable import Tagwerk

/// VoiceOver label of the context chip in the assistant sheet.
struct ChatContextLabelTests {
    @Test(arguments: [CGFloat(14.5), 22, 30, 43])
    func contextFitsWholeLinesBeforeAndAfterTheKeyboardOpens(line: CGFloat) {
        let normal = ChatContextFit.viewportHeight(lineHeight: line, compact: false)
        let editing = ChatContextFit.viewportHeight(lineHeight: line, compact: true)
        #expect(normal <= 138)
        #expect(editing <= 70)
        #expect(editing >= line)
        #expect(normal.truncatingRemainder(dividingBy: ceil(line)) == 0)
        #expect(editing.truncatingRemainder(dividingBy: ceil(line)) == 0)
    }

    @Test func privateContextKeepsTheSeparatorWithTheExclusion() {
        let context = "Kontext: Notizen · ohne Privat"
        #expect(ChatContextFit.displayedText(context) == "Kontext: Notizen ·\u{00a0}ohne Privat")
        #expect(ChatContextFit.displayedText("Kontext: Aufgaben") == "Kontext: Aufgaben")
    }

    @Test func aSingleVisibleLineStartsWithTheActualContext() {
        #expect(ChatContextFit.displayedText("Kontext: Aufgaben", compact: true) == "Aufgaben")
        #expect(ChatContextFit.displayedText("Planen", compact: true) == "Planen")
        #expect(ChatContextFit.displayedText("Kontext: Notizen · ohne Privat", compact: true) == "Notizen ·\u{00a0}ohne Privat")
    }

    @Test func textThatStartsWithTheContextPrefixIsNotPrefixedAgain() {
        #expect(ChatView.contextAccessibilityLabel(for: "Kontext: Aufgaben") == "Kontext: Aufgaben")
        #expect(ChatView.contextAccessibilityLabel(for: "Kontext: Notizen · ohne Privat") == "Kontext: Notizen · ohne Privat")
    }

    @Test func textWithoutThePrefixGetsItOnce() {
        // The planning context shows only the plain word when no days are loaded yet.
        #expect(ChatView.contextAccessibilityLabel(for: "Planen") == "Kontext: Planen")
    }
}
